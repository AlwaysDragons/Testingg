import Foundation

// Pure logic for the Health area page: lead with what Apple Health actually has, and gather
// everything it has stopped sending into one "Fix Apple Health" card. Readiness math is not here.

enum HealthPage {
    /// Steps for the last 7 calendar days (oldest first). Days with no reading are nil, never 0.
    struct StepsWeek: Equatable {
        let days: [(date: Date, steps: Double?)]
        var today: Double? { days.last.flatMap { $0.steps } }
        /// Average of the days that have a reading; nil with none.
        var average: Double? {
            let vals = days.compactMap { $0.steps }
            return vals.isEmpty ? nil : vals.reduce(0, +) / Double(vals.count)
        }
        var hasData: Bool { days.contains { $0.steps != nil } }

        static func == (a: StepsWeek, b: StepsWeek) -> Bool {
            a.days.map { $0.date } == b.days.map { $0.date } && a.days.map { $0.steps } == b.days.map { $0.steps }
        }
    }

    static func stepsWeek(_ steps: [DailyMetric], now: Date = Date(), calendar: Calendar = .current) -> StepsWeek {
        let today = calendar.startOfDay(for: now)
        var days: [(date: Date, steps: Double?)] = []
        for back in (0..<7).reversed() {
            guard let d = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            days.append((date: d, steps: steps.first { calendar.isDate($0.date, inSameDayAs: d) }?.value))
        }
        return StepsWeek(days: days)
    }

    /// Signals with a current reading: what the page leads with.
    static func fresh(_ signals: [HealthStatus.Signal]) -> [HealthStatus.Signal] {
        signals.filter { $0.isFresh && $0.latestValue != nil }
    }

    /// Signals with no current reading: these go in the one "Fix Apple Health" card.
    static func missing(_ signals: [HealthStatus.Signal]) -> [HealthStatus.Signal] {
        signals.filter { !$0.isFresh }
    }

    /// One line per missing signal: "Last seen Oct 29, 2026" or "Never received".
    static func lastSeen(_ s: HealthStatus.Signal) -> String {
        guard let d = s.latestDate else { return "Never received" }
        return "Last seen " + d.formatted(.dateTime.month(.abbreviated).day().year())
    }

    /// "4 signals have no recent data" / "HRV has no recent data".
    static func missingTitle(_ missing: [HealthStatus.Signal]) -> String {
        missing.count == 1 ? "\(missing[0].name) has no recent data" : "\(missing.count) signals have no recent data"
    }
}
