import SwiftUI

/// Renders an assistant reply for reading on a phone: paragraphs with breathing room, bullets with a
/// hanging indent, "Label:" leads in bold, inline **bold** / *italic* / `code`, fenced code blocks,
/// quotes, tappable links (Markdown or bare URLs) and the reply's own line breaks. A half-written reply
/// (an unclosed `**` or code fence) never shows raw markers.
struct ChatText: View {
    let text: String

    enum Block: Hashable { case heading(String), bullet(String), numbered(String, String), paragraph(String), code(String), quote(String) }

    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var code: [String]?
        // Lines inside a paragraph keep their line breaks (addresses, short lists without markers).
        func flush() { if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] } }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            // ``` opens and closes a code block; lines inside keep their indentation.
            if line.hasPrefix("```") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if line.isEmpty { flush(); continue }
            // Horizontal rules ("---", "***") are decoration; a blank gap reads the same.
            if line.count >= 3, line.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) { flush(); continue }
            if line.hasPrefix("#") {
                flush(); out.append(.heading(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
            } else if line.hasPrefix(">") {
                flush(); out.append(.quote(line.dropFirst().trimmingCharacters(in: .whitespaces)))
            } else if let r = line.range(of: #"^[-•*+]\s+"#, options: .regularExpression) {
                flush(); out.append(.bullet(String(line[r.upperBound...])))
            } else if let r = line.range(of: #"^\d{1,2}[.)]\s+"#, options: .regularExpression) {
                flush(); out.append(.numbered(String(line[..<r.upperBound]).trimmingCharacters(in: .whitespaces), String(line[r.upperBound...])))
            } else {
                para.append(line)
            }
        }
        flush()
        // A fence still open (the reply is half written): show what's there as code.
        if let c = code, !c.isEmpty { out.append(.code(c.joined(separator: "\n"))) }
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
        styleCode(&out)
        return out
    }

    /// `code` spans: monospaced on a faint inset fill, so commands and names stand apart from prose.
    static func styleCode(_ text: inout AttributedString) {
        for run in text.runs {
            guard let intent = run.inlinePresentationIntent, intent.contains(.code) else { continue }
            text[run.range].font = Font.system(.body, design: .monospaced)
            text[run.range].backgroundColor = DS.Palette.raised
        }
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
        guard plain.contains("."), let detector = ChatTextCache.shared.linkDetector else { return }
        var searchFrom = text.startIndex
        for match in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let url = match.url, let r = Range(match.range, in: plain) else { continue }
            let found = String(plain[r])
            guard let range = text[searchFrom...].range(of: found) else { continue }
            if text[range].link == nil { text[range].link = url }
            searchFrom = range.upperBound
        }
    }

    /// The reply as plain text for VoiceOver: markers gone, one block per line, bullets read as a list.
    static func plain(_ text: String) -> String {
        if let hit = ChatTextCache.shared.plain(text) { return hit }
        let out = plainUncached(text)
        ChatTextCache.shared.setPlain(out, for: text)
        return out
    }

    private static func plainUncached(_ text: String) -> String {
        blocks(splitMore(text).body).map { block -> String in
            switch block {
            case .heading(let t), .paragraph(let t), .quote(let t): return String(inline(t).characters)
            case .bullet(let t): return String(inline(t).characters)
            case .numbered(let n, let t): return n + " " + String(inline(t).characters)
            case .code(let t): return t
            }
        }
        .joined(separator: "\n")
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
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            ForEach(Array(Self.blocks(Self.splitMore(text).body).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let t):
                    Text(Self.inline(t)).font(DS.Typo.bodyEmphasis)
                        .accessibilityAddTraits(.isHeader)
                case .paragraph(let t):
                    Text(Self.inline(t))
                case .bullet(let t):
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                        Circle().fill(DS.Palette.secondary).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                            .accessibilityHidden(true)
                        Text(Self.inline(t, boldLead: true))
                    }
                case .numbered(let n, let t):
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                        Text(n).foregroundStyle(DS.Palette.secondary).monospacedDigit()
                        Text(Self.inline(t, boldLead: true))
                    }
                case .code(let t):
                    // Wraps instead of scrolling sideways (no nested scrolls).
                    Text(t)
                        .font(.system(.callout, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(DS.Space.sm)
                        .background(DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                        .textSelection(.enabled)
                case .quote(let t):
                    HStack(alignment: .top, spacing: DS.Space.sm) {
                        Capsule().fill(DS.Palette.hairlineStrong).frame(width: 3)
                            .accessibilityHidden(true)
                        Text(Self.inline(t)).foregroundStyle(DS.Palette.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .lineSpacing(4)   // roomy, like Claude / ChatGPT; scales with Dynamic Type
        .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview("Reply light") {
    ChatText(text: ChatText.sample).padding(DS.Space.m).dsScreen().preferredColorScheme(.light)
}

#Preview("Reply dark") {
    ChatText(text: ChatText.sample).padding(DS.Space.m).dsScreen().preferredColorScheme(.dark)
}

extension ChatText {
    /// Sample reply for previews: every block kind once.
    static let sample = """
    ## This week
    You trained **3 times** and logged sleep most nights.
    - Push: bench and overhead press
    - Pull: rows, `lat pulldown`
    1. Mow the Oak St lawn
    2. Send the quote
    > Lawn Bros invoices go out Friday.
    ```
    forge://lawnbros/leads
    ```
    Details at https://hevy.com
    """
}

/// Long chats redraw every visible reply when a step arrives or a card changes; the link detector is built once and
/// each reply's VoiceOver text is worked out once (it parses every block), not on every redraw.
final class ChatTextCache: @unchecked Sendable {
    static let shared = ChatTextCache()
    let linkDetector: NSDataDetector? = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private let lock = NSLock()
    private var plainText: [String: String] = [:]
    /// Enough for a long chat; cleared in one go past it (cheap, and the visible replies fill it again).
    static let limit = 300

    func plain(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return plainText[key]
    }

    func setPlain(_ value: String, for key: String) {
        lock.lock(); defer { lock.unlock() }
        if plainText.count >= Self.limit { plainText.removeAll(keepingCapacity: true) }
        plainText[key] = value
    }
}
