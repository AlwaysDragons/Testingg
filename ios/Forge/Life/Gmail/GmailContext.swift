import Foundation

/// What the assistant learns about Gmail from the phone: "Gmail: connected" and your style line on every message,
/// and a short list of recent inbox emails (from, subject, date, snippet; never bodies) only when your message is about email.
enum GmailContext {
    /// "email", "gmail", "inbox", "reply to", "draft" … (word match, case-insensitive).
    static func mentionsEmail(_ text: String) -> Bool {
        let l = text.lowercased()
        let words = ["email", "emails", "e-mail", "gmail", "inbox", "mail", "draft", "drafts", "unread", "reply to", "respond to", "write back", "sent me"]
        return words.contains { w in
            l.range(of: "\\b" + NSRegularExpression.escapedPattern(for: w) + "\\b", options: .regularExpression) != nil
        }
    }

    /// "Gmail: connected (you@gmail.com); drafts are saved in your style … Email style: …". Nil when not connected.
    static func line(connected: Bool, email: String?, style: GmailStyleProfile?) -> String? {
        guard connected else { return nil }
        var s = "Gmail: connected" + (email.map { " (\($0))" } ?? "")
        s += "; propose gmail_create_draft / gmail_send, they run only after Confirm"
        if let style { s += ". Email style: " + String(style.summary.prefix(400)) }
        return s
    }

    struct Row: Equatable {
        var id: String
        var threadId: String?
        var from: String
        var subject: String
        var date: Date?
        var snippet: String
        var unread: Bool
    }

    /// "Recent emails (Gmail inbox, newest first; [m:id] for reply_to_message_id): [m:18c…] Sam Lee · "Quote" · Dec 24 · unread · snippet…"
    static func block(_ rows: [Row], limit: Int = 1500, timeZone: TimeZone = .current) -> String? {
        guard !rows.isEmpty else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = timeZone
        df.dateFormat = "MMM d, h:mm a"
        var out = "Recent emails (Gmail inbox, newest first; use the m: id as reply_to_message_id): "
        var first = true
        for r in rows {
            let snippet = r.snippet.count > 90 ? String(r.snippet.prefix(89)) + "…" : r.snippet
            var item = "[m:\(r.id)] \(shortFrom(r.from)) · \"\(r.subject.isEmpty ? "(no subject)" : String(r.subject.prefix(80)))\""
            if let d = r.date { item += " · " + df.string(from: d) }
            if r.unread { item += " · unread" }
            if !snippet.isEmpty { item += " · " + snippet }
            let piece = (first ? "" : " | ") + item
            if out.count + piece.count > limit { break }
            out += piece
            first = false
        }
        return first ? nil : out
    }

    /// "Sam Lee <sam@x.com>" → "Sam Lee <sam@x.com>" kept short: the name and the address when both fit, else the address.
    static func shortFrom(_ from: String) -> String {
        let t = from.trimmingCharacters(in: .whitespaces)
        guard let lt = t.lastIndex(of: "<"), t.hasSuffix(">") else { return String(t.prefix(60)) }
        let name = t[..<lt].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
        let addr = String(t[t.index(after: lt)..<t.index(before: t.endIndex)])
        return name.isEmpty ? addr : "\(name.prefix(40)) <\(addr)>"
    }

    static func row(_ m: GmailClient.Message) -> Row {
        Row(id: m.id, threadId: m.threadId, from: m.header("From") ?? "", subject: m.header("Subject") ?? "",
            date: m.date, snippet: decodeEntities(m.snippet ?? ""), unread: m.labelIds?.contains("UNREAD") ?? false)
    }

    /// Gmail snippets come HTML-escaped.
    static func decodeEntities(_ s: String) -> String {
        var t = s
        // An array, not a dictionary: "&amp;" must go last (a dictionary's order is random, so "&amp;lt;" could become "<").
        let entities: [(String, String)] = [("&#39;", "'"), ("&quot;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")]
        for (k, v) in entities { t = t.replacingOccurrences(of: k, with: v) }
        return t
    }
}

/// Recent inbox emails for the assistant, cached for two minutes so a back-and-forth doesn't refetch.
@MainActor
final class GmailInbox {
    static let shared = GmailInbox()
    private var cached: (at: Date, block: String?)?

    func clear() { cached = nil }

    /// Only when Gmail is connected and the message is about email; nil (and quick) otherwise or on any error.
    func context(for message: String, auth: GmailAuth = .shared) async -> String? {
        guard auth.isConnected, GmailContext.mentionsEmail(message) else { return nil }
        if let c = cached, Date().timeIntervalSince(c.at) < 120 { return c.block }
        let client = GmailClient(auth: auth)
        guard let refs = try? await client.listMessages(query: "in:inbox", max: 15) else { return nil }
        let rows = await client.messages(refs).map(GmailContext.row)
        let block = GmailContext.block(rows)
        cached = (Date(), block)
        return block
    }
}
