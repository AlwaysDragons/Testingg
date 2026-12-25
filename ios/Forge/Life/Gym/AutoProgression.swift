import Foundation

/// Next-session targets for every exercise of your newest Hevy workout ("auto progression"). Pure.
///
/// Rules, from that exercise's real history only (never made-up numbers):
/// - Planned reps: the reps on the first top-weight set of the first session at the current top weight
///   (what you started this weight at). Hevy doesn't sync rep ranges, so this is the top of the range.
/// - Every top-weight set reached the planned reps last time → add the smallest step (5 lb / 2.5 kg).
/// - Missed reps → same weight; aim for the planned reps on every set (add reps).
/// - The last 3 sessions at the same weight all missed → deload about 10% (rounded down to the step).
/// - Bodyweight sets (no weight logged) → one more rep per set.
/// Weights come in kg (Hevy) and go out in display units (`lbs`).
enum AutoProgression {
    enum Decision: Equatable { case addWeight, addReps, deload, bodyweightReps }

    struct Suggestion: Equatable {
        let decision: Decision
        /// Number of working sets to do (top-weight sets last time).
        let sets: Int
        /// Reps to aim for on each set.
        let reps: Int
        /// Weight in display units; nil for bodyweight exercises.
        let weight: Double?
        let unit: String
        /// Last session: top weight (display units, nil for bodyweight) and reps per top-weight set.
        let lastWeight: Double?
        let lastReps: [Int]
        let lastDate: Date
        /// "hit 3×10 last time → +2.5 kg"
        let reason: String
    }

    /// Smallest sensible plate jump.
    static func step(lbs: Bool) -> Double { lbs ? 5 : 2.5 }
    /// Sessions in a row at one weight, all missed, before a deload.
    static let stallSessions = 3

    /// Suggestion from an exercise's sessions (any order). Nil without usable history.
    static func suggest(sessions: [Progression.Session], lbs: Bool) -> Suggestion? {
        let ordered = sessions.filter { !$0.sets.isEmpty }.sorted { $0.date > $1.date }
        guard let last = ordered.first else { return nil }
        let unit = lbs ? "lb" : "kg"

        // Bodyweight: nothing weighted last time.
        guard let lastTopKg = Progression.topWeight(last) else {
            let reps = last.sets.map(\.reps).filter { $0 > 0 }
            guard let minReps = reps.min() else { return nil }
            return Suggestion(decision: .bodyweightReps, sets: reps.count, reps: minReps + 1, weight: nil, unit: unit,
                              lastWeight: nil, lastReps: reps, lastDate: last.date,
                              reason: "\(reps.count)×\(repsText(reps)) last time → +1 rep")
        }

        // Consecutive most recent sessions at the same top weight (within 0.01 kg).
        var sameWeight: [Progression.Session] = []
        for s in ordered {
            guard let w = Progression.topWeight(s), abs(w - lastTopKg) < 0.01 else { break }
            sameWeight.append(s)
        }
        let first = sameWeight.last ?? last
        let planned = max(1, Progression.topSets(first).first?.reps ?? 1)
        let top = Progression.topSets(last)
        let lastReps = top.map(\.reps)
        let sets = max(1, top.count)
        let lastDisplay = Progression.clean(Progression.display(lastTopKg, lbs: lbs), lbs: lbs)
        let st = step(lbs: lbs)
        let stepText = Progression.format(st) + " " + unit

        func hit(_ s: Progression.Session) -> Bool { Progression.topSets(s).allSatisfy { $0.reps >= planned } }

        if hit(last) {
            return Suggestion(decision: .addWeight, sets: sets, reps: planned, weight: Progression.clean(lastDisplay + st, lbs: lbs),
                              unit: unit, lastWeight: lastDisplay, lastReps: lastReps, lastDate: last.date,
                              reason: "hit \(sets)×\(planned) last time → +\(stepText)")
        }
        let stalled = sameWeight.count >= stallSessions && sameWeight.prefix(stallSessions).allSatisfy { !hit($0) }
        if stalled {
            let lighter = deloadWeight(lastDisplay, lbs: lbs)
            return Suggestion(decision: .deload, sets: sets, reps: planned, weight: lighter, unit: unit,
                              lastWeight: lastDisplay, lastReps: lastReps, lastDate: last.date,
                              reason: "missed \(planned)s \(stallSessions) sessions at \(Progression.format(lastDisplay)) \(unit) → deload ~10%")
        }
        return Suggestion(decision: .addReps, sets: sets, reps: planned, weight: lastDisplay, unit: unit,
                          lastWeight: lastDisplay, lastReps: lastReps, lastDate: last.date,
                          reason: "\(repsText(lastReps)) last time → same weight, get every set to \(planned)")
    }

