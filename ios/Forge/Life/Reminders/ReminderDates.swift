import Foundation

/// Date rules for reminders, shared by Home, Today, the Reminders list, notifications and the assistant.
/// Pure, so the same reminder reads the same everywhere.
///
/// Date-only reminders: Apple Reminders stores "a day, no time" as date components without an hour,
/// which arrive here as exactly local midnight. There is no separate flag in the schema, so a
/// `remind_at` at exactly 12:00:00 AM local time is treated as date-only: it shows just the day and
/// isn't overdue until that day has ended.
enum ReminderDates {
    // MARK: Date-only

    static func isDateOnly(_ date: Date, calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        return (c.hour ?? 0) == 0 && (c.minute ?? 0) == 0 && (c.second ?? 0) == 0
    }

    static func isDateOnly(_ r: Reminder, calendar: Calendar = .current) -> Bool {
        r.remindAt.map { isDateOnly($0, calendar: calendar) } ?? false
    }

    /// The moment a reminder becomes overdue: its time, or the end of its day when it has no time.
    static func deadline(_ at: Date, calendar: Calendar = .current) -> Date {
        guard isDateOnly(at, calendar: calendar) else { return at }
        let start = calendar.startOfDay(for: at)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
    }

    /// A date that stays timed even at midnight (12:00 AM would read as date-only): 12:01 AM instead.
    static func keepTimed(_ date: Date, calendar: Calendar = .current) -> Date {
        isDateOnly(date, calendar: calendar) ? date.addingTimeInterval(60) : date
    }

    /// Local midnight of the date's day: how a date-only reminder is stored.
    static func dateOnly(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: date)
    }

    // MARK: Buckets

    static func isOpen(_ r: Reminder) -> Bool { !r.isDone && r.syncStatus != "pending_delete" }

    static func isOverdue(_ r: Reminder, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard isOpen(r), let at = r.remindAt else { return false }
        return isOverdue(at, now: now, calendar: calendar)
    }

    static func isOverdue(_ at: Date, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        deadline(at, calendar: calendar) <= now
    }

    /// Open and due before the end of today (includes overdue).
    static func isDueByEndOfToday(_ r: Reminder, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard isOpen(r), let at = r.remindAt else { return false }
        return at < endOfDay(now, calendar: calendar)
    }

    /// Open, due today and not yet overdue.
    static func isDueLaterToday(_ r: Reminder, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        isDueByEndOfToday(r, now: now, calendar: calendar) && !isOverdue(r, now: now, calendar: calendar)
    }

    /// Open overdue reminders, oldest first.
    static func overdue(_ reminders: [Reminder], now: Date = Date(), calendar: Calendar = .current) -> [Reminder] {
        reminders.filter { isOverdue($0, now: now, calendar: calendar) }.sorted { sortKey($0) < sortKey($1) }
    }

    static func endOfDay(_ date: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
    }

    /// Timed reminders by time; a date-only one sorts after that day's timed ones.
    static func sortKey(_ r: Reminder, calendar: Calendar = .current) -> Date {
        guard let at = r.remindAt else { return .distantFuture }
        return isDateOnly(at, calendar: calendar) ? deadline(at, calendar: calendar).addingTimeInterval(-1) : at
    }

    // MARK: Labels (12-hour clock)

    /// "4 PM", "4:30 PM". Always 12-hour, whatever the device's region setting.
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = calendar.component(.minute, from: date) == 0 ? "h a" : "h:mm a"
        return f.string(from: date)
    }

    /// Short, one-line due label: "3 days late", "Yesterday", "Today 4 PM", "Today", "Tomorrow 9 AM",
    /// "Fri", "Jan 3", "Jan 3, 2028 9 AM". A date-only reminder never shows a time.
    static func label(_ at: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = isDateOnly(at, calendar: calendar) ? nil : clock(at, calendar: calendar)
        func with(_ day: String) -> String { time.map { day + " " + $0 } ?? day }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: at), to: calendar.startOfDay(for: now)).day ?? 0
        if days >= 2 { return "\(days) days late" }
        if days == 1 { return "Yesterday" }
        if days == 0 { return with("Today") }
        if days == -1 { return with("Tomorrow") }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        if days >= -6 {
            f.dateFormat = "EEE"
        } else if calendar.component(.year, from: at) == calendar.component(.year, from: now) {
            f.dateFormat = "MMM d"
        } else {
            f.dateFormat = "MMM d, yyyy"
        }
        return with(f.string(from: at))
    }

    /// Spoken form for VoiceOver: "Overdue, 3 days late" / "Due today 4 PM".
    static func accessibilityLabel(_ at: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        (isOverdue(at, now: now, calendar: calendar) ? "Overdue, " : "Due ") + label(at, now: now, calendar: calendar)
    }

    // MARK: Notifications

    /// A date-only reminder alerts in the morning of its day (Apple Reminders does the same), not at midnight.
    static let dateOnlyAlertHour = 9

    static func alertTime(_ at: Date, calendar: Calendar = .current) -> Date {
        guard isDateOnly(at, calendar: calendar) else { return at }
        return calendar.date(bySettingHour: dateOnlyAlertHour, minute: 0, second: 0, of: at) ?? at
    }
}
