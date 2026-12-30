import Foundation

// Round 8 (AI chat): short chat titles from the assistant, the history list grouped by day, saved prompts
// you can send again with one tap, and a length counter near the 4,000-character limit. Pure logic only;
// the views are in ChatViews.swift.

/// Names for chats. The server returns `title` on a new chat's first turn (and has already saved it).
enum ChatTitles {
    static let maxChars = 48

    /// One line, no wrapping quotes, at most 48 characters; nil when nothing readable is left.
    static func cleaned(_ raw: String) -> String? {
        let oneLine = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let quotes = CharacterSet(charactersIn: "\"'\u{201C}\u{201D}\u{2018}\u{2019}")
        let t = oneLine.trimmingCharacters(in: quotes).trimmingCharacters(in: .whitespaces)
        guard t.rangeOfCharacter(from: .alphanumerics) != nil else { return nil }
        return t.count > maxChars ? String(t.prefix(maxChars - 1)).trimmingCharacters(in: .whitespaces) + "…" : t
    }

    /// The new title is used only while the chat still has the one the app saved (a rename you made wins).
    static func shouldApply(current: String, saved: String, new: String) -> Bool {
        current == saved && new != saved
    }
}

/// The chat history list in sections: Today, Yesterday, Previous 7 days, then by month ("November", "Dec 2025").
enum ChatHistoryGroups {
    struct Group: Equatable {
        let title: String
        let threads: [ChatThread]
    }

    static func group(_ threads: [ChatThread], now: Date = Date(), calendar: Calendar = .current) -> [Group] {
        let today = calendar.startOfDay(for: now)
        var order: [String] = []
        var buckets: [String: [ChatThread]] = [:]
        for t in threads.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            let key = label(for: t.updatedAt, today: today, now: now, calendar: calendar)
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(t)
        }
        return order.map { Group(title: $0, threads: buckets[$0] ?? []) }
    }

    static func label(for date: Date, today: Date, now: Date, calendar: Calendar) -> String {
        let day = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        if days <= 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        if days < 7 { return "Previous 7 days" }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = calendar.locale ?? Locale(identifier: "en_US_POSIX")
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        f.setLocalizedDateFormatFromTemplate(sameYear ? "MMMM" : "MMM yyyy")
        return f.string(from: date)
    }
}

/// Messages you send often ("Plan my day", "Log my usual breakfast"), saved from a long-press on your own message.
/// Shown on a new chat and as chips; kept on this phone only. Newest first, at most 8, no repeats.
struct ChatSavedPrompts: Equatable {
    static let storageKey = "chat.savedPrompts"
    static let limit = 8
    static let maxChars = 200

    private(set) var items: [String] = []

    init(items: [String] = []) { self.items = items }

    /// What can be saved: trimmed, one-line-ish, not empty, short enough to be a chip.
    static func cleaned(_ text: String) -> String? {
        let t = ChatStore.withoutPhotoMarker(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= maxChars else { return nil }
        return t
    }

    func contains(_ text: String) -> Bool {
        guard let t = Self.cleaned(text) else { return false }
        return items.contains { $0.caseInsensitiveCompare(t) == .orderedSame }
    }

    /// Adds to the front (moving it up if it's already saved). Returns false for text that can't be saved.
    @discardableResult
    mutating func add(_ text: String) -> Bool {
        guard let t = Self.cleaned(text) else { return false }
        items.removeAll { $0.caseInsensitiveCompare(t) == .orderedSame }
        items.insert(t, at: 0)
        if items.count > Self.limit { items = Array(items.prefix(Self.limit)) }
        return true
    }

    mutating func remove(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        items.removeAll { $0.caseInsensitiveCompare(t) == .orderedSame }
    }

    static func load(_ defaults: UserDefaults = .standard) -> ChatSavedPrompts {
        let raw = defaults.stringArray(forKey: storageKey) ?? []
        var out = ChatSavedPrompts()
        for s in raw.reversed() { out.add(s) }   // re-cleans and de-dupes what was stored, keeping the order
        return out
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(items, forKey: Self.storageKey)
    }

    /// Chips for a chat: saved prompts first, then the usual suggestions, without repeats, at most `max`.
    static func merged(saved: [String], suggestions: [String], max: Int = 5) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for s in saved + suggestions where seen.insert(s.lowercased()).inserted {
            out.append(s)
            if out.count == max { break }
        }
        return out
    }
}

/// "3,812 / 4,000" under the field once a message gets near the server's limit (ChatStore.maxChars).
enum ChatLength {
    /// Shown from this many characters.
    static let showFrom = 3_500

    static func counter(_ count: Int, limit: Int = ChatStore.maxChars) -> String? {
        guard count >= showFrom else { return nil }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        let n = f.string(from: NSNumber(value: count)) ?? "\(count)"
        let l = f.string(from: NSNumber(value: limit)) ?? "\(limit)"
        return "\(n) / \(l)"
    }

    static func isOver(_ count: Int, limit: Int = ChatStore.maxChars) -> Bool { count > limit }
}
