import Foundation

// Snapshots for the gallery-only Home widgets: Calendar, Leads, Lift progress, Health and Custom.
// Pure and unit-tested (HomeWidgetsMoreTests). Never invents numbers: unknown values stay nil.

// MARK: - Calendar

struct CalendarDaySnapshot: Equatable {
    struct Event: Equatable, Identifiable {
        var id: String
        var title: String
        var start: Date
        var end: Date
        var colorHex: String?
    }

    struct Day: Equatable, Identifiable {
        var id: Date { date }
        var date: Date
        var count: Int
        var isToday: Bool
    }

    /// Today's all-day events (titles only, no times).
    var allDay: [Event] = []
    /// Today's timed events, earliest first, past ones included (for the timeline).
    var timed: [Event] = []
    /// Happening now.
    var current: Event?
    /// Timed events that haven't started yet today.
    var upcoming: [Event] = []
    /// Today and the next 6 days with their event counts (empty unless asked for).
    var week: [Day] = []
    /// The window the mini timeline draws: 8 AM to 8 PM, widened to whole hours around today's events.
    var range: ClosedRange<Date>

    var hasContent: Bool { !allDay.isEmpty || !timed.isEmpty || week.contains { $0.count > 0 } }
    /// Timed events still ahead or running.
    var leftToday: Int { upcoming.count + (current == nil ? 0 : 1) }

    /// `today`: the shown calendars' events for today (CalendarService already leaves hidden calendars out).
    /// `week`: event counts for today and the next 6 days, when the large size asks for them.
    static func build(today: [CalEvent], week: [Int]? = nil, now: Date, calendar: Calendar) -> CalendarDaySnapshot {
        let dayStart = calendar.startOfDay(for: now)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        let onToday = today.filter { $0.start < dayEnd && $0.end > dayStart }
        let map: (CalEvent) -> Event = { Event(id: $0.id, title: $0.title, start: $0.start, end: $0.end, colorHex: $0.colorHex) }
        let timed = onToday.filter { !$0.isAllDay }.sorted { $0.start < $1.start }.map(map)
        let allDay = onToday.filter(\.isAllDay).map(map)

        let eight = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: now) ?? dayStart
        let twenty = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: now) ?? dayEnd
        var lower = eight, upper = twenty
        if let first = timed.map(\.start).min() {
            let h = calendar.dateInterval(of: .hour, for: max(dayStart, first))?.start ?? first
            lower = min(lower, h)
        }
        if let last = timed.map(\.end).max() {
            let clipped = min(dayEnd, last)
            var rounded = clipped
            if let hour = calendar.dateInterval(of: .hour, for: clipped), hour.start != clipped { rounded = hour.end }
            upper = max(upper, min(dayEnd, rounded))
        }

        var s = CalendarDaySnapshot(range: lower...max(upper, lower.addingTimeInterval(3600)))
        s.allDay = allDay
        s.timed = timed
        s.current = timed.first { $0.start <= now && $0.end > now }
        s.upcoming = timed.filter { $0.start > now }
        if let week {
            s.week = (0..<7).compactMap { i in
                guard let d = calendar.date(byAdding: .day, value: i, to: dayStart) else { return nil }
                // Today's count comes from today's list (always fresh), the rest from `week`.
                let count = i == 0 ? onToday.count : (week.indices.contains(i) ? week[i] : 0)
                return Day(date: d, count: count, isToday: i == 0)
            }
        }
        return s
    }
}

// MARK: - Leads (Lawn Bros, waiting for a reply)

struct LeadsSnapshot: Equatable {
    typealias Lead = LawnBrosSnapshot.Lead

    /// Highest priority first (LBLeadLogic: longest wait wins, a phone number adds a little).
    var leads: [Lead] = []

    var hasContent: Bool { !leads.isEmpty }
    var oldestWaitHours: Double? { leads.compactMap(\.hoursWaiting).max() }

    var urgency: DSUrgency {
        guard !leads.isEmpty else { return .normal }
        return (oldestWaitHours ?? 0) >= 24 ? .urgent : .attention
    }

    /// "under 1h", "20h", "3d".
    static func wait(_ hours: Double?) -> String? {
        guard let h = hours else { return nil }
        return h < 1 ? "under 1h" : h < 48 ? "\(Int(h.rounded()))h" : "\(Int((h / 24).rounded()))d"
    }

    /// Any index (swiped past either end) folded into the list.
    static func wrap(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((index % count) + count) % count
    }

