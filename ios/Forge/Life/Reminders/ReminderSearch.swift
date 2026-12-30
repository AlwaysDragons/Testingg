import Foundation

/// Reminders search: every typed word must appear in the title or notes (case and accents ignored). Pure.
enum ReminderSearch {
    static func matches(_ r: Reminder, query: String) -> Bool {
        GlobalSearch.matchesAll(r.title + " " + (r.notes ?? ""), query: query)
    }
}
