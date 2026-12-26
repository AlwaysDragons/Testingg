import Foundation

/// What one email says about an order or package. Every field is optional: nothing is guessed.
struct ParsedOrderEmail: Equatable, Sendable {
    var messageId: String
    var date: Date
    var merchant: String?
    var items: [String] = []
    var orderNumber: String?
    var trackingNumber: String?
    var carrier: PackageCarrier?
    var status: PackageStatus?
    var eta: Date?
    var deliveredAt: Date?
    /// Short line for the timeline ("Your package has shipped").
    var summary: String?
    /// "claude" or "local".
    var parsedBy = "local"

    /// Enough to start a new order (an identifier, or the AI said it's an order email with a merchant).
    var canCreateOrder: Bool { trackingNumber != nil || orderNumber != nil }
}

/// The email fields the parsers read.
struct OrderEmailInput: Equatable, Sendable {
    var id: String
    var from: String
    var subject: String
    var date: Date
    var snippet: String
    var body: String
    var labels: [String] = []
}

/// Fast local rules: sender → merchant/carrier, tracking and order numbers, status keywords. Pure.
enum OrderEmailParser {
    /// Nil for marketing and anything with nothing order-like in it.
    static func parse(_ e: OrderEmailInput) -> ParsedOrderEmail? {
        let senderCarrier = carrier(fromSender: e.from)
        let text = e.subject + "\n" + e.snippet + "\n" + e.body
        let tracking = TrackingNumbers.find(in: text, hint: senderCarrier).first
        let order = TrackingNumbers.orderNumber(in: e.subject + "\n" + e.snippet + "\n" + String(e.body.prefix(3000)))
        let subjectStatus = status(in: e.subject)
        let status = subjectStatus ?? status(in: e.snippet + "\n" + String(e.body.prefix(1500)))
        if isMarketing(e, hasIdentifier: tracking != nil || order != nil, subjectStatus: subjectStatus) { return nil }
        guard tracking != nil || order != nil || status != nil else { return nil }
        var p = ParsedOrderEmail(messageId: e.id, date: e.date)
        p.merchant = merchant(fromSender: e.from)
        p.trackingNumber = tracking?.number
        p.carrier = tracking?.carrier ?? senderCarrier
        p.orderNumber = order
        p.status = status ?? (tracking != nil ? .shipped : nil)
        if p.status == .delivered { p.deliveredAt = e.date }
        p.summary = cleanSubject(e.subject)
        return p
    }

    // MARK: Status words

    /// The status the words describe. Checked in this order so "delivered" beats "shipped" and future
    /// phrasing ("will be delivered", "estimated delivery") never counts as delivered.
    static func status(in raw: String) -> PackageStatus? {
        var t = raw.lowercased().replacingOccurrences(of: "’", with: "'")
        // "was delivered by USPS" is past tense: keep it before the future "delivered by 8 PM" is removed.
        for past in ["was delivered by", "were delivered by", "been delivered by"] {
            t = t.replacingOccurrences(of: past, with: past.replacingOccurrences(of: " by", with: " ·"))
        }
        for future in ["will be delivered", "to be delivered", "should be delivered", "expected to be delivered", "once delivered",
                       "when delivered", "delivered by", "be delivered", "get delivered", "delivered to you by", "not delivered yet"] {
            t = t.replacingOccurrences(of: future, with: " ")
        }
        func has(_ words: [String]) -> Bool {
            words.contains { w in t.range(of: "\\b" + NSRegularExpression.escapedPattern(for: w) + "\\b", options: .regularExpression) != nil }
        }
        if has(["has been cancelled", "has been canceled", "order cancelled", "order canceled", "was cancelled", "was canceled", "cancellation confirmed"]) { return .cancelled }
        if has(["out for delivery", "arriving today", "arrives today"]) { return .outForDelivery }
        if has(["delivered", "was delivered", "has been delivered", "package delivered"]) { return .delivered }
        if has(["delayed", "delivery exception", "exception", "delivery attempted", "attempted delivery", "unable to deliver",
                "missed delivery", "action required", "return to sender", "held at"]) { return .exception }
        if has(["has shipped", "shipped", "on its way", "on the way", "in transit", "is coming", "shipment", "label created", "tracking number"]) { return .shipped }
        if has(["preparing", "processing", "being prepared", "getting your order ready", "packed", "ready to ship"]) { return .processing }
        if has(["order confirmed", "order confirmation", "order received", "thanks for your order", "thank you for your order",
                "order placed", "we've received your order", "we received your order", "your order", "receipt"]) { return .ordered }
        return nil
    }

