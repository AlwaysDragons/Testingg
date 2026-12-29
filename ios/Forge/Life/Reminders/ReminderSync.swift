import EventKit
import Foundation
import Observation

/// Two-way sync between the `reminders` table and Apple Reminders (EventKit, on-device only).
/// You choose which Reminders lists sync and which area each maps to (stored on this device:
/// list ids are device-specific). Plans come from `ReminderMerge`; this type only executes them.
@Observable
@MainActor
final class ReminderSync {
    private let eventStore = EKEventStore()
    private(set) var authorized = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    private(set) var lists: [EKCalendar] = []
    private(set) var isSyncing = false
    private(set) var lastSynced: Date?
    var lastError: String?

    /// calendarIdentifier → area id ("" = no area). Only lists in here sync.
    private(set) var mapping: [String: String] = UserDefaults.standard.dictionary(forKey: Keys.mapping) as? [String: String] ?? [:]
    /// The list new app/AI reminders go into (default: the system default list).
    var defaultListId: String? = UserDefaults.standard.string(forKey: Keys.defaultList) {
        didSet { UserDefaults.standard.set(defaultListId, forKey: Keys.defaultList) }
    }

    private enum Keys {
        static let mapping = "reminders.listMapping"
        static let defaultList = "reminders.defaultList"
    }

    @ObservationIgnored private var changeObserver: NSObjectProtocol?
    @ObservationIgnored private var pendingSync: Task<Void, Never>?
    @ObservationIgnored private var rerun = false
    @ObservationIgnored weak var store: LifeStore?

