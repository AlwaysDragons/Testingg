import Foundation

/// This week vs last week for the main Apple Health signals: sleep, HRV, resting heart rate, steps and
/// bodyweight. Read-only on `HealthData` (HealthKitManager is untouched). A trend needs at least three
/// readings in each week, so a sparse week never shows a made-up change. Pure and unit-tested.
enum HealthTrends {
    /// Which direction is an improvement.
    enum Better: Sendable { case higher, lower, neither }

    struct Kind: Identifiable, Equatable, Sendable {
        let metric: String
        let name: String
        let better: Better
        /// Daily totals (steps) leave today out: half a day would always look like a drop.
        let includeToday: Bool
        var id: String { metric }
    }

    static let kinds: [Kind] = [
        Kind(metric: "sleep_hours", name: "Sleep", better: .higher, includeToday: true),
        Kind(metric: "hrv", name: "HRV", better: .higher, includeToday: true),
        Kind(metric: "resting_hr", name: "Resting heart rate", better: .lower, includeToday: true),
        Kind(metric: "steps", name: "Steps", better: .higher, includeToday: false),
        Kind(metric: "bodyweight", name: "Bodyweight", better: .neither, includeToday: true),
    ]

    static func series(_ metric: String, in h: HealthData) -> [DailyMetric] {
        switch metric {
        case "sleep_hours": return h.sleepHours
        case "hrv": return h.hrv
        case "resting_hr": return h.restingHr
        case "steps": return h.steps
        case "bodyweight": return h.bodyMassKg
        default: return []
        }
    }

    struct Trend: Identifiable, Equatable, Sendable {
        let kind: Kind
        /// Averages of the readings in each 7-day window.
        let thisWeek: Double
        let lastWeek: Double
        let daysThis: Int
        let daysLast: Int
        var id: String { kind.metric }
        var change: Double { thisWeek - lastWeek }
        var pct: Double? { lastWeek != 0 ? change / lastWeek * 100 : nil }
        /// Under 1% either way reads as steady.
        var isSteady: Bool { abs(pct ?? 0) < 1 }
        var isBetter: Bool {
            guard !isSteady else { return false }
            switch kind.better {
            case .higher: return change > 0
            case .lower: return change < 0
            case .neither: return false
            }
        }
    }

    /// The last 7 days (ending today, or yesterday for daily totals) against the 7 before.
    static func weekOverWeek(_ series: [DailyMetric], kind: Kind, now: Date = Date(), calendar: Calendar = .current, minDays: Int = 3) -> Trend? {
        let today = calendar.startOfDay(for: now)
        guard let end = kind.includeToday ? calendar.date(byAdding: .day, value: 1, to: today) : today,
              let mid = calendar.date(byAdding: .day, value: -7, to: end),
              let start = calendar.date(byAdding: .day, value: -14, to: end) else { return nil }
        let this = series.filter { $0.date >= mid && $0.date < end }.map(\.value)
        let last = series.filter { $0.date >= start && $0.date < mid }.map(\.value)
        guard this.count >= minDays, last.count >= minDays else { return nil }
        return Trend(kind: kind, thisWeek: this.reduce(0, +) / Double(this.count), lastWeek: last.reduce(0, +) / Double(last.count),
                     daysThis: this.count, daysLast: last.count)
    }

    static func all(_ h: HealthData, now: Date = Date(), calendar: Calendar = .current) -> [Trend] {
        kinds.compactMap { weekOverWeek(series($0.metric, in: h), kind: $0, now: now, calendar: calendar) }
    }

    /// "+0.4 h", "-3 bpm", "+1,204", "-1.2 lb"; "Steady" under 1%.
    static func changeText(_ t: Trend, lbs: Bool) -> String {
        if t.isSteady { return "Steady" }
        let c = t.change
        switch t.kind.metric {
        case "sleep_hours": return String(format: "%+.1f h", c)
        case "hrv": return String(format: "%+.0f ms", c)
        case "resting_hr": return String(format: "%+.0f bpm", c)
        case "steps":
            let n = Int(c.rounded())
            return (n >= 0 ? "+" : "-") + abs(n).formatted()
        case "bodyweight": return String(format: "%+.1f ", lbs ? c * Fmt.kgToLb : c) + (lbs ? "lb" : "kg")
        default: return String(format: "%+.1f", c)
        }
    }
}

/// The trend chart's window. Apple Health data in Forge covers about 60 days.
enum HealthTrendRange: String, CaseIterable, Identifiable, Sendable {
    case twoWeeks = "14D", month = "30D", twoMonths = "60D"
    var id: String { rawValue }
    var days: Int {
        switch self {
        case .twoWeeks: return 14
        case .month: return 30
        case .twoMonths: return 60
        }
    }

    /// Readings inside the window (ending today), oldest first.
    func points(_ series: [DailyMetric], now: Date = Date(), calendar: Calendar = .current) -> [DailyMetric] {
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now)) ?? now
        return series.filter { $0.date >= start }.sorted { $0.date < $1.date }
    }
}
