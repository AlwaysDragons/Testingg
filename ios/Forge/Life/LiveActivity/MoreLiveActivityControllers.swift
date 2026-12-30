import ActivityKit
import CoreGraphics
import EventKit
import Foundation
import Observation
import UIKit

// The package, Lawn Bros route day and next event Live Activities. Started and updated by the app only
// (no push server): on each data reload, when Forge comes to the front, and in the briefing background
// refresh. In the phone-only build there is no widget extension to draw them, so nothing shows.
// Every request checks ActivityAuthorizationInfo and the Settings switch, and failures are ignored.

private func isLive<T: ActivityAttributes>(_ a: Activity<T>) -> Bool {
    a.activityState == .active || a.activityState == .stale
}

// MARK: - Hub

/// One place the rest of the app calls: refresh everything, end one kind, background tick.
@MainActor
enum LiveActivityHub {
    private static var observer: NSObjectProtocol?
    /// The dashboard store, remembered from the last reload so the foreground hook and the Lock Screen
    /// buttons can refresh without one being passed in.
    private static var store: LifeStore?

    /// Called on every widget snapshot write (WidgetBridge.phase3).
    static func refresh(store: LifeStore, shifts: [WidgetSnapshot.ShiftWindow], now: Date = Date()) {
        self.store = store
        installObserver()
        let orders = OrdersStore.shared
        let ordersLocked = orders.area(store).map(AreaLock.isLocked) ?? false
        PackageActivityController.shared.refresh(orders: orders.orders(store), locked: ordersLocked, now: now)
        RouteDayActivityController.shared.refresh(now: now)
        EventActivityController.shared.refresh(shiftStarts: shifts.map(\.start), reminders: reminderInputs(store), now: now)
    }

    /// Forge's reminders as Next up candidates (area name and color; locked areas marked so they're skipped).
    static func reminderInputs(_ store: LifeStore?) -> [NextUpLogic.ReminderInput] {
        guard let store else { return [] }
        let areas = Dictionary(store.areas.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return store.reminders.map { r in
            let area = r.areaId.flatMap { areas[$0] }
            return NextUpLogic.ReminderInput(id: r.id.uuidString, title: r.title, remindAt: r.remindAt, isDone: r.isDone,
                                             areaName: area?.name ?? "", colorHex: area?.accentHex,
                                             isLocked: area.map(AreaLock.isLocked) ?? false)
        }
    }

    /// Lawn Bros area is Face ID-locked: no customers on the Lock Screen.
    static var lawnBrosLocked: Bool {
        guard let store, let a = store.areas.first(where: LawnBrosView.handles) else { return false }
        return AreaLock.isLocked(a)
    }

    private static func installObserver() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                guard let s = LiveActivityHub.store else { return }
                LiveActivityHub.refresh(store: s, shifts: WidgetSnapshot.load()?.shifts ?? [])
            }
        }
    }

    /// Background app refresh (briefing task): move the shift's pay on and end anything that's over.
    static func backgroundTick(now: Date = Date()) {
        let shifts = WidgetBridge.shifts(now: now) ?? []
        ShiftActivityController.shared.refresh(shifts, now: now)
        RouteDayActivityController.shared.refresh(now: now)
        EventActivityController.shared.refresh(shiftStarts: shifts.map(\.start), reminders: reminderInputs(store), now: now)
    }

    /// A switch in Settings turned off: end that kind now. Turned on: show it if it applies.
    static func setEnabled(_ kind: LiveActivityKind, _ on: Bool) {
        LiveActivityPrefs.set(kind, on)
        if on {
            if let s = store { refresh(store: s, shifts: WidgetSnapshot.load()?.shifts ?? []) }
            if kind == .shift { ShiftActivityController.shared.refresh(WidgetSnapshot.load()?.shifts ?? []) }
            if kind == .lawnJob { Task { await LawnJobTimer.shared.showActivityIfRunning() } }
            return
        }
        Task { @MainActor in
            switch kind {
            case .shift: for a in Activity<ShiftActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            case .packages: for a in Activity<PackageActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            case .routeDay: for a in Activity<RouteDayActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            // The timer itself keeps running (it still times the job in the app); only the card goes.
            case .lawnJob: for a in Activity<LawnJobActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            case .nextEvent: for a in Activity<EventActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            case .focus: for a in Activity<FocusActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            case .workout: for a in Activity<WorkoutActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            }
        }
    }

    /// iOS lets Forge show Live Activities (Settings → Forge → Live Activities).
    static var systemEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
}

// MARK: - Packages

@MainActor
final class PackageActivityController {
    static let shared = PackageActivityController()

