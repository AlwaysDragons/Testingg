import Foundation

/// Which reminder banners already in Notification Center no longer apply. Pure (no UserNotifications),
/// so it is unit tested; `NotificationScheduler` removes them on every reschedule.
enum ReminderAlertCleanup {
    /// Reminder notification ids are "reminder.<uuid>".
    static let prefix = "reminder."

    /// Delivered reminder notifications for reminders that are done, being deleted, no longer app-notified,
    /// or now alert later (snoozed, moved, or a repeat that moved on to its next time). Unknown ids are left alone.
    static func staleDelivered(_ identifiers: [String], reminders: [Reminder], now: Date, calendar: Calendar = .current) -> [String] {
        let byId = Dictionary(reminders.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { a, _ in a })
        return identifiers.filter { identifier in
            guard identifier.hasPrefix(prefix), let r = byId[String(identifier.dropFirst(prefix.count))] else { return false }
            if r.isDone || r.syncStatus == "pending_delete" || r.notifyMode != "app" { return true }
            guard let at = r.remindAt else { return true }
            return ReminderDates.alertTime(at, calendar: calendar) > now
        }
    }
}