    /// Promotions tab, or a sale/newsletter email with no tracking or order number and no status in the subject.
    static func isMarketing(_ e: OrderEmailInput, hasIdentifier: Bool, subjectStatus: PackageStatus?) -> Bool {
        if hasIdentifier { return false }
        if e.labels.contains("CATEGORY_PROMOTIONS") { return true }
        let s = e.subject.lowercased()
        let salesy = ["% off", "sale", "deal", "save ", "coupon", "free shipping", "newsletter", "new arrivals", "shop now",
                      "limited time", "last chance", "don't miss", "recommended for you", "you might like", "back in stock", "review your"]
        if salesy.contains(where: { s.contains($0) }) { return true }
        return subjectStatus == nil
    }

    // MARK: Sender

    static func address(_ from: String) -> String {
        if let lt = from.lastIndex(of: "<"), let gt = from.lastIndex(of: ">"), lt < gt {
            return String(from[from.index(after: lt)..<gt]).lowercased()
        }
        return from.trimmingCharacters(in: .whitespaces).lowercased()
    }

    static func carrier(fromSender from: String) -> PackageCarrier? {
        let a = address(from)
        let domain = a.split(separator: "@").last.map(String.init) ?? a
        if domain.hasSuffix("usps.com") { return .usps }
        if domain.hasSuffix("ups.com") { return .ups }
        if domain.hasSuffix("fedex.com") { return .fedex }
        if domain.hasSuffix("dhl.com") { return .dhl }
        if domain.contains("amazon.") { return .amazon }
        return nil
    }

    /// "Amazon.com <ship-confirm@amazon.com>" → "Amazon"; "orders@bestbuy.com" → "Bestbuy".
    /// Carriers stay nil (the carrier isn't who you bought from).
    static func merchant(fromSender from: String) -> String? {
        if let c = carrier(fromSender: from) { return c == .amazon ? "Amazon" : nil }
        var name = from
        if let lt = from.lastIndex(of: "<") { name = String(from[..<lt]) }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        let generic = ["", "orders", "order", "shipping", "no-reply", "noreply", "customer service", "support", "notifications", "info", "store"]
        if name.contains("@") || generic.contains(name.lowercased()) {
            let a = address(from)
            guard let domain = a.split(separator: "@").last else { return nil }
            var parts = domain.split(separator: ".").map(String.init)
            if parts.count > 1 { parts.removeLast() }
            let skip: Set<String> = ["mail", "email", "e", "info", "orders", "order", "shop", "store", "news", "notify", "notifications", "em", "mg", "us"]
            guard let core = parts.last(where: { !skip.contains($0) }) ?? parts.last else { return nil }
            return core.prefix(1).uppercased() + core.dropFirst()
        }
        for suffix in [".com", " inc.", " inc", " llc", " orders", " shipping"] where name.lowercased().hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        let t = name.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : String(t.prefix(40))
    }

    /// "Re: Fwd: Your order has shipped!" → "Your order has shipped".
    static func cleanSubject(_ s: String) -> String? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while let r = t.range(of: "^(re|fwd?|fw):\\s*", options: [.regularExpression, .caseInsensitive]) { t.removeSubrange(r) }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "!. "))
        return t.isEmpty ? nil : String(t.prefix(120))
    }
}

// MARK: - Claude

/// One direct Claude call per email (your own key, straight to Anthropic), asking for strict JSON.
/// The answer is checked against the email: a tracking or order number that isn't in the text is dropped.
enum OrderAI {
    static let system = "You extract order and shipping facts from one email. Reply with JSON only. Never guess: use null when the email doesn't say."