    func lead(at index: Int) -> Lead? {
        leads.isEmpty ? nil : leads[Self.wrap(index, count: leads.count)]
    }

    /// Only leads at the New stage (nobody has replied yet): open Nextdoor leads not marked contacted or
    /// quoted, and website quotes still "new". Takes the store's lists, which already leave tests out.
    static func build(openLeads: [LBNextdoorLead], newQuotes: [LBQuote], localDone: Set<String>, quoted: Set<String>,
                      now: Date, calendar: Calendar) -> LeadsSnapshot {
        let nd = openLeads.filter { LBLeadLogic.stage($0, localDone: localDone, quotedLocally: quoted.contains($0.key)) == .new }
        let qs = newQuotes.filter { LBLeadLogic.stage($0) == .new }
        var score: [String: Double] = [:]
        for l in nd { score["nd:" + l.key] = LBLeadLogic.priority(l, localDone: localDone, quoted: quoted, testIds: [], now: now) }
        for q in qs { score["q:" + q.id] = LBLeadLogic.priority(q, testIds: [], now: now) }
        // Same rows (names, drafts) as the Lawn Bros widget, ordered by lead priority instead of wait alone.
        let rows = LawnBrosSnapshot.build(openLeads: nd, newQuotes: qs, jobs: [], now: now, calendar: calendar).leads
        let sorted = LBLeadLogic.byPriority(rows) { score[($0.isQuote ? "q:" : "nd:") + $0.id] ?? 0 }
        return LeadsSnapshot(leads: sorted)
    }
}

// MARK: - Lift progress

struct LiftProgressSnapshot: Equatable {
    var title: String
    var unit: String
    /// The latest session's top set, in display units.
    var latestWeight: Double
    var latestReps: Int?
    var latestDate: Date
    var latestIsPR: Bool
    /// Heaviest top set so far.
    var bestWeight: Double
    /// Best estimated 1RM, last 4 weeks vs the 4 weeks before (Analyzer); nil without both windows.
    var trendPct: Double?
    var isStalled: Bool
    var sessions: Int
    /// Top-set weight per session, oldest first (every weighted session, for the chart).
    var points: [LiftWeightSeries.Point]

    /// The last 12 sessions' top sets, for the sparkline.
    var recent: [Double] { points.suffix(12).map(\.weight) }

    /// "185 lb × 5".
    var latestText: String { Progression.format(latestWeight) + " " + unit + (latestReps.map { " × \($0)" } ?? "") }

    /// The chosen lift (case-insensitive title), else the weighted lift with the most sessions when nothing is chosen.
    /// A chosen lift that's no longer in the history gives nil (the widget says so, it never swaps silently).
    static func pick(_ lifts: [LiftStat], title: String?) -> LiftStat? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            let first = choices(lifts, limit: 1).first
            return lifts.first { $0.title == first }
        }
        return lifts.first { $0.title.caseInsensitiveCompare(title) == .orderedSame }
    }

    /// Lifts offered by the setting and "Switch lift": most sessions first.
    static func choices(_ lifts: [LiftStat], limit: Int = 30) -> [String] {
        Array(lifts.filter { l in l.points.contains { ($0.topSet.weightKg ?? 0) > 0 } }
            .sorted { $0.points.count != $1.points.count ? $0.points.count > $1.points.count : $0.title < $1.title }
            .prefix(limit).map(\.title))
    }

    /// The lift after `current` in `choices` (wraps; the first when `current` isn't there).
    static func next(after current: String?, in choices: [String]) -> String? {
        guard !choices.isEmpty else { return nil }
        // Nothing chosen means the first (automatic) one is showing, so "next" is the second.
        guard let current else { return choices.count > 1 ? choices[1] : choices[0] }
        guard let i = choices.firstIndex(where: { $0.caseInsensitiveCompare(current) == .orderedSame }) else { return choices[0] }
        return choices[(i + 1) % choices.count]
    }

    /// Nil when the lift has no weighted top set (bodyweight-only history): nothing to chart.
    static func build(lift: LiftStat, lbs: Bool) -> LiftProgressSnapshot? {
        let series = LiftWeightSeries.points(lift.points, lbs: lbs)
        guard let last = series.last, let best = series.map(\.weight).max() else { return nil }
        return LiftProgressSnapshot(title: lift.title, unit: lbs ? "lb" : "kg", latestWeight: last.weight, latestReps: last.reps,
                                    latestDate: last.date, latestIsPR: last.isPR, bestWeight: best, trendPct: lift.trendPct,
                                    isStalled: lift.isStalled, sessions: series.count, points: series)
    }
}

