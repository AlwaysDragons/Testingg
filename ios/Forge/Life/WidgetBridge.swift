import EventKit
import Foundation
import WidgetKit

/// Writes the widget snapshot after each reload and asks WidgetKit to refresh.
@MainActor
enum WidgetBridge {
    /// The coalesced update waiting to run (see `scheduleUpdate`).
    private static var pendingUpdate: Task<Void, Never>?
    private static var pendingAfter: [@MainActor () -> Void] = []

    /// Coalesces bursts (a full reload, then realtime table reloads, then a chat reply's reload) into one
    /// snapshot write. Each write reads Calendar, the YMCA shifts and the Live Activities on the main thread,
    /// so doing it once per burst keeps scrolling smooth. `briefing` is read when the write runs; `after`
    /// runs right after it (e.g. send the fresh snapshot to the Watch).
    static func scheduleUpdate(store: LifeStore, model: AppModel, briefing: @escaping @MainActor () -> String?,
                               after: (@MainActor () -> Void)? = nil, delay: UInt64 = 250_000_000) {
        if let after { pendingAfter.append(after) }
        pendingUpdate?.cancel()
        let task: Task<Void, Never> = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            WidgetBridge.pendingUpdate = nil
            let afters = WidgetBridge.pendingAfter
            WidgetBridge.pendingAfter = []
            // Signed out while waiting: `clear()` already blanked the widgets; don't write an empty day over it.
            guard store.isConnected else { return }
            WidgetBridge.update(store: store, model: model, briefing: briefing())
            afters.forEach { $0() }
        }
        pendingUpdate = task
    }

    static func update(store: LifeStore, model: AppModel, briefing: String?) {
        let today = store.today
        let tiles = store.homeAreas.prefix(4).map { area -> WidgetSnapshot.AreaTile in
            // Face ID-locked areas show no numbers on the Lock Screen, widgets or Watch.
            if AreaLock.isLocked(area) {
                return .init(id: area.id.uuidString, name: area.name, symbol: area.symbol, accentHex: area.accentHex, value: "–", label: "locked", progress: nil)
            }
            let gym = area.kind == "gym" ? (model.analysis.workoutsThisWeek, GymTarget.effective(config: area.config, trainingDays: model.trainingDays).value) : nil
            let h = Summaries.hero(store.data(for: area, gym: gym, readiness: area.kind == "gym" ? model.trustedReadiness?.score : nil))
            return .init(id: area.id.uuidString, name: area.name, symbol: area.symbol, accentHex: area.accentHex,
                         value: h.value, label: h.secondary ?? h.label, progress: h.progress)
        }
        let locked = Set(store.areas.filter(AreaLock.isLocked).map(\.id))
        let habits = store.items.filter { $0.isHabit && !$0.isDone && !locked.contains($0.areaId) }.prefix(6).map { item in
            WidgetSnapshot.Habit(id: item.id.uuidString, title: item.title,
                                 doneToday: Summaries.isLoggedToday(item, store.logs, now: Date(), calendar: .current),
                                 period: item.recurrence?.uppercased().contains("FREQ=MONTHLY") == true ? "month"
                                     : item.recurrence?.uppercased().contains("FREQ=WEEKLY") == true ? "week" : nil)
        }
        var snapshot = WidgetSnapshot(updated: Date(), line: briefing ?? Summaries.line(today), dueToday: today.dueToday,
                                      overdue: today.allOverdue, remindersDue: today.remindersAhead, habitsLeft: today.habitsLeft,
                                      areas: Array(tiles), habits: Array(habits), readiness: model.trustedReadiness?.score,
                                      events: upcomingEvents(), gym: gymToday(model: model, gymArea: store.areas.first { $0.kind == "gym" }),
                                      paycheck: nil)
        // One Calendar read for both the paycheck and the shift widgets (it used to run twice per write).
        let paySettings = PaySettings.decode(UserDefaults.standard.string(forKey: PaySettings.storageKey) ?? "")
        let payNow = Date()
        let pay = PayCalendar.estimates(settings: paySettings, now: payNow)
        snapshot.paycheck = paycheck(pay?.next, weekendEarly: paySettings.weekendEarly)
        snapshot.remindersOverdue = today.remindersOverdue
        // This month's spending (Budget widget, Siri). A Face ID-locked Money area shows nothing.
        financeLocked = store.areas.first { $0.kind == "finance" }.map(AreaLock.isLocked) ?? false
        snapshot.money = financeLocked ? nil : (money ?? WidgetSnapshot.load()?.money)
        // Phase 3: tasks, nutrition, Lawn Bros, shifts; queued widget taps stay applied until Supabase has them.
        snapshot = phase3(snapshot, store: store, model: model, now: payNow, pay: (settings: paySettings, result: pay))
        // Unchanged data is still re-saved hourly so `updated` stays honest (widgets mark day-old data as stale).
        // A new day always re-saves, so task widgets (which treat yesterday's snapshot as stale) don't ask for a refresh.
        if var old = WidgetSnapshot.load(), Date().timeIntervalSince(old.updated) < 60 * 60,
           Calendar.current.isDate(old.updated, inSameDayAs: Date()) {
            old.updated = snapshot.updated
            if old == snapshot { return }
        }
        if snapshot.save() { WidgetCenter.shared.reloadAllTimelines() }
    }

    // MARK: Next event and today's workout

    private static let eventStore = EKEventStore()

    /// The next few events from now through tomorrow, from the calendars shown in Today (same
    /// "calendar.hidden" setting as CalendarService). Nil without Calendar access.
    private static func upcomingEvents(now: Date = Date(), calendar: Calendar = .current) -> [WidgetSnapshot.Event]? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let hidden = Set(UserDefaults.standard.stringArray(forKey: "calendar.hidden") ?? [])
        let shown = eventStore.calendars(for: .event).filter { !hidden.contains($0.calendarIdentifier) }
        guard !shown.isEmpty,
              let end = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)) else { return [] }
        let predicate = eventStore.predicateForEvents(withStart: now, end: end, calendars: shown)
        let events = eventStore.events(matching: predicate)
            .filter { $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .map { WidgetSnapshot.Event(title: $0.title ?? "Event", start: $0.startDate, end: $0.endDate, isAllDay: $0.isAllDay) }
        // All-day events first would crowd out timed ones; keep up to 2 all-day and 4 timed.
        return Array(events.filter(\.isAllDay).prefix(2)) + Array(events.filter { !$0.isAllDay }.prefix(4))
    }

    /// Today's gym plan from the same sources as Gym and Home (model.plan, model.workouts).
    /// Nil without Hevy data, or when the gym area is Face ID-locked.
    private static func gymToday(model: AppModel, gymArea: Area?) -> WidgetSnapshot.Gym? {
        if let gymArea, AreaLock.isLocked(gymArea) { return nil }
        guard let g = model.overviewGym(area: gymArea) else { return nil }
        let cal = Calendar.current
        let today = model.plan.first { cal.isDateInToday($0.date) }
        let last = model.countedWorkouts.max { $0.startTime < $1.startTime }
        let done = model.countedWorkouts.filter { cal.isDateInToday($0.startTime) }.max { $0.startTime < $1.startTime }
        let isTraining = today?.isTraining ?? g.trainingDays.contains(cal.component(.weekday, from: Date()))
        // Not trained yet: the split from the Hevy history (NextWorkout via overviewGym); done: what the plan logged.
        let focus = g.trainedToday ? (today?.focus?.display ?? g.todayFocus) : (g.todayFocus ?? today?.focus?.display)
        return WidgetSnapshot.Gym(focus: isTraining ? focus : nil,
                                  isTrainingDay: isTraining, trainedToday: g.trainedToday, doneTitle: done?.title,
                                  lastWorkout: last?.startTime, lastTitle: last?.title, thisWeek: g.thisWeek, target: g.target)
    }

    // MARK: Next YMCA paycheck

    private static func paycheck(_ e: PaycheckEstimate?, weekendEarly: Bool) -> WidgetSnapshot.Paycheck? {
        guard let e else { return nil }
        return WidgetSnapshot.Paycheck(date: e.payday, gross: e.gross, hours: e.hours, shifts: e.shifts.count, takeHome: e.takeHome,
                                       earlyDate: weekendEarly ? PaycheckLogic.earlyFriday(for: e.payday) : nil,
                                       shiftList: e.shifts.map { WidgetSnapshot.Paycheck.ShiftPay(start: $0.start, end: $0.end, pay: $0.pay) })
    }

    /// Patches only the paycheck into the saved snapshot (after the YMCA pay settings or shifts change).
    static func updatePaycheck(_ e: PaycheckEstimate?, weekendEarly: Bool) {
        // Signed out (blank snapshot): leave it blank.
        guard var snap = WidgetSnapshot.load(), snap.line != WidgetSnapshot.empty.line else { return }
        let p = paycheck(e, weekendEarly: weekendEarly)
        guard snap.paycheck != p else { return }
        snap.paycheck = p
        if snap.save() {
            WidgetCenter.shared.reloadTimelines(ofKind: "ForgeNextPaycheck")
            WidgetCenter.shared.reloadTimelines(ofKind: "ForgeYMCAPay")   // its medium size shows the paycheck too
        }
    }

    // MARK: Money

    /// The latest month's spending from MoneyStore (nil until it loads this launch).
    private static var money: WidgetSnapshot.Money?
    /// Set on each full write: whether the Money area is Face ID-locked.
    private static var financeLocked = false

    /// Patches only this month's spending into the saved snapshot (after MoneyStore reloads).
    static func updateMoney(_ m: WidgetSnapshot.Money?) {
        money = m
        guard var snap = WidgetSnapshot.load(), snap.line != WidgetSnapshot.empty.line else { return }
        // Expenses still waiting to be sent (offline Siri) stay counted until the server has them.
        let shown = financeLocked ? nil : PendingActions.load().withQueuedExpenses(m)
        guard snap.money != shown else { return }
        snap.money = shown
        if snap.save() { WidgetCenter.shared.reloadTimelines(ofKind: "ForgeBudget") }
    }

    /// Signed out: widgets stop showing the previous account's habits and numbers.
    static func clear() {
        money = nil
        pendingUpdate?.cancel()
        pendingUpdate = nil
        pendingAfter = []
        // Queued widget taps belong to the signed-out account; drop them so they never write into the next one.
        PendingActions.mutate { $0.pending.removeAll() }
        if let current = WidgetSnapshot.load(), current.line != WidgetSnapshot.empty.line, WidgetSnapshot.empty.save() { WidgetCenter.shared.reloadAllTimelines() }
    }
}
