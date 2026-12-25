import Foundation

/// Cleaning email bodies down to what you wrote (no quoted replies, signatures or phone footers).
enum GmailText {
    /// The part of a sent email you wrote yourself.
    static func stripQuoted(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var kept: [String] = []
        var i = 0
        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)
            // Signature delimiter ("-- ") and the quoted-reply markers end what you wrote.
            if raw == "-- " || line == "--" { break }
            if line.hasPrefix(">") { break }
            if isAttribution(line) { break }
            // "On Mon, Dec 22, 2026 at 9:14 AM Sam Lee <sam@x.com>" + next line "wrote:" (Gmail wraps it).
            if line.hasPrefix("On "), i + 1 < lines.count,
               isAttribution(line + " " + lines[i + 1].trimmingCharacters(in: .whitespaces)) { break }
            if line.range(of: "^-{2,}\\s*(Original Message|Forwarded message)\\s*-{2,}$", options: [.regularExpression, .caseInsensitive]) != nil { break }
            if line.hasPrefix("________________") { break }
            // Outlook-style header block: "From: ..." then "Sent:"/"Date:" soon after.
            if line.hasPrefix("From:"), lines[(i + 1)..<min(lines.count, i + 4)].contains(where: {
                let t = $0.trimmingCharacters(in: .whitespaces)
                return t.hasPrefix("Sent:") || t.hasPrefix("Date:") || t.hasPrefix("To:")
            }) { break }
            if isDeviceFooter(line) { i += 1; continue }
            kept.append(raw)
            i += 1
        }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isAttribution(_ line: String) -> Bool {
        line.range(of: "^On .{4,200}wrote:$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isDeviceFooter(_ line: String) -> Bool {
        line.range(of: "^(Sent from my (iPhone|iPad|Android|phone|mobile device|Galaxy.*)|Get Outlook for (iOS|Android)|Sent from Mail for Windows|Sent with Proton Mail.*)$",
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func stripHTML(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<br\\s*/?>|</p>|</div>|</li>", with: "\n", options: .regularExpression)
        // Gmail's quoted part.
        if let r = s.range(of: "<div class=\"gmail_quote", options: .caseInsensitive) { s = String(s[..<r.lowerBound]) }
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (k, v) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&#x27;": "'"] {
            s = s.replacingOccurrences(of: k, with: v)
        }
        return s.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A compact description of how you write email, from your recent sent mail.
struct GmailStyleProfile: Codable, Equatable {
    var summary: String
    var sampleCount: Int
    var updatedAt: Date
    /// "claude" when your Claude key summarized it, "heuristic" otherwise.
    var source: String
}

/// Local rules (no AI): greeting and sign-off habits, length, tone, punctuation and emoji, repeated phrases.
enum GmailStyleHeuristics {
    struct Stats: Equatable {
        var count: Int
        var greeting: String?
        var signOff: String?
        var medianWords: Int
        var exclamationShare: Double
        var emojiShare: Double
        var lowercaseStartShare: Double
        var contractionShare: Double
        var phrases: [String]
        var tone: String
    }

    static let greetings = ["hey there", "hi there", "good morning", "good afternoon", "hello", "hey", "hi", "dear", "yo", "morning", "howdy"]
    static let closings = ["thanks so much", "thank you", "thanks", "thx", "best regards", "kind regards", "regards", "best", "cheers",
                           "sincerely", "talk soon", "take care", "appreciate it", "see you", "warmly", "all the best"]

    static func stats(_ bodies: [String]) -> Stats {
        let texts = bodies.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let n = texts.count
        guard n > 0 else {
            return Stats(count: 0, greeting: nil, signOff: nil, medianWords: 0, exclamationShare: 0, emojiShare: 0,
                         lowercaseStartShare: 0, contractionShare: 0, phrases: [], tone: "unknown")
        }
        var greetingCounts: [String: Int] = [:]
        var closingCounts: [String: Int] = [:]
        var words: [Int] = []
        var excl = 0, emoji = 0, lower = 0, contr = 0, formal = 0
        var phraseDocs: [String: Int] = [:]
        for t in texts {
            let lines = t.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if let first = lines.first, let g = greeting(in: first) { greetingCounts[g, default: 0] += 1 }
            if let c = closing(in: lines) { closingCounts[c, default: 0] += 1 }
            let ws = tokens(t)
            words.append(ws.count)
            if t.contains("!") { excl += 1 }
            if t.unicodeScalars.contains(where: isEmoji) { emoji += 1 }
            if let f = t.first, f.isLetter, f.isLowercase { lower += 1 }
            if t.range(of: "\\b\\w+'(s|t|re|ll|ve|m|d)\\b", options: .regularExpression) != nil || t.contains("’") { contr += 1 }
            let lt = t.lowercased()
            if lt.hasPrefix("dear") || lt.contains("sincerely") || lt.contains("kind regards") || lt.contains("best regards") { formal += 1 }
            let lw = ws.map { $0.lowercased() }
            var seen = Set<String>()
            for k in [2, 3] where lw.count >= k {
                for i in 0...(lw.count - k) {
                    let gram = lw[i..<(i + k)]
                    if gram.allSatisfy({ stopwords.contains($0) }) { continue }
                    seen.insert(gram.joined(separator: " "))
                }
            }
            for p in seen { phraseDocs[p, default: 0] += 1 }
        }
        let minDocs = max(3, Int((Double(n) * 0.15).rounded()))
        let phrases = phraseDocs.filter { $0.value >= minDocs && !$0.key.split(separator: " ").contains(where: { closingWords.contains(String($0)) }) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : ($0.key.count != $1.key.count ? $0.key.count > $1.key.count : $0.key < $1.key) }
            .map(\.key)
        // Drop phrases contained in a longer one already kept.
        var kept: [String] = []
        for p in phrases where !kept.contains(where: { $0.contains(p) || p.contains($0) }) {
            kept.append(p)
            if kept.count == 5 { break }
        }
        let sorted = words.sorted()
        let share = { (x: Int) in Double(x) / Double(n) }
        let tone: String
        if share(formal) >= 0.3 { tone = "formal" }
        else if share(lower) >= 0.3 || share(emoji) >= 0.2 || share(contr) >= 0.5 { tone = "casual" }
        else { tone = "friendly, neutral" }
        return Stats(count: n, greeting: top(greetingCounts, n: n), signOff: top(closingCounts, n: n), medianWords: sorted[sorted.count / 2],
                     exclamationShare: share(excl), emojiShare: share(emoji), lowercaseStartShare: share(lower),
                     contractionShare: share(contr), phrases: kept, tone: tone)
    }

    /// One line for the assistant: "greets with "Hey <name>," · signs off "Thanks," · short (median 42 words) · casual ...".
    static func summary(_ s: Stats) -> String {
        guard s.count > 0 else { return "Not enough sent email to learn from" }
        var parts: [String] = []
        parts.append(s.greeting.map { "greets with \"\($0)\"" } ?? "usually no greeting")
        parts.append(s.signOff.map { "signs off \"\($0)\"" } ?? "usually no sign-off")
        let length = s.medianWords < 40 ? "short" : s.medianWords < 120 ? "medium length" : "long"
        parts.append("\(length) (median \(s.medianWords) words)")
        parts.append(s.tone)
        if s.lowercaseStartShare >= 0.3 { parts.append("often starts lowercase") }
        parts.append(s.exclamationShare >= 0.4 ? "uses exclamation marks often" : s.exclamationShare >= 0.15 ? "some exclamation marks" : "rarely uses exclamation marks")
        parts.append(s.emojiShare >= 0.2 ? "uses emoji" : "no emoji")
        if !s.phrases.isEmpty { parts.append("common phrases: " + s.phrases.map { "\"\($0)\"" }.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    /// "Hey Sam," → "Hey <name>,"; "Hi," → "Hi,"; nil when the first line isn't a greeting.
    static func greeting(in firstLine: String) -> String? {
        let l = firstLine.lowercased()
        guard firstLine.count <= 40, let g = greetings.first(where: { l == $0 || l.hasPrefix($0 + " ") || l.hasPrefix($0 + ",") || l.hasPrefix($0 + "!") }) else { return nil }
        let rest = firstLine.dropFirst(g.count)
        let punct = firstLine.last.map { ",!.:".contains($0) ? String($0) : "" } ?? ""
        let word = firstLine.prefix(g.count)
        let hasName = rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,!.:")).isEmpty == false
        return String(word) + (hasName ? " <name>" : "") + punct
    }

    /// The closing line near the end ("Thanks," "Best," "- R"), as written. Nil when there's none.
    static func closing(in lines: [String]) -> String? {
        for line in lines.suffix(3).reversed() {
            let l = line.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ,!.-–—"))
            if line.count <= 30, let c = closings.first(where: { l == $0 || l.hasPrefix($0 + " ") || l.hasPrefix($0 + ",") }) {
                let rest = line.trimmingCharacters(in: .whitespaces).dropFirst(c.count)
                let punct = rest.first.map { ",!.".contains($0) ? String($0) : "" } ?? ""
                return String(line.trimmingCharacters(in: .whitespaces).prefix(c.count)) + punct
            }
        }
        return nil
    }

    static func tokens(_ t: String) -> [String] {
        t.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'’")).inverted).filter { !$0.isEmpty }
    }

    static func isEmoji(_ u: Unicode.Scalar) -> Bool {
        u.properties.isEmojiPresentation || (u.properties.isEmoji && u.value > 0x2000 && u.value != 0x2019)
    }

    private static func top(_ counts: [String: Int], n: Int) -> String? {
        guard let best = counts.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }),
              Double(best.value) / Double(n) >= 0.25 else { return nil }
        return best.key
    }

    static let closingWords: Set<String> = ["thanks", "best", "regards", "cheers", "sincerely"]
    static let stopwords: Set<String> = ["the", "a", "an", "and", "or", "to", "of", "in", "on", "for", "at", "is", "it", "i", "you",
                                         "we", "be", "this", "that", "with", "as", "my", "me", "your", "if", "so", "are", "was", "but", "do", "have", "will", "can", "just", "not", "s", "t"]
}

/// The saved profile (UserDefaults; on this phone only) and building it from Gmail.
@MainActor
enum GmailStyleStore {
    static let key = "gmail.styleProfile"

    static func load() -> GmailStyleProfile? {
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(GmailStyleProfile.self, from: d)
    }

    static func save(_ p: GmailStyleProfile) {
        if let d = try? JSONEncoder().encode(p) { UserDefaults.standard.set(d, forKey: key) }
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }

    /// Reads your last ~40 sent emails, keeps what you wrote, and builds the profile: with your Claude key a short
    /// Claude summary (straight to Anthropic, nothing saved in chat), otherwise local rules.
    static func learn(auth: GmailAuth, claudeKey: String, model: String) async throws -> GmailStyleProfile {
        let client = GmailClient(auth: auth)
        let refs = try await client.listMessages(query: "in:sent -in:chats", max: 40)
        let messages = await client.messages(refs, full: true)
        let bodies = messages.compactMap { $0.plainText }.map(GmailText.stripQuoted).filter { $0.count >= 8 }
        guard !bodies.isEmpty else { throw GmailError.google("No sent emails to learn from yet.") }
        var summary = GmailStyleHeuristics.summary(GmailStyleHeuristics.stats(bodies))
        var source = "heuristic"
        let key = claudeKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty, let ai = try? await claudeSummary(bodies: bodies, apiKey: key, model: model) {
            summary = ai
            source = "claude"
        }
        let p = GmailStyleProfile(summary: String(summary.prefix(500)), sampleCount: bodies.count, updatedAt: Date(), source: source)
        save(p)
        return p
    }

    static let instruction = """
    These are emails I wrote (quoted replies removed), separated by "=====". Describe my email writing style so an assistant can draft emails that sound like me. \
    Reply with one line under 70 words, no names of other people, no email addresses, in this shape: \
    greeting: ...; sign-off: ...; length: ...; tone: ...; punctuation/emoji: ...; common phrases: "...", "...".
    """

    nonisolated static func claudeSummary(bodies: [String], apiKey: String, model: String) async throws -> String {
        var joined = ""
        for b in bodies {
            let piece = String(b.prefix(600))
            if joined.count + piece.count > 12_000 { break }
            joined += piece + "\n=====\n"
        }
        let text = try await ClaudeClient(apiKey: apiKey, model: model)
            .send(system: "You describe writing style concisely.", messages: [.init(role: "user", content: instruction + "\n\n" + joined)], maxTokens: 300)
        let line = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { throw APIError.badResponse }
        return line
    }
}
