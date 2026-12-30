import Foundation

// "Get AI quote" (Lawn Bros → lead / customer → Quote photos): the quote the ai-agent function returns for the
// pictures (mode lawnbros_quote, functions/ai-agent/lb_quote.ts), and how "Use this quote" turns it into the
// existing quote builder's lines and message. Nothing is sent from here: the builder opens Messages and the user
// presses send. Pure models and logic (tested); the request is LawnBrosAIQuoteService.

struct LBAIQuote: Codable, Hashable, Sendable {
    struct Line: Codable, Hashable, Sendable {
        var service: String
        var qty: String
        var rate: String
        var amount: Double
    }

    /// quote | needs_info | declined
    var status: String
    var serviceSummary: String
    var assumptions: [String]
    var lines: [Line]
    var modifiers: [String]
    var profitCheck: String
    var price: Double?
    var priceHigh: Double?
    var priceLabel: String
    var flags: [String]
    var question: String?
    var message: String
    var sheetLine: String

    var isQuote: Bool { status == "quote" && price != nil }
    var needsInfo: Bool { status == "needs_info" }
    var declined: Bool { status == "declined" }
}

/// The lead or customer a quote is for (what the camera and the AI see).
struct LBQuoteSubjectInfo: Hashable, Sendable {
    enum Source: String, Sendable { case website, nextdoor, customer }
    var source: Source
    /// Website lead id, Nextdoor lead key, or customer key.
    var ref: String
    var name: String
    var phone: String
    var address: String
    var services: String
    var notes: String
    var existingRate: String = ""

    var photoSubject: LBPhotoSubject {
        switch source {
        case .website: return LBPhotoSubject(leadRef: "q:" + ref, label: name + " quote")
        case .nextdoor: return LBPhotoSubject(leadRef: "nd:" + ref, label: name + " quote")
        case .customer: return LBPhotoSubject(customerRef: ref, label: name + " quote")
        }
    }

    /// For the quote builder: a website lead keeps its id, so sending marks it Quoted (the existing path).
    var quoteCustomer: LBQuoteCustomer {
        LBQuoteCustomer(name: name, phone: phone, address: address, services: services, leadId: source == .website ? ref : nil,
                        nextdoorKey: source == .nextdoor ? ref : nil)
    }
}

extension LBQuoteSubjectInfo {
    /// Which Recent entry sending its quote touches.
    var recentKind: LBRecentKind {
        switch source {
        case .website: return .quote
        case .nextdoor: return .nextdoor
        case .customer: return .customer
        }
    }
}

enum LBAIQuoteLogic {
    /// The lead's details for the request (`params.lead`).
    static func leadParams(_ s: LBQuoteSubjectInfo, photoCount: Int, videoFrames: Int, today: String) -> [String: JSONValue] {
        var o: [String: JSONValue] = [
            "source": .string(s.source.rawValue), "photo_count": .int(min(photoCount, 30)), "video_frames": .int(min(videoFrames, 12)),
            "today": .string(today),
        ]
        func put(_ k: String, _ v: String, _ max: Int) {
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { o[k] = .string(String(t.prefix(max))) }
        }
        put("name", s.name, 120)
        put("address", s.address, 300)
        put("service", s.services, 300)
        put("notes", s.notes, 3000)
        put("existing_rate", s.existingRate, 120)
        return o
    }

    /// "/visit" for weekly or every-other-week work, "/mo" for monthly plans, else one-time ("").
    static func per(_ q: LBAIQuote) -> String {
        let t = (q.serviceSummary + " " + q.priceLabel).lowercased()
        if t.contains("/mo") || t.contains("monthly") || t.contains("a month") || t.contains("per month") { return "/mo" }
        if t.contains("visit") || t.contains("weekly") || t.contains("every other week") || t.contains("biweekly") || t.contains("/wk") { return "/visit" }
        return ""
    }

    /// One line at the quoted price (the AI's own lines can include minimums and discounts, so the total is the
    /// one number it settled on). A two-tier quote starts at the lower price; its message carries both.
    static func lines(_ q: LBAIQuote) -> [LBQuoteLine] {
        guard q.isQuote, let price = q.price else { return [] }
        let name = q.serviceSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        return [LBQuoteLine(name: name.isEmpty ? "Quote" : String(name.prefix(80)), price: price, per: per(q))]
    }

    /// The text to send: the AI's draft with no placeholders for days left in (the builder's date option adds one).
    static func message(_ q: LBAIQuote) -> String {
        q.message.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether the draft still has [day 1] / [day 2] for the user to fill in.
    static func hasPlaceholders(_ text: String) -> Bool { text.range(of: "[day", options: .caseInsensitive) != nil }

    /// "$150", "$110–175", or the label the AI gave.
    static func priceText(_ q: LBAIQuote) -> String {
        guard let p = q.price else { return q.priceLabel.isEmpty ? "No price yet" : q.priceLabel }
        if let h = q.priceHigh, h > p { return LawnBrosLogic.quoteMoney(p) + "–" + LawnBrosLogic.quoteMoney(h).replacingOccurrences(of: "$", with: "") }
        return LawnBrosLogic.quoteMoney(p) + per(q)
    }

    /// Short words for an error code from the function.
    static func friendly(code: String) -> String {
        switch code {
        case "images_required": return "Take a quote photo or video first."
        case "too_many_images", "images_too_large": return "Too many pictures at once. Try again with fewer."
        case "image_invalid": return "One of the pictures couldn't be read. Retake it and try again."
        case "quote_failed", "quote_invalid": return "The quote didn't come back right. Try again."
        case "unknown_mode": return "The assistant needs an update before it can quote from photos (redeploy ai-agent)."
        case "no_api_key": return "Add your Claude key in Settings → API keys, or ask for the server key to be set."
        case "rate_limited", "overloaded": return "The assistant is busy. Try again in a minute."
        default: return "Couldn't get a quote. Check your connection and try again."
        }
    }
}
