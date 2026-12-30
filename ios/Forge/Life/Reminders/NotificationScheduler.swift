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
    private static let prefix = ReminderAlertCleanup.prefix
    nonisolated private static let maxPending = 50   // iOS keeps at most 64 pending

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
        let all = await center.pendingNotificationRequests().map(\.identifier)
        let pending = all.filter { $0.hasPrefix(Self.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        // Banners already in Notification Center for reminders done, deleted or moved later go away
        // (signed out: all of them), so the list there matches the app.
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        let stale = settings == nil && reminders.isEmpty
            ? delivered.filter { $0.hasPrefix(Self.prefix) }
            : ReminderAlertCleanup.staleDelivered(delivered, reminders: reminders, now: now)
        if !stale.isEmpty { center.removeDeliveredNotifications(withIdentifiers: stale) }
        guard settings?.notificationsEnabled ?? false, await isAuthorized() else { return }

        // Check-ins, briefing, birthdays etc. share iOS's 64 pending slots; past that iOS drops alerts silently.
        let limit = Self.reminderBudget(otherPending: all.count - pending.count)
        let due = Self.alerts(for: reminders, quietStart: settings?.quietHoursStart, quietEnd: settings?.quietHoursEnd, now: now, limit: limit)
        for (r, fire) in due { await add(r, at: fire) }
    }

    /// Slots left for reminder alerts: iOS keeps 64 pending, minus other features' and a small margin.
    nonisolated static func reminderBudget(otherPending: Int) -> Int {
        min(maxPending, max(8, 64 - 4 - max(0, otherPending)))
    }

    /// The reminder alerts to schedule, soonest first: app-notified, open, in the future (after quiet hours),
    /// at most `limit`, and one alert when duplicate rows share a title and minute.
    nonisolated static func alerts(for reminders: [Reminder], quietStart: String?, quietEnd: String?, now: Date,
                                   limit: Int, calendar: Calendar = .current) -> [(Reminder, Date)] {
        let candidates = reminders
            .filter { $0.notifyMode == "app" && !$0.isDone && $0.syncStatus != "pending_delete" }
            .compactMap { r -> (Reminder, Date)? in
                guard let at = r.remindAt else { return nil }
                // Date-only reminders alert in the morning of their day, not at midnight.
                let fire = QuietHours.adjust(ReminderDates.alertTime(at, calendar: calendar), start: quietStart, end: quietEnd, calendar: calendar)
                return fire > now ? (r, fire) : nil
            }
            .sorted { $0.1 < $1.1 }
        var seen = Set<String>()
        var out: [(Reminder, Date)] = []
        for (r, fire) in candidates where out.count < limit {
            let key = r.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() + "|" + String(Int(fire.timeIntervalSince1970 / 60))
            guard seen.insert(key).inserted else { continue }
            out.append((r, fire))
        }
        return out
    }

    /// One reminder's notification (replaces any pending one for it).
    private func add(_ r: Reminder, at fire: Date) async {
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

    /// Cancels every pending notification whose id starts with one of `prefixes`, except `keep`.
    func cancel(prefixes: [String], keep: Set<String> = []) async {
        let ids = await center.pendingNotificationRequests().map(\.identifier)
            .filter { id in !keep.contains(id) && prefixes.contains(where: { id.hasPrefix($0) }) }
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
    }

    /// Removes delivered banners whose id starts with `prefix` (a check-in banner once that check-in is done).
    func removeDelivered(prefix: String) async {
        let ids = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(prefix) }
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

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
            if action == UNNotificationDefaultActionIdentifier {
                // Tapping the banner itself opens Reminders (it used to just open the app).
                await MainActor.run {
                    if let url = URL(string: "forge://reminders") { WidgetDeepLinks.request(url) }
                }
                return
            }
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
        guard let store, store.hasLoaded else {
            // Launched in the background by the action button: the dashboard may never load before
            // iOS suspends the app again, so apply the change straight to the database.
            if await applyDirect(action: action, reminder: id) { return }
            pendingActions.append((action, id)); return
        }
        // Not in the loaded list (made or changed elsewhere since the last reload): apply it straight to the
        // database instead of dropping the tap.
        guard let r = store.reminders.first(where: { $0.id == id }) else {
            if await applyDirect(action: action, reminder: id) { await store.reload(["reminders"]) }
            return
        }
        guard let change = Self.change(for: action, reminder: r) else { return }
        ReminderRepeat.noteAction(action, reminder: r)
        await store.updateReminder(r, change.fields())
    }

    /// What a notification action does to a reminder.
    enum ActionChange: Equatable {
        case complete
        case move(Date)

        func fields(now: Date = Date()) -> Row {
            switch self {
            case .complete: return ["completed_at": .of(now)]
            case .move(let at): return ["remind_at": .of(at), "completed_at": .null]
            }
        }
    }

    /// nil = not a reminder action. A repeating reminder's "Done" moves it to its next occurrence, like Apple Reminders.
    static func change(for action: String, reminder r: Reminder, now: Date = Date(), calendar: Calendar = .current) -> ActionChange? {
        switch action {
        case "done":
            if let rule = SimpleRRule(r.repeatRule), let at = r.remindAt { return .move(ReminderRepeat.nextAfterDone(r, rule: rule, at: at, now: now, calendar: calendar)) }
            return .complete
        case "snooze10": return .move(now.addingTimeInterval(10 * 60))
        case "snooze60": return .move(now.addingTimeInterval(3600))
        // Same time tomorrow; a date-only reminder moves to tomorrow and stays date-only.
        case "tomorrow": return .move(TodayLayout.moveToTomorrow(r.remindAt ?? now, now: now, calendar: calendar))
        default: return nil
        }
    }

    /// Applies an action without the dashboard (background launch). Returns false if it couldn't.
    private func applyDirect(action: String, reminder id: UUID) async -> Bool {
        guard let client = CloudSync().supabase else { return false }
        let repo = LifeRepository(client: client)
        guard let rows: [Reminder] = try? await repo.get("reminders", ["select": "*", "id": "eq.\(id.uuidString.lowercased())"]),
              var r = rows.first else { return false }
        let now = Date()
        guard let change = Self.change(for: action, reminder: r, now: now) else { return true }
        ReminderRepeat.noteAction(action, reminder: r)
        var f = change.fields(now: now)
        f["sync_status"] = .string("pending_push")   // the next on-device sync writes it to Apple Reminders
        f["source_modified_at"] = .of(now)
        do { try await repo.patch("reminders", id: r.id, f) } catch { return false }
        // A moved reminder needs its new alert now; the full reschedule runs when the app next opens.
        if case .move(let at) = change, r.notifyMode == "app",
           let settings = try? await repo.settings(), settings.notificationsEnabled {
            r.remindAt = at
            let fire = QuietHours.adjust(ReminderDates.alertTime(at), start: settings.quietHoursStart, end: settings.quietHoursEnd)
            if fire > now { await add(r, at: fire) }
        }
        return true
    }
}