// MARK: - Health

struct HealthWidgetSnapshot: Equatable {
    var steps: HealthPage.StepsWeek
    /// Only readings Apple Health sent recently (HealthStatus freshness); older ones are never shown as current.
    var sleepHours: Double?
    var sleepDate: Date?
    var restingHR: Double?
    /// Trusted readiness only (ReadinessGate); nil without recent body data.
    var readiness: Int?
    var readinessLabel: String?
    var lastSynced: Date?
    /// Signals Apple Health has stopped sending ("HRV", "Sleep"...), for the "Fix Apple Health" line.
    var missing: [String] = []

    var stepsToday: Double? { steps.today }
    var hasContent: Bool { steps.hasData || sleepHours != nil || restingHR != nil || readiness != nil }

    static func build(signals: [HealthStatus.Signal], steps: [DailyMetric], readiness: Readiness?, lastSynced: Date?,
                      now: Date, calendar: Calendar) -> HealthWidgetSnapshot {
        let fresh: (String) -> HealthStatus.Signal? = { name in signals.first { $0.metric == name && $0.isFresh && $0.latestValue != nil } }
        let sleep = fresh("sleep_hours")
        let tracked: Set<String> = ["steps", "sleep_hours", "resting_hr", "hrv"]
        return HealthWidgetSnapshot(steps: HealthPage.stepsWeek(steps, now: now, calendar: calendar),
                                    sleepHours: sleep?.latestValue, sleepDate: sleep?.latestDate,
                                    restingHR: fresh("resting_hr")?.latestValue,
                                    readiness: readiness?.score, readinessLabel: readiness?.label, lastSynced: lastSynced,
                                    missing: signals.filter { !$0.isFresh && tracked.contains($0.metric) }.map(\.name))
    }

    /// Steps per day: Apple Health on this phone, else the steps stored in the Health area (synced from another device).
    static func stepsSource(health: [DailyMetric], stored: [Metric], calendar: Calendar) -> [DailyMetric] {
        guard health.isEmpty else { return health }
        let byDay = Dictionary(grouping: stored.filter { $0.name == "steps" }) { calendar.startOfDay(for: $0.recordedAt) }
        return byDay.compactMap { day, ms in ms.max { $0.recordedAt < $1.recordedAt }.map { DailyMetric(date: day, value: $0.value) } }
            .sorted { $0.date < $1.date }
    }
}

// MARK: - Custom (one metric from one area)

struct CustomMetricSnapshot: Equatable {
    var areaName: String
    /// Stored metric name ("deep_work_minutes") and its display name ("Deep work minutes").
    var metric: String
    var title: String
    /// Latest value in display units, with its unit (nil when the metric has none).
    var latest: Double
    var unit: String?
    var recordedAt: Date
    /// The value before the latest one, same units.
    var previous: Double?
    /// The last 14 readings, oldest first, display units.
    var series: [Double]

    var change: Double? { previous.map { latest - $0 } }
    var valueText: String { Summaries.number(latest) }

    /// Setting keys (per instance).
    static let areaKey = "area"
    static let metricKey = "metric_name"

    /// Metric names in an area, most recently recorded first (what the setting sheet lists).
    static func metricNames(_ metrics: [Metric]) -> [String] {
        var latest: [String: Date] = [:]
        for m in metrics { latest[m.name] = max(latest[m.name] ?? .distantPast, m.recordedAt) }
        return latest.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    /// Nil when the area has no reading of that metric. Water stored in ml shows in fl oz when imperial is on.
    static func build(areaName: String, metrics: [Metric], name: String, imperial: Bool) -> CustomMetricSnapshot? {
        let series = metrics.filter { $0.name == name }.sorted { $0.recordedAt < $1.recordedAt }
        guard let last = series.last else { return nil }
        let isWater = WaterUnits.isMl(last.unit)
        let display: (Metric) -> Double = { isWater ? WaterUnits.display(ml: $0.value, imperial: imperial) : $0.value }
        let unit: String? = isWater ? WaterUnits.unit(imperial: imperial) : last.unit?.nilIfBlank
        return CustomMetricSnapshot(areaName: areaName, metric: name, title: MetricNames.name(name), latest: display(last), unit: unit,
                                    recordedAt: last.recordedAt, previous: series.dropLast().last.map(display),
                                    series: series.suffix(14).map(display))
    }
}
