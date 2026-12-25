import EventKit
import SwiftUI

// Data side of the gallery-only widgets (Calendar, Leads, Lift progress, Health, Custom): snapshots from
// the stores already loaded and the empty/setup decision, shared by WidgetHost and Home's grid.

/// Event counts for the next 6 days (Calendar widget, large). EventKit is read once per day and set of
/// shown calendars, again after any Calendar change, never on every redraw.
@MainActor
final class CalendarWeekCache {
    static let shared = CalendarWeekCache()
    private var key = ""
    private var counts: [Int] = []
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.key = "" }
        }
    }

    /// Counts for today + 6 days (index 0 is recomputed from today's list by the snapshot).
    func counts(_ service: CalendarService, now: Date, calendar: Calendar) -> [Int] {
        let shown = service.calendars.filter(service.isShown).map(\.calendarIdentifier).sorted()
        let k = LifeCoding.dayString(now) + "|" + shown.joined(separator: ",")
        if k == key { return counts }
        let start = calendar.startOfDay(for: now)
        counts = (0..<7).map { i in
            guard let d = calendar.date(byAdding: .day, value: i, to: start) else { return 0 }
            return service.events(on: d).count
        }
        key = k
        return counts
    }
}

extension WidgetSources {
    // MARK: Calendar

    /// Allowed and on, but every calendar is turned off in Calendar settings.
    var noCalendarsShown: Bool { calendar.authorized && !calendar.calendars.isEmpty && !calendar.calendars.contains(where: calendar.isShown) }

    func calendarDay(_ spec: ForgeWidgetSpec) -> CalendarDaySnapshot {
        guard calendarOn else { return CalendarDaySnapshot.build(today: [], now: now, calendar: cal) }
        let week = spec.size == .large ? CalendarWeekCache.shared.counts(calendar, now: now, calendar: cal) : nil
        return CalendarDaySnapshot.build(today: calendar.today, week: week, now: now, calendar: cal)
    }

    // MARK: Leads

    var lawnBrosLocked: Bool { lawnBrosArea.map { !areaLock.isOpen($0) } ?? false }

    func leads() -> LeadsSnapshot {
        let lb = LawnBrosStore.shared
        return LeadsSnapshot.build(openLeads: lb.openLeads, newQuotes: lb.newQuotes, localDone: lb.localDone,
                                   quoted: LBLocalLeads.shared.quoted, now: now, calendar: cal)
    }

    // MARK: Lift progress

    var gymArea: Area? { store.areas.first { $0.kind == "gym" } }
    var gymLocked: Bool { gymArea.map { !areaLock.isOpen($0) } ?? false }

    /// The chosen lift ("lift" option), else the most-trained one.
    func liftStat(_ spec: ForgeWidgetSpec) -> LiftStat? {
        LiftProgressSnapshot.pick(model.analysis.lifts, title: spec.settings.option("lift"))
    }

    func liftProgress(_ spec: ForgeWidgetSpec) -> LiftProgressSnapshot? {
        liftStat(spec).flatMap { LiftProgressSnapshot.build(lift: $0, lbs: model.useLbs) }
    }

    // MARK: Health

    var healthArea: Area? { store.areas.first(where: Summaries.isHealthArea) }
    var healthLocked: Bool { healthArea.map { !areaLock.isOpen($0) } ?? false }

    func healthSnapshot() -> HealthWidgetSnapshot {
        let stored = healthArea.map { store.metrics(in: $0) } ?? []
        let signals = HealthStatus.signals(health: model.health, stored: stored, now: now, calendar: cal)
        return HealthWidgetSnapshot.build(signals: signals,
                                          steps: HealthWidgetSnapshot.stepsSource(health: model.health.steps, stored: stored, calendar: cal),
                                          readiness: model.trustedReadiness, lastSynced: model.health.lastUpdated, now: now, calendar: cal)
    }

    // MARK: Custom

    func customArea(_ spec: ForgeWidgetSpec) -> Area? {
        spec.settings.option(CustomMetricSnapshot.areaKey).flatMap(UUID.init(uuidString:)).flatMap { store.area($0) }
    }

    func customMetric(_ spec: ForgeWidgetSpec) -> CustomMetricSnapshot? {
        guard let area = customArea(spec), let name = spec.settings.option(CustomMetricSnapshot.metricKey) else { return nil }
        return CustomMetricSnapshot.build(areaName: area.name, metrics: store.metrics(in: area), name: name, imperial: model.useLbs)
    }

    // MARK: Empty or not

    /// `choice` for the gallery-only kinds (nil for every other kind).
    func moreChoice(_ spec: ForgeWidgetSpec) -> WidgetEmptyChoice? {
        switch spec.kind {
        case .calendar:
            if !calendarOn { return .setup(.allowCalendar) }
            if noCalendarsShown { return .shrink("No calendars chosen") }
            return .choose(setup: nil, hasContent: calendarDay(spec).hasContent, calmLine: "Nothing on your calendar today")
        case .leads:
            let lb = LawnBrosStore.shared
            if lawnBrosLocked { return .shrink("Locked with Face ID") }
            if !lb.isSignedIn { return .setup(.signInLawnBros) }
            if !lb.hasData { return .content }   // loading: drawn by the widget at its own size
            return .choose(setup: nil, hasContent: leads().hasContent, calmLine: "No leads waiting for a reply")
        case .liftProgress:
            if gymLocked { return .shrink("Locked with Face ID") }
            if model.analysis.lifts.isEmpty { return model.hasHevy ? .shrink("No lifts in Hevy yet") : .setup(.connectHevy) }
            guard let lift = liftStat(spec) else {
                if let chosen = spec.settings.option("lift") { return .shrink("No sessions of \(chosen) yet") }
                return .shrink("No weighted lifts in Hevy yet")
            }
            guard let snap = LiftProgressSnapshot.build(lift: lift, lbs: model.useLbs) else { return .shrink("No weighted sets of \(lift.title)") }
            // Not trained in over 2 weeks: a full chart of old numbers isn't a glance; it collapses (history is in Gym → Progress).
            return LiftStaleness.choice(title: lift.title, latest: snap.latestDate, now: now, calendar: cal)
        case .health:
            if healthLocked { return .shrink("Locked with Face ID") }
            let s = healthSnapshot()
            if s.hasContent { return .content }
            let anyStored = healthArea.map { !store.metrics(in: $0).isEmpty } ?? false
            return (model.health.isEmpty && !anyStored) ? .setup(.connectHealth) : .shrink("No recent Apple Health data")
        case .custom:
            guard let area = customArea(spec), spec.settings.option(CustomMetricSnapshot.metricKey) != nil else { return .setup(.chooseMetric) }
            if !areaLock.isOpen(area) { return .shrink("Locked with Face ID") }
            if customMetric(spec) == nil {
                return .shrink("No \(MetricNames.name(spec.settings.option(CustomMetricSnapshot.metricKey) ?? "")) logged yet")
            }
            return .content
        default:
            return nil
        }
    }
}
