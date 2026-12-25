import Foundation

/// The one progression rule every gym screen uses (Gym Today "Next workout", the next-session page,
/// Home, widgets and the assistant all read it through `Progression.target` / `AutoProgression.suggest`,
/// which both call `ProgressionRule.decide`). Pure: no UI, no stored state, every input passed in.
///
/// Applied to one exercise's real history (never made-up numbers), in this order:
/// 1. Layoff gate: 21+ days since you last did this exercise → start about 10% lighter than last time,
///    rounded down to 5 lb / 2.5 kg. Never heavier after a gap, whatever happened last session.
/// 2. Hit every planned rep on every top-weight set last time → add weight:
///    +5 lb upper body / +10 lb lower body (metric: +2.5 kg / +5 kg), in the user's units (`useLbs`).
/// 3. Missed reps → same weight.
/// 4. Missed reps two sessions in a row at the same weight → deload about 10% (rounded down to the step).
///
/// "Planned reps": a set's known `targetReps` when there is one, otherwise the reps on the first
/// top-weight set of the first session at the current weight (what you started this weight at; Hevy
/// doesn't sync rep ranges). Back-off and drop sets (lighter than the top weight) are ignored.
enum ProgressionRule {
    /// Days without an exercise after which it starts lighter.
    static let layoffDays = 21
    /// Missed sessions in a row at one weight before a deload.
    static let missesBeforeDeload = 2

    enum Outcome: Equatable, Sendable { case increase, hold, deload, layoff }

    struct Result: Equatable {
        let outcome: Outcome
        /// Last session's top working weight, display units.
        let lastWeight: Double
        /// Next session's weight, display units.
        let weight: Double
        let unit: String
        /// Reps to aim for on each set.
        let reps: Int
        /// Top-weight sets last time (at least 1).
        let sets: Int
        /// Reps done on each top-weight set last session, e.g. [8, 8, 6].
        let lastReps: [Int]
        let lastDate: Date
        /// Whole days from the last session to `now`.
        let daysSince: Int
        /// One plain line, e.g. "37 days since your last leg day, so this starts about 10% lighter."
        let reason: String
    }

    /// Weight added after a session where every planned rep was hit.
    static func increaseStep(region: Progression.BodyRegion, lbs: Bool) -> Double {
        lbs ? (region == .lower ? 10 : 5) : (region == .lower ? 5 : 2.5)
    }

    /// Smallest plate jump, used for rounding lighter weights.
    static func plateStep(lbs: Bool) -> Double { lbs ? 5 : 2.5 }

    /// About 10% lighter, rounded down to the plate step, never below one step and never above `w`.
    static func lighter(_ w: Double, lbs: Bool) -> Double {
        let st = plateStep(lbs: lbs)
        return min(w, max(st, (w * 0.9 / st).rounded(.down) * st))
    }

    /// Calendar days between two dates (start of day to start of day), never negative.
    static func days(from a: Date, to b: Date, calendar: Calendar = .current) -> Int {
        max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: b)).day ?? 0)
    }

    /// The rule in one footer line, in the user's units.
    static func summary(lbs: Bool) -> String {
        lbs ? "All reps hit last time: +5 lb upper body, +10 lb lower body. Missed: same weight. Missed twice in a row: about 10% lighter. 21+ days off: about 10% lighter."
            : "All reps hit last time: +2.5 kg upper body, +5 kg lower body. Missed: same weight. Missed twice in a row: about 10% lighter. 21+ days off: about 10% lighter."
    }

    /// "10, 10, 8" (or "10" when every set matched).
    static func repsText(_ reps: [Int]) -> String {
        if let f = reps.first, reps.allSatisfy({ $0 == f }) { return String(f) }
        return reps.map(String.init).joined(separator: ", ")
    }

    /// The decision for one exercise. Nil when it has no weighted sets (bodyweight is handled by `AutoProgression`).
    /// - Parameter layoffLabel: what the gap is named in the reason ("leg day"); nil → "since you last did this lift".
    static func decide(sessions: [Progression.Session], region: Progression.BodyRegion, lbs: Bool,
                       now: Date = Date(), calendar: Calendar = .current, layoffLabel: String? = nil) -> Result? {
        let ordered = sessions.filter { Progression.topWeight($0) != nil }.sorted { $0.date > $1.date }
        guard let last = ordered.first, let lastTopKg = Progression.topWeight(last) else { return nil }

        // Most recent sessions in a row at the same top weight (within 0.01 kg).
        var sameWeight: [Progression.Session] = []
        for s in ordered {
            guard let w = Progression.topWeight(s), abs(w - lastTopKg) < 0.01 else { break }
            sameWeight.append(s)
        }
        let firstAtWeight = Progression.topSets(sameWeight.last ?? last).first
        let planned = max(1, firstAtWeight.map { $0.targetReps ?? $0.reps } ?? 1)
        func hit(_ s: Progression.Session) -> Bool {
            let top = Progression.topSets(s)
            return !top.isEmpty && top.allSatisfy { $0.reps >= ($0.targetReps ?? planned) }
        }

        let top = Progression.topSets(last)
        let lastReps = top.map(\.reps)
        let sets = max(1, top.count)
        let unit = lbs ? "lb" : "kg"
        let lastDisplay = Progression.clean(Progression.display(lastTopKg, lbs: lbs), lbs: lbs)
        let gap = days(from: last.date, to: now, calendar: calendar)

        func result(_ o: Outcome, _ weight: Double, _ reason: String) -> Result {
            Result(outcome: o, lastWeight: lastDisplay, weight: weight, unit: unit, reps: planned, sets: sets,
                   lastReps: lastReps, lastDate: last.date, daysSince: gap, reason: reason)
        }

        // 1. Layoff gate first: after a long gap, never heavier.
        if gap >= layoffDays {
            let since = layoffLabel.map { "since your last \($0)" } ?? "since you last did this lift"
            return result(.layoff, lighter(lastDisplay, lbs: lbs), "\(gap) days \(since), so this starts about 10% lighter.")
        }
        // 2. Every planned rep hit → add weight.
        if hit(last) {
            let st = increaseStep(region: region, lbs: lbs)
            return result(.increase, Progression.clean(lastDisplay + st, lbs: lbs),
                          "hit \(sets)×\(planned) last time → +\(Progression.format(st)) \(unit)")
        }
        // 4. Missed twice in a row at this weight → deload.
        if sameWeight.count >= missesBeforeDeload, sameWeight.prefix(missesBeforeDeload).allSatisfy({ !hit($0) }) {
            return result(.deload, lighter(lastDisplay, lbs: lbs),
                          "missed \(planned)s \(missesBeforeDeload) sessions in a row at \(Progression.format(lastDisplay)) \(unit) → about 10% lighter")
        }
        // 3. Missed once → same weight.
        return result(.hold, lastDisplay, "\(repsText(lastReps)) last time → same weight, get every set to \(planned)")
    }
}
