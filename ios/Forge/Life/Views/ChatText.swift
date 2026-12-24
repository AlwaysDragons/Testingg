import SwiftUI

/// Renders an assistant reply for reading on a phone: paragraphs with breathing room, bullets with a
/// hanging indent, "Label:" leads in bold, inline **bold** / *italic*, tappable links (Markdown or bare
/// URLs) and the reply's own line breaks. A half-written reply (an unclosed `**`) never shows raw markers.
struct ChatText: View {
    let text: String

    enum Block: Hashable { case heading(String), bullet(String), numbered(String, String), paragraph(String) }

    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        // Lines inside a paragraph keep their line breaks (addresses, short lists without markers).
        func flush() { if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] } }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            // Horizontal rules ("---", "***") are decoration; a blank gap reads the same.
            if line.count >= 3, line.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) { flush(); continue }
            if line.hasPrefix("#") {
                flush(); out.append(.heading(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
            } else if let r = line.range(of: #"^[-•*+]\s+"#, options: .regularExpression) {
                flush(); out.append(.bullet(String(line[r.upperBound...])))
            } else if let r = line.range(of: #"^\d{1,2}[.)]\s+"#, options: .regularExpression) {
                flush(); out.append(.numbered(String(line[..<r.upperBound]).trimmingCharacters(in: .whitespaces), String(line[r.upperBound...])))
            } else {
                para.append(line)
            }
        }
        flush()
        return out
    }

    /// Inline markdown; a bullet's leading "Label:" becomes bold when the model didn't bold it.
    static func inline(_ s: String, boldLead: Bool = false) -> AttributedString {
        var src = s
        if boldLead, !s.hasPrefix("**"), let colon = s.firstIndex(of: ":"), s.distance(from: s.startIndex, to: colon) <= 28 {
            src = "**" + s[..<colon] + ":**" + s[s.index(after: colon)...]
        }
        src = closingDangling(src)
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var out = (try? AttributedString(markdown: src, options: opts)) ?? AttributedString(src.replacingOccurrences(of: "**", with: ""))
        linkBareURLs(&out)
        return out
    }

    /// While a reply is still arriving a `**` (or a backtick) can be open; drop the unmatched one so it
    /// doesn't show as a literal marker.
    static func closingDangling(_ s: String) -> String {
        var t = s
        if t.components(separatedBy: "**").count % 2 == 0, let r = t.range(of: "**", options: .backwards) {
            t.removeSubrange(r)
        }
        if t.filter({ $0 == "`" }).count % 2 == 1, let r = t.range(of: "`", options: .backwards) {
            t.removeSubrange(r)
        }
        return t
    }

    /// Bare "https://…" or "example.com" become tappable, like links the model wrote in Markdown.
    static func linkBareURLs(_ text: inout AttributedString) {
        let plain = String(text.characters)
        guard plain.contains("."), let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return }
        var searchFrom = text.startIndex
        for match in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let url = match.url, let r = Range(match.range, in: plain) else { continue }
            let found = String(plain[r])
            guard let range = text[searchFrom...].range(of: found) else { continue }
            if text[range].link == nil { text[range].link = url }
            searchFrom = range.upperBound
        }
    }

    /// The reply asks for a "More" button when its last line is exactly "More" (see the agent's prompt).
    static func splitMore(_ text: String) -> (body: String, hasMore: Bool) {
        var lines = text.components(separatedBy: .newlines)
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        guard let last = lines.last else { return (text, false) }
        let marker = last.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "*_.…"))
        guard marker.caseInsensitiveCompare("More") == .orderedSame, lines.count > 1 else { return (text, false) }
        lines.removeLast()
        return (lines.joined(separator: "\n"), true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m - 4) {
            ForEach(Array(Self.blocks(Self.splitMore(text).body).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let t):
                    Text(Self.inline(t)).font(DS.Typo.bodyEmphasis)
                case .paragraph(let t):
                    Text(Self.inline(t))
                case .bullet(let t):
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                        Circle().fill(DS.Palette.secondary).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                        Text(Self.inline(t, boldLead: true))
                    }
                case .numbered(let n, let t):
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                        Text(n).foregroundStyle(DS.Palette.secondary).monospacedDigit()
                        Text(Self.inline(t, boldLead: true))
                    }
                }
            }
        }
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
    }
}
