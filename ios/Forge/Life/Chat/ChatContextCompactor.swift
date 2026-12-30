import Foundation

/// Squeezes the phone context sent with each chat message (AI round 5) without dropping a fact:
/// one space for any run of spaces or line breaks, "9 AM" for "9:00 AM", empty "Label:" parts and exact repeats
/// left out, and the 7-day calendar line dropped when the 3-week look-ahead (same events, same [ev-…] ids) is there.
/// Parts are the ". "-separated pieces the context is built from (LifeTabs.deviceContext, ChatAhead). Pure.
enum ChatContextCompactor {
    /// Repeats shorter than this are kept (a short part like "Units: lb" can legitimately appear in two blocks).
    static let minRepeat = 24

    static func compact(_ text: String) -> String {
        // 1. Whitespace: the model reads one space the same as a line break or a run of spaces.
        var s = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        // 2. "9:00 AM" → "9 AM" (the times the app writes are 12-hour; minutes other than :00 stay).
        s = s.replacingOccurrences(of: #"\b(\d{1,2}):00 ?(AM|PM)\b"#, with: "$1 $2", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespaces)

        // 3. Parts: drop empty ones, labels with nothing after them, and exact repeats.
        let parts = s.components(separatedBy: ". ")
        // Only a whole look-ahead (not one cut short with "…") stands in for the 7-day line.
        let hasAhead = parts.contains { $0.hasPrefix("Next 3 weeks (") && $0.contains("[ev-") } && !s.hasSuffix("…")
        var seen = Set<String>()
        var out: [String] = []
        for raw in parts {
            let p = raw.trimmingCharacters(in: .whitespaces)
            if p.isEmpty || p == "." { continue }
            if p.hasSuffix(":") && !p.dropLast().contains(":") { continue }
            // The 3-week look-ahead lists the same events with the same ids (from tomorrow on, 21 days).
            if hasAhead && p.hasPrefix("Calendar next 7 days:") { continue }
            if p.count >= minRepeat && !seen.insert(p).inserted { continue }
            out.append(p)
        }
        return out.joined(separator: ". ")
    }
}
