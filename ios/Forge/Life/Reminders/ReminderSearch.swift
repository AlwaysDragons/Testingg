import Foundation

/// Reminders search: every typed word must appear in the title or notes, any case. Pure.
enum ReminderSearch {
    static func matches(_ r: Reminder, query: String) -> Bool {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let text = (r.title + " " + (r.notes ?? "")).lowercased()
        return words.allSatisfy { text.contains($0) }
    }
}
