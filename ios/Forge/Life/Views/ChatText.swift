import SwiftUI

/// Renders an assistant reply for reading on a phone: paragraphs with breathing room, bullets with a
/// hanging indent, "Label:" leads in bold, and inline **bold** / *italic*. Plain text otherwise.
struct ChatText: View {
    let text: String

    enum Block: Hashable { case heading(String), bullet(String), numbered(String, String), paragraph(String) }

    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        func flush() { if !para.isEmpty { out.append(.paragraph(para.joined(separator: " "))); para = [] } }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("#") {
                flush(); out.append(.heading(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
            } else if let r = line.range(of: #"^[-•*]\s+"#, options: .regularExpression) {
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
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: src, options: opts)) ?? AttributedString(s)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m - 4) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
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
