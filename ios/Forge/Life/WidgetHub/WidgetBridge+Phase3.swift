import Foundation
import WidgetKit

// Phase 3 fields of the widget snapshot, filled from the same stores the app screens use.
// Face ID-locked areas are left out (no titles, numbers or customers on widgets or the Lock Screen).

extension WidgetBridge {
    /// `snapshot` plus tasks, nutrition, Lawn Bros and shifts, with queued widget taps applied on top.
    /// Also keeps the shift Live Activity in step and sends any queued taps.
    /// `pay`: the YMCA settings and estimates already read for this write (nil reads them here).
    static func phase3(_ base: WidgetSnapshot, store: LifeStore, model: AppModel, now: Date = Date(),
                       pay: (settings: PaySettings, result: PayCalendar.Result?)? = nil) -> WidgetSnapshot {
        var s = base
        let locked = Set(store.areas.filter(AreaLock.isLocked).map(\.id))
        s.tasks = tasks(store: store, locked: locked, now: now)
        s.nutrition = nutrition(store: store, imperial: model.useLbs, now: now)
        s.lawnBros = lawnBros(areas: store.areas)
        s.shifts = pay.map { shifts(from: $0.result, settings: $0.settings, now: now) } ?? shifts(now: now)
        WidgetActionSync.shared.start()
        ShiftActivityController.shared.refresh(s.shifts ?? [], now: now)
        Task { await LawnJobTimer.shared.endOrphanedActivities() }
        ForgeLiveActivity.endOrphan(workoutActive: WorkoutSession.shared.isActive)   // workout banner with no workout
        LiveActivityHub.refresh(store: store, shifts: s.shifts ?? [], now: now)   // packages, route day, next event
        return PendingActions.load().overlay(s, now: now)
    }

    // MARK: Tasks

    static func tasks(store: LifeStore, locked: Set<UUID>, now: Date, calendar: Calendar = .current, limit: Int = 8) -> [WidgetSnapshot.TodoItem] {
        let todos = store.items.compactMap { item -> WidgetSnapshot.TodoItem? in
            guard !item.isDone, !item.isHabit, !locked.contains(item.areaId), let due = item.dueDate else { return nil }
            let overdue = Summaries.isOverdue(item, now: now, calendar: calendar)
            guard overdue || calendar.isDate(due, inSameDayAs: now) else { return nil }
            let area = store.area(item.areaId)
            return .init(id: item.id.uuidString.lowercased(), kind: .item, title: item.title, due: due, isOverdue: overdue,
                         areaName: area?.name, accentHex: area?.accentHex)
        }
        let reminders = store.reminders.compactMap { r -> WidgetSnapshot.TodoItem? in
            if let a = r.areaId, locked.contains(a) { return nil }
            guard ReminderDates.isDueByEndOfToday(r, now: now, calendar: calendar) else { return nil }
            let area = store.area(r.areaId)
            return .init(id: r.id.uuidString.lowercased(), kind: .reminder, title: r.title, due: r.remindAt,
                         isOverdue: ReminderDates.isOverdue(r, now: now, calendar: calendar),
                         areaName: area?.name, accentHex: area?.accentHex, repeats: SimpleRRule(r.repeatRule) != nil)
        }
        return Array((todos + reminders).sorted { a, b in
            if a.isOverdue != b.isOverdue { return a.isOverdue }
            return (a.due ?? .distantFuture) < (b.due ?? .distantFuture)
        }.prefix(limit))
    }

    // MARK: Nutrition

    /// Logged totals for today and the goals saved in the Nutrition area's config (nil goal = none saved).
    static func nutrition(store: LifeStore, imperial: Bool, now: Date, calendar: Calendar = .current) -> WidgetSnapshot.NutritionToday? {
        guard let area = store.areas.first(where: { $0.config["targets"] != nil }) ?? store.area(named: "Nutrition"),
              !AreaLock.isLocked(area) else { return nil }
        let todays = store.metrics(in: area).filter { calendar.isDate($0.recordedAt, inSameDayAs: now) }
        func total(_ name: String) -> Double? {
            let v = todays.filter { $0.name == name }.map(\.value)
            return v.isEmpty ? nil : v.reduce(0, +)
        }
        func goal(_ name: String) -> Double? { area.config["targets"]?[name]?.double.flatMap { $0 > 0 ? $0 : nil } }
        return .init(day: calendar.startOfDay(for: now), waterMl: total("water_ml") ?? 0, waterGoalMl: goal("water_ml"),
                     proteinG: total("protein_g"), proteinGoalG: goal("protein_g"),
                     calories: total("calories"), caloriesGoal: goal("calories"), imperial: imperial)
    }

    // MARK: Lawn Bros

    static func lawnBros(areas: [Area]) -> WidgetSnapshot.LawnBrosGlance? {
        let lb = LawnBrosStore.shared
        guard lb.isSignedIn else { return nil }
        if let a = areas.first(where: LawnBrosView.handles), AreaLock.isLocked(a) { return nil }
        let leads = lb.prioritizedOpenLeads.prefix(3).map {
            WidgetSnapshot.LawnBrosGlance.Lead(id: $0.key, isQuote: false, name: LawnBrosLogic.firstName($0.author),
                                               detail: ($0.services.isEmpty ? $0.intent : $0.services))
        }
        let quotes = lb.prioritizedNewQuotes.prefix(max(0, 3 - leads.count)).map {
            WidgetSnapshot.LawnBrosGlance.Lead(id: $0.id, isQuote: true, name: LawnBrosLogic.firstName($0.name), detail: $0.services)
        }
        let jobs = LawnBrosLogic.jobs(on: lb.today, lb.jobs).prefix(6).map { j in
            WidgetSnapshot.LawnBrosGlance.Job(id: j.id, time: j.time.isEmpty ? nil : LawnBrosLogic.timeLabel(j.time),
                                              customer: LawnBrosLogic.firstName(j.customer), service: j.service, done: j.status == "completed")
        }
        return .init(openLeads: lb.openLeads.count, newQuotes: lb.newQuotes.count, leads: Array(leads) + Array(quotes), jobsToday: Array(jobs))
    }

    // MARK: YMCA shifts

    /// Shifts running now or starting within a day, from the YMCA pay settings and Calendar.
    static func shifts(now: Date) -> [WidgetSnapshot.ShiftWindow]? {
        let settings = PaySettings.decode(UserDefaults.standard.string(forKey: PaySettings.storageKey) ?? "")
        return shifts(from: PayCalendar.estimates(settings: settings, now: now), settings: settings, now: now)
    }

    /// Same, from estimates already read.
    static func shifts(from estimates: PayCalendar.Result?, settings: PaySettings, now: Date) -> [WidgetSnapshot.ShiftWindow]? {
        guard let r = estimates else { return nil }
        let horizon = now.addingTimeInterval(24 * 60 * 60)
        var seen = Set<String>()
        return (r.recent.flatMap(\.shifts) + r.next.shifts + r.following.shifts)
            .filter { $0.end > now && $0.start < horizon && seen.insert($0.id).inserted }
            .sorted { $0.start < $1.start }
            .prefix(4)
            .map { WidgetSnapshot.ShiftWindow(id: $0.id, jobName: settings.job(id: $0.jobId)?.name ?? "Shift",
                                              start: $0.start, end: $0.end, pay: $0.pay, paidHours: $0.hours) }
    }
}