    init() {
        refreshLists()
        changeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: eventStore, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleSync() }
        }
    }

    // MARK: Access + lists

    /// Asks for Reminders access (in context, from Settings or the first reminder).
    func requestAccess() async -> Bool {
        do {
            authorized = try await eventStore.requestFullAccessToReminders()
        } catch {
            authorized = false
            lastError = PlainError.message(error)
        }
        refreshLists()
        return authorized
    }

    func refreshLists() {
        authorized = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        lists = authorized ? eventStore.calendars(for: .reminder).sorted { $0.title < $1.title } : []
    }

    func isSynced(_ list: EKCalendar) -> Bool { mapping[list.calendarIdentifier] != nil }

    func setList(_ list: EKCalendar, synced: Bool, area: UUID? = nil) {
        if synced { mapping[list.calendarIdentifier] = area?.uuidString.lowercased() ?? "" } else { mapping.removeValue(forKey: list.calendarIdentifier) }
        UserDefaults.standard.set(mapping, forKey: Keys.mapping)
        scheduleSync()
    }

    func area(for list: EKCalendar) -> UUID? { mapping[list.calendarIdentifier].flatMap { UUID(uuidString: $0) } }

    // MARK: Sync

    func scheduleSync() {
        pendingSync?.cancel()
        pendingSync = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    func sync() async {
        // Re-read access first: if it was revoked in Settings, fetches come back empty and every
        // linked row would look deleted in Apple Reminders.
        refreshLists()
        // Until the rows have loaded, every Apple reminder would look new and be re-imported over its row.
        guard authorized, let store, store.hasLoaded, let repo = store.repo else { return }
        // A change that arrives mid-sync runs once more afterwards instead of being dropped.
        guard !isSyncing else { rerun = true; return }
        isSyncing = true
        defer {
            isSyncing = false
            if rerun { rerun = false; scheduleSync() }
        }
        let synced = lists.filter(isSynced)
        var apple = await fetch(in: synced)
        // Also look up reminders linked to rows that live in lists you don't sync (or were moved).
        let known = Set(apple.map(\.id))
        for id in store.reminders.compactMap(\.appleReminderId) where !known.contains(id) {
            if let r = eventStore.calendarItem(withIdentifier: id) as? EKReminder { apple.append(Self.snapshot(r)) }
        }
        let plan = ReminderMerge.plan(rows: store.reminders, apple: apple)
        guard !plan.isEmpty else { lastSynced = Date(); return }
        for action in plan {
            do { try await execute(action, repo: repo) } catch { lastError = PlainError.message(error) }
        }
        lastSynced = Date()
        await store.reload(["reminders"])
    }

    private func execute(_ action: ReminderMerge.Action, repo: LifeRepository) async throws {
        switch action {
        case .createApple(let row):
            let r = EKReminder(eventStore: eventStore)
            r.calendar = targetList(for: row)
            apply(row, to: r)
            try eventStore.save(r, commit: true)
            do {
                try await repo.patch("reminders", id: row.id, ["apple_reminder_id": .string(r.calendarItemIdentifier), "sync_status": .string("synced"),
                                                               "source_modified_at": .of(r.lastModifiedDate ?? Date())])
            } catch {
                // The row didn't get the link: undo, or the next sync would create (and import) a duplicate.
                try? eventStore.remove(r, commit: true)
                throw error
            }
        case .updateApple(let row, let appleId):
            guard let r = eventStore.calendarItem(withIdentifier: appleId) as? EKReminder else { return }
            apply(row, to: r)
            try eventStore.save(r, commit: true)
            try await repo.patch("reminders", id: row.id, ["sync_status": .string("synced"), "source_modified_at": .of(r.lastModifiedDate ?? Date())])
        case .deleteApple(let appleId, let rowId):
            if let r = eventStore.calendarItem(withIdentifier: appleId) as? EKReminder { try eventStore.remove(r, commit: true) }
            try await repo.delete("reminders", id: rowId)
        case .updateRow(let id, let ek):
            try await repo.patch("reminders", id: id, Self.fields(from: ek))
        case .importApple(let ek):
            var row = Self.fields(from: ek)
            row["apple_reminder_id"] = .string(ek.id)
            row["notify_mode"] = .string(ek.hasAlarm ? "reminders_app" : (store?.settings?.defaultNotifyMode ?? "app"))
            if let area = mapping[ek.listId], !area.isEmpty { row["area_id"] = .string(area) }
            try await repo.client.rest("POST", "reminders", query: [.init(name: "on_conflict", value: "user_id,apple_reminder_id")],
                                       body: try JSONEncoder().encode([row]), prefer: "resolution=merge-duplicates,return=minimal")
        case .deleteRow(let id):
            try await repo.delete("reminders", id: id)
        case .markSynced(let id, let modified):
            try await repo.patch("reminders", id: id, ["sync_status": .string("synced"), "source_modified_at": .of(modified ?? Date())])
        }
    }

    static func fields(from ek: AppleReminder) -> Row {
        var row: Row = ["title": .string(ek.title), "notes": .of(ek.notes), "remind_at": .of(ek.due), "completed_at": .of(ek.isCompleted ? (ek.completedAt ?? Date()) : nil),
                        "sync_status": .string("synced"), "source_modified_at": .of(ek.lastModified ?? Date())]
        // Carry the repeat over, unless Apple's repeat is one the app can't express (then the row keeps its own).
        if !(ek.hasRecurrence && ek.repeatRule == nil) { row["repeat_rule"] = .of(ek.repeatRule) }
        return row
    }

    /// An Apple repeat as a `SimpleRRule`, or nil when the app can't express it (month days, "2nd Tuesday", …).
    nonisolated static func simpleRule(from rule: EKRecurrenceRule) -> SimpleRRule? {
        let freq: SimpleRRule.Freq
        switch rule.frequency {
        case .daily: freq = .daily
        case .weekly: freq = .weekly
        case .monthly: freq = .monthly
        case .yearly: freq = .yearly
        @unknown default: return nil
        }
        let extras: [[NSNumber]?] = [rule.daysOfTheMonth, rule.monthsOfTheYear, rule.weeksOfTheYear, rule.daysOfTheYear, rule.setPositions]
        guard extras.allSatisfy({ ($0 ?? []).isEmpty }) else { return nil }
        let days = rule.daysOfTheWeek ?? []
        if !days.isEmpty {
            guard freq == .weekly, days.allSatisfy({ $0.weekNumber == 0 }) else { return nil }
        }
        return SimpleRRule(freq: freq, interval: max(1, rule.interval), byDay: Set(days.map { $0.dayOfTheWeek.rawValue }).sorted())
    }

    // MARK: EventKit helpers

    private func targetList(for row: Reminder) -> EKCalendar? {
        if let area = row.areaId?.uuidString.lowercased(), let id = mapping.first(where: { $0.value == area })?.key,
           let list = eventStore.calendar(withIdentifier: id) { return list }
        if let id = defaultListId, let list = eventStore.calendar(withIdentifier: id) { return list }
        return eventStore.defaultCalendarForNewReminders()
    }

    private func apply(_ row: Reminder, to r: EKReminder) {
        r.title = row.title
        r.notes = row.notes
        if let at = row.remindAt {
            // A date-only reminder stays date-only in Apple Reminders (no hour), instead of becoming "12:00 AM".
            let parts: Set<Calendar.Component> = ReminderDates.isDateOnly(at) ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute]
            r.dueDateComponents = Calendar.current.dateComponents(parts, from: at)
        } else {
            r.dueDateComponents = nil
        }
        r.isCompleted = row.isDone
        if row.isDone { r.completionDate = row.completedAt }
        // notify_mode "reminders_app": the Reminders app alerts; otherwise the app (or nothing) does.
        r.alarms?.forEach { r.removeAlarm($0) }
        if row.notifyMode == "reminders_app", let at = row.remindAt { r.addAlarm(EKAlarm(absoluteDate: ReminderDates.alertTime(at))) }
        // Repeat: leave Apple's alone when it already matches (keeps its end date) or when the app can't
        // express it and the row has none; otherwise replace it with the row's.
        let existing = r.recurrenceRules ?? []
        let wanted = SimpleRRule(row.repeatRule)
        let existingSimple = existing.first.flatMap { Self.simpleRule(from: $0) }
        if existing.count == 1, let existingSimple, existingSimple.string == wanted?.string { return }
        if wanted == nil, !existing.isEmpty, existing.contains(where: { Self.simpleRule(from: $0) == nil }) { return }
        existing.forEach { r.removeRecurrenceRule($0) }
        if let rule = wanted {
            let freq: EKRecurrenceFrequency
            switch rule.freq { case .daily: freq = .daily; case .weekly: freq = .weekly; case .monthly: freq = .monthly; case .yearly: freq = .yearly }
            // Weekly on listed days → Apple Reminders gets the same days (EKWeekday raw values are 1 = Sunday).
            let days = rule.byDay.compactMap { EKWeekday(rawValue: $0).map { EKRecurrenceDayOfWeek($0) } }
            r.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: freq, interval: rule.interval, daysOfTheWeek: days.isEmpty ? nil : days,
                                                 daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil,
                                                 setPositions: nil, end: nil))
        }
    }

    nonisolated static func snapshot(_ r: EKReminder) -> AppleReminder {
        AppleReminder(id: r.calendarItemIdentifier, listId: r.calendar?.calendarIdentifier ?? "", title: r.title ?? "",
                      notes: r.notes, due: r.dueDateComponents.flatMap { Calendar.current.date(from: $0) },
                      isCompleted: r.isCompleted, completedAt: r.completionDate, lastModified: r.lastModifiedDate,
                      hasAlarm: !(r.alarms ?? []).isEmpty,
                      repeatRule: (r.recurrenceRules ?? []).count == 1 ? r.recurrenceRules?.first.flatMap { ReminderSync.simpleRule(from: $0) }?.string : nil,
                      hasRecurrence: !(r.recurrenceRules ?? []).isEmpty)
    }

    /// Open reminders plus those completed in the last 7 days, from the given lists.
    private func fetch(in lists: [EKCalendar]) async -> [AppleReminder] {
        guard !lists.isEmpty else { return [] }
        let open = eventStore.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: lists)
        let done = eventStore.predicateForCompletedReminders(withCompletionDateStarting: Date().addingTimeInterval(-7 * 86_400), ending: Date(), calendars: lists)
        return await fetch(open) + fetch(done)
    }

    private func fetch(_ predicate: NSPredicate) async -> [AppleReminder] {
        await withCheckedContinuation { cont in
            eventStore.fetchReminders(matching: predicate) { reminders in
                // Snapshot on the callback thread; EKReminder must not cross actors.
                let snaps = (reminders ?? []).map(ReminderSync.snapshot)
                cont.resume(returning: snaps)
            }
        }
    }
}
