import Foundation

/// Finding tracking and order numbers in text, and telling the carrier from a tracking number's format.
/// Strong formats (UPS 1Z…, Amazon TBA…, USPS 92/93/94/95 + 20 digits, 420+ZIP) are taken anywhere; bare
/// 10, 12, 15 and 20 digit numbers only next to the word "tracking" or a carrier name, so phone numbers,
/// order numbers and prices aren't mistaken for packages. Pure and unit-tested.
enum TrackingNumbers {
    struct Match: Equatable, Sendable {
        var number: String
        var carrier: PackageCarrier
    }

    /// Uppercased, spaces and dashes removed.
    static func normalize(_ s: String) -> String {
        s.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The carrier a pasted tracking number belongs to (format only). `.unknown` when it doesn't look like one.
    static func carrier(for raw: String) -> PackageCarrier {
        let n = normalize(raw)
        if matches(n, "^1Z[0-9A-Z]{16}$") { return .ups }
        if matches(n, "^TBA[0-9]{12}$") { return .amazon }
        if matches(n, "^9[2-5][0-9]{20}$") || matches(n, "^420[0-9]{5}([0-9]{4})?9[2-5][0-9]{20}$") { return .usps }
        if matches(n, "^(EA|EC|CP|RA|LZ|LX|RR|UA)[0-9]{9}US$") { return .usps }
        if matches(n, "^(JJD|JD)[0-9]{16,18}$") || matches(n, "^GM[0-9]{16,20}$") { return .dhl }
        if matches(n, "^[0-9]{12}$") || matches(n, "^[0-9]{15}$") { return .fedex }
        if matches(n, "^[0-9]{20}$") { return .usps }      // USPS (Certified 7…, older 20-digit); FedEx is told apart by context
        return .unknown
    }

    /// A USPS "420 + ZIP" prefix (scanned barcodes) stripped down to the 22-digit tracking number.
    static func stripZipPrefix(_ n: String) -> String {
        guard n.hasPrefix("420"), n.count == 30 || n.count == 34 else { return n }
        return String(n.suffix(22))
    }

    /// Every tracking number in the text, first seen first, no duplicates.
    /// `hint` is the carrier the email is from (sender), used for the bare-digit formats.
    static func find(in text: String, hint: PackageCarrier? = nil) -> [Match] {
        var out: [Match] = []
        func add(_ number: String, _ carrier: PackageCarrier) {
            let n = stripZipPrefix(normalize(number))
            if !out.contains(where: { $0.number == n }) { out.append(Match(number: n, carrier: carrier)) }
        }
        let upper = text.uppercased()
        // Strong formats.
        for m in captures(upper, "(?<![0-9A-Z])(1Z[0-9A-Z]{16})(?![0-9A-Z])") { add(m.text, .ups) }
        for m in captures(upper, "(?<![0-9A-Z])(TBA[0-9]{12})(?![0-9])") { add(m.text, .amazon) }
        for m in captures(upper, "(?<![0-9A-Z])((?:EA|EC|CP|RA|LZ|LX|RR|UA)[0-9]{9}US)(?![0-9A-Z])") { add(m.text, .usps) }
        for m in captures(upper, "(?<![0-9A-Z])((?:JJD|JD)[0-9]{16,18})(?![0-9])") { add(m.text, .dhl) }
        // Digit runs, also printed in groups ("9400 1000 0000 0000 0000 00").
        for m in captures(upper, "(?<![0-9A-Z-])([0-9]{4}(?: ?[0-9]{2,4}){2,8})(?![0-9A-Z-])") {
            let n = normalize(m.text)
            if matches(n, "^9[2-5][0-9]{20}$") || matches(n, "^420[0-9]{5}([0-9]{4})?9[2-5][0-9]{20}$") { add(n, .usps); continue }
            guard [10, 12, 15, 20].contains(n.count) else { continue }
            guard let c = contextCarrier(upper, at: m.range, hint: hint) else { continue }
            switch n.count {
            case 10: if c == .dhl { add(n, .dhl) }
            case 12, 15: if c == .fedex || c == .unknown { add(n, .fedex) }
            case 20: add(n, c == .fedex ? .fedex : .usps)
            default: break
            }
        }
        return out
    }

    /// The carrier a bare digit run belongs to from the words just before it: "tracking" (any carrier,
    /// `.unknown` unless the hint or a carrier word says which) or a carrier name. Nil when nothing says
    /// it's a tracking number, or when the words right before it say "order", "phone" or "account".
    static func contextCarrier(_ upper: String, at range: Range<String.Index>, hint: PackageCarrier?) -> PackageCarrier? {
        let start = upper.index(range.lowerBound, offsetBy: -60, limitedBy: upper.startIndex) ?? upper.startIndex
        let before = String(upper[start..<range.lowerBound])
        let near = String(before.suffix(22))
        for bad in ["ORDER", "PHONE", "CALL", "TEL", "ACCOUNT", "INVOICE", "REFERENCE", "CONFIRMATION", "ZIP"] where near.contains(bad) {
            return nil
        }
        var named: PackageCarrier?
        if before.contains("FEDEX") { named = .fedex }
        else if before.contains("USPS") || before.contains("POSTAL") { named = .usps }
        else if matches(before, "\\bDHL\\b") { named = .dhl }
        else if matches(before, "\\bUPS\\b") { named = .ups }
        let saysTracking = before.contains("TRACKING") || before.contains("TRACK #") || before.contains("TRACKING#")
        guard saysTracking || named != nil else { return nil }
        if let named { return named }
        if let hint, hint != .other, hint != .unknown { return hint }
        return .unknown
    }

    // MARK: Order numbers

    /// The order number: Amazon's 3-7-7 format first, else "Order #A1234" / "Order number: 12345" (needs a digit).
    static func orderNumber(in text: String) -> String? {
        if let m = captures(text, "(?<![0-9])([0-9]{3}-[0-9]{7}-[0-9]{7})(?![0-9])").first { return m.text }
        let pattern = "(?i)order\\s*(?:number|no\\.?|num|id)?\\s*(?:is)?\\s*[:#]?\\s*#?\\s*([A-Z0-9][A-Z0-9-]{3,24})"
        for m in captures(text, pattern) {
            let v = m.text.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            guard v.contains(where: \.isNumber), v.count >= 4 else { continue }
            return v
        }
        return nil
    }

    // MARK: Regex plumbing

    struct Capture { var text: String; var range: Range<String.Index> }

    static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    /// First capture group of every match (the whole match when there's no group).
    static func captures(_ s: String, _ pattern: String) -> [Capture] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            let r = m.numberOfRanges > 1 ? m.range(at: 1) : m.range
            guard r.location != NSNotFound, let range = Range(r, in: s) else { return nil }
            return Capture(text: String(s[range]), range: range)
        }
    }
}