    /// About 10% lighter, rounded down to the step, never below one step.
    static func deloadWeight(_ w: Double, lbs: Bool) -> Double {
        let st = step(lbs: lbs)
        return max(st, (w * 0.9 / st).rounded(.down) * st)
    }

    /// "10, 10, 8"
    static func repsText(_ reps: [Int]) -> String {
        if let f = reps.first, reps.allSatisfy({ $0 == f }) { return String(f) }
        return reps.map(String.init).joined(separator: ", ")
    }

    /// Display units → kg for Hevy (2 decimals).
    static func kg(_ display: Double, lbs: Bool) -> Double {
        let v = lbs ? display / Progression.kgToLb : display
        return (v * 100).rounded() / 100
    }

    // MARK: Plan for the newest workout

    struct Item: Equatable, Identifiable {
        var id: String { key }
        /// Template id, or the lowercased title when Hevy has none.
        let key: String
        let title: String
        let templateId: String?
        let suggestion: Suggestion
    }

    struct Plan: Equatable {
        let workoutTitle: String
        let workoutDate: Date
        let items: [Item]
    }

    /// One suggestion per exercise of the newest workout, in workout order. Nil without workouts or usable sets.
    static func plan(workouts: [HevyWorkout], lbs: Bool) -> Plan? {
        guard let newest = workouts.max(by: { $0.startTime < $1.startTime }) else { return nil }
        var seen = Set<String>()
        let items: [Item] = newest.exercises
            .sorted { ($0.index ?? 0) < ($1.index ?? 0) }
            .compactMap { e in
                let key = e.exerciseTemplateId ?? e.title.lowercased()
                guard !e.workingSets.isEmpty, seen.insert(key).inserted else { return nil }
                let history = Progression.sessions(title: e.title, templateId: e.exerciseTemplateId, in: workouts)
                guard let s = suggest(sessions: history, lbs: lbs) else { return nil }
                return Item(key: key, title: e.title, templateId: e.exerciseTemplateId, suggestion: s)
            }
        guard !items.isEmpty else { return nil }
        return Plan(workoutTitle: newest.title, workoutDate: newest.startTime, items: items)
    }

    // MARK: Hevy routine bodies

    /// Your tweak on top of a suggestion: steps of weight and reps.
    struct Tweak: Equatable {
        var weightSteps = 0
        var reps = 0
    }

    /// Final weight (display units) and reps after a tweak; weight never below zero, reps at least 1.
    static func applied(_ s: Suggestion, _ t: Tweak, lbs: Bool) -> (weight: Double?, reps: Int) {
        let w = s.weight.map { max(0, $0 + Double(t.weightSteps) * step(lbs: lbs)) }
        return (w, max(1, s.reps + t.reps))
    }

    /// Routine exercises for Hevy (template id + `sets` sets at the target), via `HevyWriter.exerciseBody`.
    /// Exercises without a Hevy template id are left out.
    static func routineExercises(_ items: [Item], tweaks: [String: Tweak], lbs: Bool) -> [[String: Any]] {
        items.compactMap { item in
            guard let id = item.templateId, !id.isEmpty else { return nil }
            let a = applied(item.suggestion, tweaks[item.key] ?? Tweak(), lbs: lbs)
            let weight: Any = a.weight.map { kg($0, lbs: lbs) as Any } ?? NSNull()
            let set: [String: Any] = ["type": "normal", "weight_kg": weight, "reps": a.reps]
            let raw: [String: Any] = ["exercise_template_id": id, "sets": Array(repeating: set, count: item.suggestion.sets)]
            return HevyWriter.exerciseBody(raw, routine: true)
        }
    }

    /// An existing routine's exercises with the sets of matching exercises (same template id) replaced by
    /// the new targets; exercises the routine lacks are added at the end. Notes, rest and supersets are kept.
    static func merged(existing: [[String: Any]], new: [[String: Any]]) -> [[String: Any]] {
        var used = Set<String>()
        var out = existing.map { e -> [String: Any] in
            guard let id = e["exercise_template_id"] as? String,
                  let match = new.first(where: { ($0["exercise_template_id"] as? String) == id }) else { return e }
            used.insert(id)
            var copy = e
            copy["sets"] = match["sets"]
            return copy
        }
        out += new.filter { !used.contains(($0["exercise_template_id"] as? String) ?? "") }
        return out
    }

    /// "Push A (next)"
    static func nextTitle(_ workoutTitle: String) -> String {
        let t = workoutTitle.trimmingCharacters(in: .whitespaces)
        return (t.isEmpty ? "Workout" : t) + " (next)"
    }
}