    /// Dates are written in the phone's time zone: "arriving tomorrow" in an evening email must count from the
    /// local day, not the UTC one (ISO8601DateFormatter defaults to UTC, which is a day ahead every evening).
    static func prompt(_ e: OrderEmailInput, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withFullDate]
        df.timeZone = timeZone
        let body = String(e.body.prefix(4000))
        return """
        Today is \(df.string(from: now)). Read this email and reply with one JSON object, no prose:
        {"is_order_email": true|false, "merchant": string|null, "items": [string], "order_number": string|null, \
        "tracking_number": string|null, "carrier": "usps"|"ups"|"fedex"|"amazon"|"dhl"|"other"|null, \
        "status": "ordered"|"processing"|"shipped"|"out_for_delivery"|"delivered"|"exception"|"cancelled"|null, \
        "eta": "YYYY-MM-DD"|null, "delivered_at": "YYYY-MM-DD"|null}
        is_order_email is false for marketing, newsletters, reviews requests and anything that isn't about a specific purchase or package. \
        items: short product names (max 5). Copy numbers exactly as written.

        From: \(e.from)
        Subject: \(e.subject)
        Date: \(df.string(from: e.date))
        Snippet: \(e.snippet)

        \(body)
        """
    }

    /// The first {...} object in the reply, validated. Nil when it isn't JSON, or says it isn't an order email.
    static func parse(_ reply: String, email e: OrderEmailInput) -> ParsedOrderEmail? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let obj = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [String: Any] else { return nil }
        guard (obj["is_order_email"] as? Bool) == true else { return nil }
        let source = TrackingNumbers.normalize(e.subject + " " + e.snippet + " " + e.body)
        func str(_ k: String, max: Int = 80) -> String? {
            guard let s = obj[k] as? String else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t.lowercased() != "null" else { return nil }
            return String(t.prefix(max))
        }
        /// Present in the email (ignoring spaces, dashes and case).
        func inEmail(_ v: String?) -> String? {
            guard let v else { return nil }
            let n = TrackingNumbers.normalize(v)
            return n.count >= 4 && source.contains(n) ? v : nil
        }
        var p = ParsedOrderEmail(messageId: e.id, date: e.date)
        p.parsedBy = "claude"
        p.merchant = str("merchant", max: 40)
        p.items = ((obj["items"] as? [Any]) ?? []).compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            .prefix(5).map { String($0.prefix(80)) }
        p.orderNumber = inEmail(str("order_number", max: 40))
        if let t = inEmail(str("tracking_number", max: 40)) {
            let n = TrackingNumbers.stripZipPrefix(TrackingNumbers.normalize(t))
            p.trackingNumber = n
            let byFormat = TrackingNumbers.carrier(for: n)
            p.carrier = byFormat == .unknown ? nil : byFormat
        }
        if let c = str("carrier").flatMap({ PackageCarrier(rawValue: $0.lowercased()) }), c != .unknown {
            // The number's own format wins for the strong formats; the model's word decides the ambiguous ones.
            let ambiguous20 = p.carrier == .usps && c == .fedex && (p.trackingNumber?.count ?? 0) == 20
            if p.carrier == nil || ambiguous20 || (p.carrier == .fedex && c != .fedex) {
                p.carrier = c
            }
        }
        p.status = str("status").flatMap { PackageStatus(rawValue: $0.lowercased()) }
        p.eta = str("eta").flatMap(day)
        p.deliveredAt = str("delivered_at").flatMap(day)
        if p.status == .delivered, p.deliveredAt == nil { p.deliveredAt = e.date }
        p.summary = OrderEmailParser.cleanSubject(e.subject)
        return p
    }

    /// "2026-12-28" (or a full timestamp) → noon that day, local time (so it never shifts a day).
    static func day(_ s: String) -> Date? {
        let parts = s.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (2000...2100).contains(parts[0]), (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        var c = DateComponents()
        c.year = parts[0]; c.month = parts[1]; c.day = parts[2]; c.hour = 12
        return Calendar.current.date(from: c)
    }

    /// Fills the local result's gaps with Claude's answer (Claude's merchant/items/status win; local numbers
    /// stay when Claude had none).
    static func combine(local: ParsedOrderEmail?, ai: ParsedOrderEmail?) -> ParsedOrderEmail? {
        guard let ai else { return local }
        guard let local else { return ai }
        var p = ai
        p.trackingNumber = ai.trackingNumber ?? local.trackingNumber
        if ai.trackingNumber == nil { p.carrier = local.carrier ?? ai.carrier }
        p.orderNumber = ai.orderNumber ?? local.orderNumber
        p.merchant = ai.merchant ?? local.merchant
        p.status = ai.status ?? local.status
        p.deliveredAt = ai.deliveredAt ?? local.deliveredAt
        return p
    }

    /// Haiku when it's in the list (one cheap call per email), else the chosen assistant model.
    static func model(fallback: String) -> String {
        ClaudeClient.models.first { $0.id.contains("haiku") }?.id ?? fallback
    }

    /// `replied` is false when the call failed (no network, bad key): the local result is used then.
    static func ask(_ e: OrderEmailInput, apiKey: String, model: String) async -> (replied: Bool, parsed: ParsedOrderEmail?) {
        guard let reply = try? await ClaudeClient(apiKey: apiKey, model: model)
            .send(system: system, messages: [.init(role: "user", content: prompt(e))], maxTokens: 400) else { return (false, nil) }
        return (true, parse(reply, email: e))
    }
}