    func refresh(orders: [TrackedOrder], locked: Bool, now: Date = Date()) {
        let running = Activity<PackageActivityAttributes>.activities.filter { isLive($0) }
        guard LiveActivityPrefs.isOn(.packages), !locked else {
            Task { for a in running { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        let shownId = running.first.flatMap { UUID(uuidString: $0.attributes.orderId) }
        let byId = Dictionary(orders.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { a, _ in a })

        // Ends one activity: a delivered package says "Delivered" for a while, anything else goes now.
        func finish(_ a: Activity<PackageActivityAttributes>) async {
            if let o = byId[a.attributes.orderId], o.status == .delivered {
                var s = a.content.state
                s.headline = "Delivered"
                s.etaText = o.deliveredAt.map { "Delivered at " + LiveActivityText.time($0) }
                s.step = 3
                s.moreCount = 0
                s.updatedAt = now
                await a.end(ActivityContent(state: s, staleDate: nil),
                            dismissalPolicy: .after(now.addingTimeInterval(PackageActivityLogic.deliveredLinger)))
            } else {
                await a.end(nil, dismissalPolicy: .immediate)
            }
        }

        switch PackageActivityLogic.decide(shownId: shownId, orders: orders, now: now) {
        case .endAll:
            Task { for a in running { await finish(a) } }
        case .delivered:
            Task { for a in running { await finish(a) } }
        case .show(let id):
            guard let o = byId[id.uuidString] else { return }
            let more = PackageActivityLogic.mostUrgent(orders, now: now)?.more ?? 0
            guard let c = PackageActivityLogic.content(o, more: more, now: now) else { return }
            let state = PackageActivityAttributes.ContentState(headline: c.headline, etaText: c.etaText, detail: c.detail,
                                                               step: c.step, moreCount: c.moreCount, updatedAt: now)
            let keep = running.first { $0.attributes.orderId == id.uuidString }
            Task {
                for a in running where a.id != keep?.id { await finish(a) }
                if let keep {
                    var old = keep.content.state
                    old.updatedAt = now
                    if old != state { await keep.update(ActivityContent(state: state, staleDate: nil)) }
                } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                    let attrs = PackageActivityAttributes(orderId: id.uuidString, title: c.title, items: c.items, carrier: c.carrier)
                    _ = try? Activity.request(attributes: attrs, content: ActivityContent(state: state, staleDate: nil))
                }
            }
        }
    }
}

// MARK: - Lawn Bros route day

/// The route you started from Route day: which jobs, in which order. Saved on this phone so the
/// Lock Screen keeps up as jobs are marked done anywhere in the app (or with its Done button).
@Observable
@MainActor
final class RouteDayActivityController {
    static let shared = RouteDayActivityController()
    private static let key = "lawnbros.routeDay.plan"

    private(set) var plan: RouteDayPlan?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key) {
            plan = try? JSONDecoder().decode(RouteDayPlan.self, from: data)
        }
    }

    /// A route is running for `day`.
    func isRunning(day: String) -> Bool { plan?.day == day }

