import Foundation

/// Progressive overload targets per exercise from Hevy history. Pure: no UI, no stored state.
///
/// Rule (applied to the most recent session of the exercise):
/// - Hit every planned rep on every working set at the top weight → add weight:
///   +5 lb upper body / +10 lb lower body (metric: +2.5 kg / +5 kg).
/// - Missed reps → hold the same weight.
/// - Missed reps in the last two sessions in a row → drop 10%, rounded to 5 lb (metric: 2.5 kg).
///
/// "Planned reps": Hevy logs what you did, not a rep target, and routines aren't synced, so a set's
/// target is its own `targetReps` when the caller knows it, otherwise the reps on the first working
/// set at that session's top weight. Back-off and drop sets (lighter than the top weight) are ignored.
/// Weights are stored in kg (Hevy) and returned in the user's units.
enum Progression {
    enum BodyRegion: Equatable { case upper, lower }
    enum Decision: Equatable { case increase, hold, deload }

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
    }

    static let kgToLb = 2.20462

    // MARK: Rule

    /// Next target from an exercise's sessions (any order). Nil when there's no weighted history.
    static func target(sessions: [Session], region: BodyRegion, lbs: Bool) -> Target? {
        let ordered = sessions.filter { topWeight($0) != nil }.sorted { $0.date > $1.date }
        guard let last = ordered.first, let lastTopKg = topWeight(last), let lastHit = hitAllReps(last) else { return nil }
        let decision: Decision
        if lastHit {
            decision = .increase
        } else if ordered.count > 1, hitAllReps(ordered[1]) == false {
            decision = .deload
        } else {
            decision = .hold
        }
        let lastDisplay = clean(display(lastTopKg, lbs: lbs), lbs: lbs)
        let next = nextWeight(from: lastDisplay, decision: decision, region: region, lbs: lbs)
        let top = topSets(last)
        return Target(decision: decision, lastWeight: lastDisplay, weight: next, unit: lbs ? "lb" : "kg",
                      reps: plannedReps(top.first) ?? top.first?.reps ?? 0, lastDate: last.date, lastReps: top.map(\.reps))
    }

    /// Weight for the next session, in display units.
    static func nextWeight(from last: Double, decision: Decision, region: BodyRegion, lbs: Bool) -> Double {
        switch decision {
        case .increase:
            let step: Double = lbs ? (region == .lower ? 10 : 5) : (region == .lower ? 5 : 2.5)
            return clean(last + step, lbs: lbs)
        case .hold:
            return last
        case .deload:
            let step: Double = lbs ? 5 : 2.5
            return max(step, round(last * 0.9, to: step))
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

    private static func plannedReps(_ s: SetResult?) -> Int? { s.map { $0.targetReps ?? $0.reps } }

    // MARK: Units

    static func display(_ kg: Double, lbs: Bool) -> Double { lbs ? kg * kgToLb : kg }

    /// Removes kg→lb float noise (61.235 kg → 135.0 lb): nearest 0.5 lb or 0.25 kg.
    static func clean(_ v: Double, lbs: Bool) -> Double { round(v, to: lbs ? 0.5 : 0.25) }

    static func round(_ v: Double, to step: Double) -> Double { (v / step).rounded() * step }

    /// "135" or "137.5".
    static func format(_ v: Double) -> String {
        v.rounded() == v ? String(Int(v)) : String(format: "%.1f", v)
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
