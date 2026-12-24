import Foundation

/// Decides whether the existing readiness score can be trusted today. The original
/// `Readiness.compute` scores whatever it's given, however old; this gate only passes it
/// HRV, resting HR and sleep from the last 2 days, and returns no score without at least
/// one of them (training load alone isn't readiness).
enum ReadinessGate {
    struct Input: Identifiable, Hashable {
        var id: String { name }
        let name: String
        let latest: Date?
        let isFresh: Bool
    }

    struct Result {
        let readiness: Readiness?
        let inputs: [Input]
        /// Names of the body signals with no reading in the last 2 days.
        var missing: [String] { inputs.filter { !$0.isFresh && $0.name != "Training load" }.map(\.name) }
    }

    static let freshDays = 2

    static func isFresh(_ date: Date?, now: Date, calendar: Calendar) -> Bool {
        guard let date else { return false }
        let cutoff = calendar.date(byAdding: .day, value: -freshDays, to: calendar.startOfDay(for: now)) ?? now
        return date >= cutoff
    }

    static func evaluate(health: HealthData, analysis: Analysis, now: Date = Date(), calendar: Calendar = .current) -> Result {
        var h = health
        let signals: [(String, WritableKeyPath<HealthData, [DailyMetric]>)] = [("HRV", \.hrv), ("Resting HR", \.restingHr), ("Sleep", \.sleepHours)]
        var inputs: [Input] = []
        for (name, path) in signals {
            let latest = health[keyPath: path].latest?.date
            let fresh = isFresh(latest, now: now, calendar: calendar)
            if !fresh { h[keyPath: path] = [] }   // stale: leave it out of the score
            inputs.append(Input(name: name, latest: latest, isFresh: fresh))
        }
        let lastWorkout = analysis.totalWorkouts > 0 ? analysis.lastTrained.values.max() : nil
        inputs.append(Input(name: "Training load", latest: lastWorkout, isFresh: analysis.totalWorkouts > 0))
        guard inputs.contains(where: { $0.isFresh && $0.name != "Training load" }) else {
            return Result(readiness: nil, inputs: inputs)
        }
        // A fresh reading can still score nothing (HRV and resting HR need a 30-day baseline). Then the
        // score would rest on training load alone (often 100 after a rest day): that's not readiness.
        guard let r = Readiness.compute(health: h, analysis: analysis, now: now),
              r.factors.contains(where: { bodySignals.contains($0.name) }) else {
            return Result(readiness: nil, inputs: inputs)
        }
        return Result(readiness: r, inputs: inputs)
    }

    /// Factor names that are body data (training load alone isn't readiness).
    static let bodySignals: Set<String> = ["HRV", "Resting HR", "Sleep"]

    /// Stored metric names of the body signals (HealthKitIntegration writes these to the Health area).
    static let bodySignalMetrics: Set<String> = ["hrv", "resting_hr", "sleep_hours"]

    /// Saved "readiness" points that rest on body data. A point counts only when HRV, resting HR or
    /// sleep was recorded in the same metrics within `freshDays` before its day (the gate's rule).
    /// Older builds saved scores computed from training load or stale data (e.g. 100); those are
    /// left in the database but never shown or charted. Every other metric passes through untouched.
    static func supportedMetrics(_ metrics: [Metric], calendar: Calendar = .current) -> [Metric] {
        guard metrics.contains(where: { $0.name == "readiness" }) else { return metrics }
        var signalDays: [UUID: Set<Date>] = [:]
        for m in metrics where bodySignalMetrics.contains(m.name) {
            signalDays[m.areaId, default: []].insert(calendar.startOfDay(for: m.recordedAt))
        }
        return metrics.filter { m in
            guard m.name == "readiness" else { return true }
            guard let days = signalDays[m.areaId] else { return false }
            let day = calendar.startOfDay(for: m.recordedAt)
            return (0...freshDays).contains { back in
                calendar.date(byAdding: .day, value: -back, to: day).map(days.contains) ?? false
            }
        }
    }
}

extension AppModel {
    /// Readiness only when it rests on recent body data (see ReadinessGate). Use this, not `readiness`.
    var readinessCheck: ReadinessGate.Result { ReadinessGate.evaluate(health: health, analysis: analysis) }
    var trustedReadiness: Readiness? { demoMode ? readiness : readinessCheck.readiness }
}

/// The one weekly gym target every screen and the assistant use: the gym area's stored
/// `weekly_target` when set, else the number of training days, else 3.
enum GymTarget {
    static func effective(config: JSONValue, trainingDays: Set<Int>) -> (value: Int, source: String) {
        if let t = config["weekly_target"]?.int, t > 0 { return (t, "set as the gym area's weekly_target") }
        if !trainingDays.isEmpty { return (trainingDays.count, "from the training days in Settings; not stored as weekly_target yet") }
        return (3, "default; not set")
    }
}
