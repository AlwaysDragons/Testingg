import Foundation

/// The snooze menu for a reminder, fitted to the time of day: "In 1 hour", "Later today" (when there's still a
/// day left), "This evening" (before 5 PM), "Tomorrow", "This weekend" (Monday to Thursday), "Next week".
/// Each choice says where it lands ("Tomorrow 9 AM") so you know before you tap. Pure (SnoozeChoicesTests).
struct SnoozeChoice: Equatable, Identifiable, Sendable {
    enum Kind: String, Sendable { case hour, laterToday, evening, tomorrow, weekend, nextWeek }
    var kind: Kind
    var title: String
    var symbol: String
    var date: Date
    var id: String { kind.rawValue }

    /// "Tomorrow 9 AM", "Sat 9 AM": the short label of where it lands.
    func detail(now: Date = Date(), calendar: Calendar = .current) -> String { ReminderDates.label(date, now: now, calendar: calendar) }
}

enum SnoozeChoices {
    static let eveningHour = 18
    static let weekendHour = 9

    /// - Parameter at: the reminder's current time (nil = none). Date-only reminders stay date-only for
    ///   Tomorrow / Next week, like the swipe actions.
    static func choices(at: Date?, now: Date = Date(), calendar: Calendar = .current) -> [SnoozeChoice] {
        var out: [SnoozeChoice] = []
        let hour = calendar.component(.hour, from: now)
        out.append(SnoozeChoice(kind: .hour, title: "In 1 hour", symbol: "clock",
                                date: ReminderDates.keepTimed(now.addingTimeInterval(3600), calendar: calendar)))
        let later = TodayLayout.laterToday(now: now, calendar: calendar)
        if calendar.isDate(later, inSameDayAs: now) {
            out.append(SnoozeChoice(kind: .laterToday, title: "Later today", symbol: "clock.arrow.circlepath", date: later))
        }
        if hour < eveningHour - 1, let evening = calendar.date(bySettingHour: eveningHour, minute: 0, second: 0, of: now),
           evening.timeIntervalSince(later) != 0 {
            out.append(SnoozeChoice(kind: .evening, title: "This evening", symbol: "moon", date: evening))
        }
        let base = at ?? now
        out.append(SnoozeChoice(kind: .tomorrow, title: "Tomorrow", symbol: "sunrise",
                                date: TodayLayout.moveToTomorrow(base, now: now, calendar: calendar)))
        if let weekend = comingSaturday(now: now, calendar: calendar) {
            out.append(SnoozeChoice(kind: .weekend, title: "This weekend", symbol: "sofa", date: weekend))
        }
        out.append(SnoozeChoice(kind: .nextWeek, title: "Next week", symbol: "calendar",
                                date: TodayLayout.moveToNextWeek(base, now: now, calendar: calendar)))
        return out
    }

    /// Saturday 9 AM this week, offered Monday to Thursday only (on Friday "Tomorrow" already is Saturday).
    static func comingSaturday(now: Date, calendar: Calendar = .current) -> Date? {
        let weekday = calendar.component(.weekday, from: now)   // 1 = Sunday … 7 = Saturday (Gregorian)
        guard (2...5).contains(weekday) else { return nil }
        let days = 7 - weekday
        guard let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now)) else { return nil }
        return calendar.date(bySettingHour: weekendHour, minute: 0, second: 0, of: day)
    }
}