    private func save() {
        if let plan, let data = try? JSONEncoder().encode(plan) {
            UserDefaults.standard.set(data, forKey: Self.key)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.key)
        }
    }

    static func jobs() -> [RouteDayLogic.Job] {
        LawnBrosStore.shared.jobs.map {
            RouteDayLogic.Job(id: $0.id, customer: $0.customer, address: $0.address, service: $0.service, price: $0.price, status: $0.status)
        }
    }

    /// Starts the route (jobs in driving order). Returns false when iOS or Settings has Live Activities off.
    @discardableResult
    func start(day: String, jobIds: [String], now: Date = Date()) -> Bool {
        let ids = jobIds.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard !ids.isEmpty else { return false }
        plan = RouteDayPlan(day: day, jobIds: ids, startedAt: now)
        save()
        let old = Activity<RouteDayActivityAttributes>.activities
        Task { for a in old { await a.end(nil, dismissalPolicy: .immediate) } }
        guard LiveActivityPrefs.isOn(.routeDay), ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        refresh(now: now, requestIfMissing: true)
        return true
    }

    /// The route was re-planned (new order, stops added): follow the new order, keeping the start time.
    func update(day: String, jobIds: [String]) {
        let ids = jobIds.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard var p = plan, p.day == day, p.jobIds != ids, !ids.isEmpty else { return }
        p.jobIds = ids
        plan = p
        save()
        refresh()
    }

    /// "End route": stops following the route and removes the Lock Screen card.
    func stop() {
        plan = nil
        save()
        let all = Activity<RouteDayActivityAttributes>.activities
        Task { for a in all { await a.end(nil, dismissalPolicy: .immediate) } }
    }

    func refresh(now: Date = Date(), requestIfMissing: Bool = true) {
        let running = Activity<RouteDayActivityAttributes>.activities.filter { isLive($0) }
        guard let plan, RouteDayLogic.isCurrent(plan, today: LawnBrosLogic.day(now)) else {
            if self.plan != nil { self.plan = nil; save() }   // yesterday's route: over
            Task { for a in running { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        guard LiveActivityPrefs.isOn(.routeDay), !LiveActivityHub.lawnBrosLocked else {
            Task { for a in running { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        let s = RouteDayLogic.state(plan: plan, jobs: Self.jobs())
        let state = RouteDayActivityAttributes.ContentState(
            stopName: s.stopName, stopAddress: s.stopAddress, service: s.service, currentJobId: s.currentJobId,
            position: s.position, total: s.total, done: s.done, earned: s.earned, expected: s.expected, finished: s.finished)
        let keep = running.first { $0.attributes.day == plan.day && $0.attributes.startedAt == plan.startedAt }
        if s.finished || s.total == 0 {
            // Last job done: "Route done · $X" for a few minutes, then gone. The plan is finished too.
            self.plan = nil
            save()
            let linger = now.addingTimeInterval(RouteDayLogic.finishedLinger)
            Task { for a in running { await a.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(linger)) } }
            return
        }
        Task {
            for a in running where a.id != keep?.id { await a.end(nil, dismissalPolicy: .immediate) }
            if let keep {
                if keep.content.state != state { await keep.update(ActivityContent(state: state, staleDate: nil)) }
            } else if requestIfMissing, ActivityAuthorizationInfo().areActivitiesEnabled {
                let attrs = RouteDayActivityAttributes(day: plan.day, startedAt: plan.startedAt)
                _ = try? Activity.request(attributes: attrs, content: ActivityContent(state: state, staleDate: nil))
            }
        }
    }

    /// The Lock Screen "Done": completes exactly that job if it's on the route and still open
    /// (a double tap or an old banner does nothing), then moves the card to the next stop.
    func complete(jobId: String) async {
        guard RouteDayLogic.canComplete(jobId, plan: plan, jobs: Self.jobs()),
              let job = LawnBrosStore.shared.job(jobId) else { refresh(); return }
        await LawnBrosStore.shared.setStatus(job, "completed", askPaid: false)
        refresh()
    }
}

// MARK: - Next up

/// "Next up": counts down to the next calendar event (shown calendars only) or timed Forge reminder,
/// from up to an hour before until it starts, then ends. Opt-in (Settings → Live Activities → Next up).
/// Started when Forge is opened or refreshed (no push); reads EventKit and the reminders; writes nothing.
@MainActor
final class EventActivityController {
    static let shared = EventActivityController()
    private var eventStore: EKEventStore?
    /// CalendarService's list of calendars hidden from Today (same key; those stay off the Lock Screen too).
    private static let hiddenKey = "calendar.hidden"

    func refresh(shiftStarts: [Date], reminders: [NextUpLogic.ReminderInput] = [], now: Date = Date()) {
        let running = Activity<EventActivityAttributes>.activities.filter { isLive($0) }
        let enabled = LiveActivityPrefs.isOn(.nextEvent)
        var items: [NextUpLogic.Item] = []
        if enabled {
            if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
                items += NextUpLogic.items(events: candidates(now: now), shiftStarts: shiftStarts)
            }
            items += NextUpLogic.items(reminders: reminders)
        }
        guard case .show(let pick) = NextUpLogic.decide(items, enabled: enabled, now: now) else {
            // Nothing within the hour (or it started): the card goes now.
            Task { for a in running { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        let state = EventActivityAttributes.ContentState(start: pick.start, end: pick.end ?? pick.start, location: pick.location)
        // Stale at the start: the card redraws as "Now" until Forge next runs and ends it.
        let keep = running.first { $0.attributes.eventId == pick.id }
        Task {
            for a in running where a.id != keep?.id { await a.end(nil, dismissalPolicy: .immediate) }
            if let keep {
                if keep.content.state != state { await keep.update(ActivityContent(state: state, staleDate: pick.start)) }
            } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                let attrs = EventActivityAttributes(eventId: pick.id, title: pick.title, calendarTitle: pick.sourceTitle,
                                                    colorHex: pick.colorHex, isReminder: pick.source == .reminder)
                _ = try? Activity.request(attributes: attrs, content: ActivityContent(state: state, staleDate: pick.start))
            }
        }
    }

    private func candidates(now: Date) -> [EventActivityLogic.Candidate] {
        let store = eventStore ?? EKEventStore()
        eventStore = store
        let hidden = Set(UserDefaults.standard.stringArray(forKey: Self.hiddenKey) ?? [])
        let shown = store.calendars(for: .event).filter { !hidden.contains($0.calendarIdentifier) }
        guard !shown.isEmpty else { return [] }
        let from = now
        let to = now.addingTimeInterval(NextUpLogic.lead + 60)
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: shown)
        return store.events(matching: predicate).map { e in
            let loc = e.location?.trimmingCharacters(in: .whitespacesAndNewlines)
            return EventActivityLogic.Candidate(
                id: (e.eventIdentifier ?? "") + "@\(Int(e.startDate.timeIntervalSince1970))",
                title: e.title?.isEmpty == false ? e.title! : "Event", start: e.startDate, end: e.endDate,
                isAllDay: e.isAllDay, location: (loc?.isEmpty ?? true) ? nil : loc?.components(separatedBy: "\n").first,
                calendarTitle: e.calendar?.title ?? "", colorHex: Self.hex(e.calendar?.cgColor))
        }
    }

    private static func hex(_ c: CGColor?) -> String? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let comps = c?.converted(to: space, intent: .defaultIntent, options: nil)?.components, comps.count >= 3 else { return nil }
        let v = comps.prefix(3).map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", v[0], v[1], v[2])
    }
}
