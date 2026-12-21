import Foundation
import UserNotifications

/// Local notifications for reminders with notify_mode "app" (plus other features' notifications).
/// Permission is asked in context, never on first launch. Actionable: Done, Snooze 10m / 1h / Tomorrow.
/// Rescheduled on launch and after every reminders change; quiet hours push alerts to the window's end.
@MainActor
final class NotificationScheduler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationScheduler()
    private let center = UNUserNotificationCenter.current()
    weak var store: LifeStore?
    /// Lets other features handle taps on their own notifications (e.g. "checkin.morning").
    var tapHandlers: [String: @MainActor (String) -> Void] = [:] {
        didSet {  // taps that launched the app arrive before the handlers are registered
            let taps = pendingTaps
            pendingTaps = []
            taps.forEach(handleTap)
        }
    }
    private var pendingTaps: [String] = []

    private func handleTap(_ requestId: String) {
        if let handler = tapHandlers.first(where: { requestId.hasPrefix($0.key) })?.value { handler(requestId) }
        else if tapHandlers.isEmpty { pendingTaps.append(requestId) }
    }

    static let reminderCategory = "reminder"
    private static let prefix = "reminder."
    private static let maxPending = 50   // iOS keeps at most 64 pending

    func install() {
        center.delegate = self
        let actions = [
            UNNotificationAction(identifier: "done", title: "Done"),
            UNNotificationAction(identifier: "snooze10", title: "Snooze 10 min"),
            UNNotificationAction(identifier: "snooze60", title: "Snooze 1 hour"),
            UNNotificationAction(identifier: "tomorrow", title: "Tomorrow"),
        ]
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.reminderCategory, actions: actions, intentIdentifiers: [])])
    }

    /// Asks once, when the user first turns on notifications or creates an app-notified reminder.
    @discardableResult
    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func isAuthorized() async -> Bool {
        let s = await center.notificationSettings()
        return s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
    }

    /// The reschedule in progress; the next one waits for it (they'd otherwise interleave their
    /// remove/add steps and an older list could re-add a notification a newer one removed).
    private var rescheduleTask: Task<Void, Never>?

    /// Replaces all pending reminder notifications with the current set.
    func reschedule(_ reminders: [Reminder], settings: UserSettings?, now: Date = Date()) async {
        let previous = rescheduleTask
        let task = Task { @MainActor in
            _ = await previous?.value
            await self.replacePending(reminders, settings: settings, now: now)
        }
        rescheduleTask = task
        await task.value
    }

    private func replacePending(_ reminders: [Reminder], settings: UserSettings?, now: Date) async {
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard settings?.notificationsEnabled ?? false, await isAuthorized() else { return }

        let due = reminders
            .filter { $0.notifyMode == "app" && !$0.isDone && $0.syncStatus != "pending_delete" }
            .compactMap { r -> (Reminder, Date)? in
                guard let at = r.remindAt else { return nil }
                let fire = QuietHours.adjust(at, start: settings?.quietHoursStart, end: settings?.quietHoursEnd)
                return fire > now ? (r, fire) : nil
            }
            .sorted { $0.1 < $1.1 }
            .prefix(Self.maxPending)

        for (r, fire) in due {
            let content = UNMutableNotificationContent()
            content.title = r.title
            if let notes = r.notes, !notes.isEmpty { content.body = notes }
            content.sound = .default
            content.categoryIdentifier = Self.reminderCategory
            content.threadIdentifier = "reminders"   // grouped
            content.userInfo = ["reminder_id": r.id.uuidString]
            // Seconds too: a snoozed time like 10:10:45 rescheduled at 10:10:20 would otherwise match
            // 10:10:00, already past, and the notification would never fire.
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
            let request = UNNotificationRequest(identifier: Self.prefix + r.id.uuidString,
                                                content: content, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
            try? await center.add(request)
        }
    }

    /// Schedules (or replaces) a simple local notification for other features (check-ins, briefing, nudges).
    func schedule(id: String, title: String, body: String?, at comps: DateComponents, repeats: Bool) async {
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let content = UNMutableNotificationContent()
        content.title = title
        if let body { content.body = body }
        content.sound = .default
        content.threadIdentifier = id.components(separatedBy: ".").first ?? id
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: repeats)))
    }

    func cancel(ids: [String]) { center.removePendingNotificationRequests(withIdentifiers: ids) }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.content.userInfo["reminder_id"] as? String
        let requestId = response.notification.request.identifier
        let action = response.actionIdentifier
        // Await the action itself: once this returns, iOS may suspend a background-launched app
        // before a fire-and-forget Task has saved "Done" / "Snooze".
        if let id, let uuid = UUID(uuidString: id) {
            await self.handle(action: action, reminder: uuid)
        } else {
            await MainActor.run { self.handleTap(requestId) }
        }
    }

    /// Actions tapped before the dashboard loaded (the app was launched by the notification).
    private var pendingActions: [(action: String, id: UUID)] = []

    /// Runs actions that arrived before the first load. Called after every reload.
    func flushPending() async {
        let actions = pendingActions
        pendingActions = []
        for a in actions { await handle(action: a.action, reminder: a.id) }
    }

    private func handle(action: String, reminder id: UUID) async {
        guard let store, store.hasLoaded else { pendingActions.append((action, id)); return }
        guard let r = store.reminders.first(where: { $0.id == id }) else { return }
        switch action {
        case "done": await store.completeReminder(r)
        case "snooze10": await store.snooze(r, until: Date().addingTimeInterval(10 * 60))
        case "snooze60": await store.snooze(r, until: Date().addingTimeInterval(3600))
        case "tomorrow":
            let base = r.remindAt ?? Date()
            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: max(base, Date())) ?? Date()
            await store.snooze(r, until: tomorrow)
        default: break
        }
    }
}
