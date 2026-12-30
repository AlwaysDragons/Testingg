import Foundation

/// Check-in alerts as one-shot notifications for the next few days, so a check-in already done today
/// doesn't still buzz at its time (a daily repeating alert can't skip a day). Rescheduled on every launch,
/// on settings changes and after each check-in; ids keep the "checkin.morning" prefix the tap handler reads.
enum CheckinAlertPlan {
    /// Days ahead to schedule (today included). Kept small: check-ins share iOS's 64 pending slots with reminders.
    static let days = 4

    /// When to alert: the time on each of the next `days` days, skipping a time already past and today when done.
    static func fireDates(minutes: Int, doneToday: Bool, now: Date = Date(), days: Int = days, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return (0..<max(0, days)).compactMap { offset -> Date? in
            if offset == 0 && doneToday { return nil }
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let at = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day), at > now else { return nil }
            return at
        }
    }

    /// "checkin.morning.2026-12-30"
    static func id(type: String, at: Date, calendar: Calendar = .current) -> String {
        "checkin.\(type)." + LifeCoding.dayString(at, calendar: calendar)
    }

    /// The check-in type a notification id opens ("checkin.evening.2026-12-30" → "evening"); nil if it isn't one.
    static func type(fromNotificationId id: String) -> String? {
        let parts = id.split(separator: ".")
        guard parts.count >= 2, parts[0] == "checkin", ["morning", "evening"].contains(String(parts[1])) else { return nil }
        return String(parts[1])
    }
}
