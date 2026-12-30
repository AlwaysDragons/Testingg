import Foundation

/// One line under a just-saved reminder saying whether (and when) it will actually alert, so a
/// reminder added by voice or quick add never fails silently: "Alert at 7 AM, after quiet hours",
/// "Notifications are off. Turn them on in Settings → Reminders.", "No alert: Silent".
enum ReminderAlertNote {
    enum Permission: Equatable, Sendable { case allowed, denied, unknown }

    static func note(at: Date, mode: String, notificationsEnabled: Bool, permission: Permission,
                     quietStart: String?, quietEnd: String?, now: Date = Date(), calendar: Calendar = .current) -> String? {
        switch mode {
        case "none": return "No alert: this reminder is silent."
        case "app": break
        default: return nil   // Apple Reminders alerts on its own
        }
        guard notificationsEnabled else { return "Notifications are off. Turn them on in Settings → Reminders." }
        if permission == .denied { return "Notifications are off for Forge in iOS Settings, so this won't alert." }
        let alert = ReminderDates.alertTime(at, calendar: calendar)
        let fire = QuietHours.adjust(alert, start: quietStart, end: quietEnd, calendar: calendar)
        guard fire > now else { return "That time has passed, so it won't alert." }
        if fire != alert {
            return "Alert at " + ReminderDates.label(fire, now: now, calendar: calendar) + ", after quiet hours."
        }
        if ReminderDates.isDateOnly(at, calendar: calendar) {
            return "Alert at " + ReminderDates.clock(alert, calendar: calendar) + " that day."
        }
        return nil   // alerts when it says
    }
}
