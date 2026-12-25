import Foundation

/// Next-session targets for every exercise of your newest Hevy workout ("auto progression"). Pure.
///
/// Weighted exercises follow the one shared rule, `ProgressionRule` (same numbers as Gym Today and Home):
/// layoff gate (21+ days → about 10% lighter, never heavier) first; every top-weight set reached the
/// planned reps → +5 lb upper / +10 lb lower (metric +2.5 / +5 kg); missed → same weight, add reps;
/// missed twice in a row at the same weight → deload about 10% (rounded down to the step).
/// Bodyweight sets (no weight logged) → one more rep per set (same reps after a 21+ day gap).
/// Weights come in kg (Hevy) and go out in display units (`lbs`).
enum AutoProgression {
    enum Decision: Equatable { case addWeight, addReps, deload, bodyweightReps, layoff }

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
    /// Sessions in a row at one weight, all missed, before a deload (the shared rule's number).
    static let stallSessions = ProgressionRule.missesBeforeDeload

    /// Suggestion from an exercise's sessions (any order). Nil without usable history.
    /// `region` picks the weight step (+5 lb upper / +10 lb lower); `now` drives the layoff gate.
    static func suggest(sessions: [Progression.Session], lbs: Bool, region: Progression.BodyRegion = .upper,
                        now: Date = Date(), calendar: Calendar = .current, layoffLabel: String? = nil) -> Suggestion? {
        let ordered = sessions.filter { !$0.sets.isEmpty }.sorted { $0.date > $1.date }
        guard let last = ordered.first else { return nil }
        let unit = lbs ? "lb" : "kg"

        // Bodyweight: nothing weighted last time.
        guard Progression.topWeight(last) != nil else {
            let reps = last.sets.map(\.reps).filter { $0 > 0 }
            guard let minReps = reps.min() else { return nil }
            let gap = ProgressionRule.days(from: last.date, to: now, calendar: calendar)
            if gap >= ProgressionRule.layoffDays {
                return Suggestion(decision: .layoff, sets: reps.count, reps: minReps, weight: nil, unit: unit,
                                  lastWeight: nil, lastReps: reps, lastDate: last.date,
                                  reason: "\(gap) days " + (layoffLabel.map { "since your last \($0)" } ?? "since you last did this") + ", so same reps as last time.")
            }
            return Suggestion(decision: .bodyweightReps, sets: reps.count, reps: minReps + 1, weight: nil, unit: unit,
                              lastWeight: nil, lastReps: reps, lastDate: last.date,
                              reason: "\(reps.count)×\(repsText(reps)) last time → +1 rep")
        }

        guard let r = ProgressionRule.decide(sessions: ordered, region: region, lbs: lbs, now: now,
                                             calendar: calendar, layoffLabel: layoffLabel) else { return nil }
        let decision: Decision
        switch r.outcome {
        case .increase: decision = .addWeight
        case .hold: decision = .addReps
        case .deload: decision = .deload
        case .layoff: decision = .layoff
        }
        return Suggestion(decision: decision, sets: r.sets, reps: r.reps, weight: r.weight, unit: unit,
                          lastWeight: r.lastWeight, lastReps: r.lastReps, lastDate: r.lastDate, reason: r.reason)
    }

    /// About 10% lighter, rounded down to the step, never below one step (never above `w`).
    static func deloadWeight(_ w: Double, lbs: Bool) -> Double { ProgressionRule.lighter(w, lbs: lbs) }

    /// "10, 10, 8"
    static func repsText(_ reps: [Int]) -> String { ProgressionRule.repsText(reps) }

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
    /// `primary` classifies upper / lower body (nil: guessed from the title).
    static func plan(workouts: [HevyWorkout], lbs: Bool, primary: ((HevyExercise) -> MuscleGroup)? = nil,
                     now: Date = Date()) -> Plan? {
        guard let newest = workouts.max(by: { $0.startTime < $1.startTime }) else { return nil }
        var seen = Set<String>()
        let items: [Item] = newest.exercises
            .sorted { ($0.index ?? 0) < ($1.index ?? 0) }
            .compactMap { e in
                let key = e.exerciseTemplateId ?? e.title.lowercased()
                guard !e.workingSets.isEmpty, seen.insert(key).inserted else { return nil }
                let history = Progression.sessions(title: e.title, templateId: e.exerciseTemplateId, in: workouts)
                let group = primary?(e) ?? MuscleGroup.guess(fromTitle: e.title)
                let region = Progression.region(title: e.title, group: group)
                guard let s = suggest(sessions: history, lbs: lbs, region: region, now: now) else { return nil }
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
