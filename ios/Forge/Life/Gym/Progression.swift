import Foundation

/// Progressive overload targets per exercise from Hevy history. Pure: no UI, no stored state.
///
/// The rule itself lives in `ProgressionRule` (shared with `AutoProgression`, so every screen shows the
/// same numbers): layoff gate (21+ days → about 10% lighter) first; all planned reps hit → +5 lb upper /
/// +10 lb lower (metric +2.5 / +5 kg); missed → same weight; missed twice in a row at the same weight →
/// about 10% lighter, rounded down to 5 lb / 2.5 kg.
///
/// "Planned reps": a set's own `targetReps` when the caller knows it, otherwise the reps on the first
/// top-weight set of the first session at the current weight. Back-off and drop sets are ignored.
/// Weights are stored in kg (Hevy) and returned in the user's units.
enum Progression {
    enum BodyRegion: Equatable { case upper, lower }
    enum Decision: Equatable { case increase, hold, deload, layoff }

    struct SetResult: Equatable {
        let weightKg: Double
        let reps: Int
        /// Known rep target (e.g. from a routine). Nil: use the session's first top-weight set.
        var targetReps: Int? = nil
    }

    /// One past session of an exercise: its working sets (no warm-ups).
    struct Session: Equatable {
        let date: Date
        let sets: [SetResult]
    }

    struct Target: Equatable {
        let decision: Decision
        /// Last session's top working weight, in `unit`.
        let lastWeight: Double
        /// Next session's target weight, in `unit`.
        let weight: Double
        let unit: String
        /// Reps to aim for on each set (last session's planned reps).
        let reps: Int
        let lastDate: Date
        /// Reps done on each top-weight set last session, e.g. [8, 8, 6].
        let lastReps: [Int]
        /// Plain-words reason from the shared rule ("hit 3×8 last time → +5 lb").
        var reason: String = ""
        /// Top-weight sets last time.
        var sets: Int = 1
    }

    static let kgToLb = 2.20462

    // MARK: Rule

    /// Next target from an exercise's sessions (any order). Nil when there's no weighted history.
    /// `now` drives the layoff gate (21+ days since the last session → about 10% lighter, never heavier).
    static func target(sessions: [Session], region: BodyRegion, lbs: Bool, now: Date = Date(),
                       calendar: Calendar = .current, layoffLabel: String? = nil) -> Target? {
        guard let r = ProgressionRule.decide(sessions: sessions, region: region, lbs: lbs, now: now,
                                             calendar: calendar, layoffLabel: layoffLabel) else { return nil }
        let decision: Decision
        switch r.outcome {
        case .increase: decision = .increase
        case .hold: decision = .hold
        case .deload: decision = .deload
        case .layoff: decision = .layoff
        }
        return Target(decision: decision, lastWeight: r.lastWeight, weight: r.weight, unit: r.unit, reps: r.reps,
                      lastDate: r.lastDate, lastReps: r.lastReps, reason: r.reason, sets: r.sets)
    }

    /// Weight for the next session, in display units.
    static func nextWeight(from last: Double, decision: Decision, region: BodyRegion, lbs: Bool) -> Double {
        switch decision {
        case .increase:
            return clean(last + ProgressionRule.increaseStep(region: region, lbs: lbs), lbs: lbs)
        case .hold:
            return last
        case .deload, .layoff:
            return ProgressionRule.lighter(last, lbs: lbs)
        }
    }

    /// True when every top-weight working set reached its planned reps. Nil when the session has no weighted sets.
    static func hitAllReps(_ s: Session) -> Bool? {
        let top = topSets(s)
        guard let first = top.first else { return nil }
        let planned = first.targetReps ?? first.reps
        guard planned > 0 else { return false }
        return top.allSatisfy { $0.reps >= ($0.targetReps ?? planned) }
    }

    /// Heaviest working weight in the session (kg), nil when nothing was weighted.
    static func topWeight(_ s: Session) -> Double? {
        s.sets.map(\.weightKg).filter { $0 > 0 }.max()
    }

    /// Working sets at the session's top weight (within 0.01 kg), in logged order.
    static func topSets(_ s: Session) -> [SetResult] {
        guard let top = topWeight(s) else { return [] }
        return s.sets.filter { abs($0.weightKg - top) < 0.01 }
    }


    // MARK: Units

    static func display(_ kg: Double, lbs: Bool) -> Double { lbs ? kg * kgToLb : kg }

    /// Removes kg→lb float noise (61.235 kg → 135.0 lb): nearest 0.5 lb or 0.25 kg.
    static func clean(_ v: Double, lbs: Bool) -> Double { round(v, to: lbs ? 0.5 : 0.25) }

    static func round(_ v: Double, to step: Double) -> Double { (v / step).rounded() * step }

    /// "135", "137.5" or "61.25" (kg is cleaned to 0.25, so two decimals can matter).
    static func format(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        if r.rounded() == r { return String(Int(r)) }
        var s = String(format: "%.2f", r)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }

    // MARK: Classification

    /// Lower body when the exercise's muscle group is a leg group, or its name says so
    /// (deadlifts are often filed under lower back). Everything else counts as upper body.
    static func region(title: String, group: MuscleGroup) -> BodyRegion {
        if group.category == .legs { return .lower }
        let s = title.lowercased()
        let lowerWords = ["squat", "deadlift", "rdl", "romanian", "leg press", "lunge", "leg curl", "leg extension",
                          "hip thrust", "glute", "calf", "good morning", "step up", "step-up", "hack"]
        return lowerWords.contains { s.contains($0) } ? .lower : .upper
    }

    // MARK: From Hevy

    /// Sessions of one exercise across workouts, matched by template id when both have one, otherwise by title.
    /// Several entries of the same exercise in one workout are merged into one session.
    static func sessions(title: String, templateId: String?, in workouts: [HevyWorkout]) -> [Session] {
        workouts.compactMap { w in
            let matches = w.exercises.filter { e in
                if let a = templateId, let b = e.exerciseTemplateId { return a == b }
                return e.title.caseInsensitiveCompare(title) == .orderedSame
            }
            let sets = matches.flatMap(\.workingSets).compactMap { s -> SetResult? in
                guard let r = s.reps else { return nil }
                return SetResult(weightKg: s.weightKg ?? 0, reps: r)
            }
            return sets.isEmpty ? nil : Session(date: w.startTime, sets: sets)
        }
    }
}
