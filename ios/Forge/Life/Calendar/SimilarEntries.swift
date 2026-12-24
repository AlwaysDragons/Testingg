import Foundation

/// A reminder that looks like a calendar event on the same day ("Bros: holiday pressure washing push"
/// and the all-day "Holiday pressure washing push"). Only ever a suggestion: nothing is merged, and
/// a link is a note on this device that you make yourself. Pure, unit-tested.
enum SimilarEntries {
    /// Filler words that say nothing about what an entry is.
    private static let stopwords: Set<String> = ["the", "and", "for", "with", "a", "an", "to", "of", "on", "at", "in", "my", "day", "today"]

    /// Lowercased words of 3+ letters or digits, minus filler. "Bros:" prefixes count as a word.
    static func tokens(_ s: String) -> Set<String> {
        Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { $0.count >= 3 && !stopwords.contains($0) })
    }

    /// Similar when they share two or more words, or every word of the shorter title appears in the other.
    static func isSimilar(_ a: String, _ b: String) -> Bool {
        let ta = tokens(a), tb = tokens(b)
        guard !ta.isEmpty, !tb.isEmpty else { return false }
        let shared = ta.intersection(tb).count
        return shared >= 2 || shared == min(ta.count, tb.count)
    }

    /// The first event on the reminder's day whose title looks like the reminder's. nil without a date.
    static func match(_ reminder: Reminder, events: [CalEvent], calendar: Calendar = .current) -> CalEvent? {
        guard let at = reminder.remindAt else { return nil }
        let dayStart = calendar.startOfDay(for: at)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        return events.first { e in e.start < dayEnd && e.end > dayStart && isSimilar(reminder.title, e.title) }
    }
}

/// Reminder ↔ calendar event links you chose, and "not the same" answers, kept on this device.
enum ReminderEventLinks {
    struct EventLink: Codable, Equatable { var eventId: String; var title: String }

    private static let linksKey = "reminders.eventLinks"
    private static let dismissedKey = "reminders.eventLinksDismissed"

    static func link(for reminderId: UUID, defaults: UserDefaults = .standard) -> EventLink? {
        all(defaults)[reminderId.uuidString]
    }

    static func save(_ link: EventLink, for reminderId: UUID, defaults: UserDefaults = .standard) {
        var d = all(defaults)
        d[reminderId.uuidString] = link
        if let data = try? JSONEncoder().encode(d) { defaults.set(data, forKey: linksKey) }
    }

    static func unlink(_ reminderId: UUID, defaults: UserDefaults = .standard) {
        var d = all(defaults)
        d[reminderId.uuidString] = nil
        if let data = try? JSONEncoder().encode(d) { defaults.set(data, forKey: linksKey) }
    }

    /// "Not the same": that event is never suggested for this reminder again.
    static func dismiss(_ eventId: String, for reminderId: UUID, defaults: UserDefaults = .standard) {
        var s = Set(defaults.stringArray(forKey: dismissedKey) ?? [])
        s.insert(reminderId.uuidString + "|" + eventId)
        defaults.set(Array(s), forKey: dismissedKey)
    }

    static func isDismissed(_ eventId: String, for reminderId: UUID, defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: dismissedKey) ?? []).contains(reminderId.uuidString + "|" + eventId)
    }

    /// Drops everything (on sign-out).
    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: linksKey)
        defaults.removeObject(forKey: dismissedKey)
    }

    private static func all(_ defaults: UserDefaults) -> [String: EventLink] {
        guard let data = defaults.data(forKey: linksKey),
              let d = try? JSONDecoder().decode([String: EventLink].self, from: data) else { return [:] }
        return d
    }
}
