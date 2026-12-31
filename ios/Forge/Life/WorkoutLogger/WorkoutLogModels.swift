import Foundation

// MARK: - In-progress workout (Codable, saved to disk on every change)

/// The type of a set, shown in the SET column (number, W, D or F) and sent to Hevy as its `type`.
enum LoggedSetKind: String, Codable, CaseIterable, Sendable {
    case normal, warmup, dropset, failure

    /// Hevy's set `type` string.
    var hevyType: String { rawValue }

    /// From Hevy's `type` (unknown values count as normal).
    init(hevyType: String?) {
        self = LoggedSetKind(rawValue: (hevyType ?? "").lowercased()) ?? .normal
    }

    var letter: String? {
        switch self {
        case .normal: return nil
        case .warmup: return "W"
        case .dropset: return "D"
        case .failure: return "F"
        }
    }

    var menuTitle: String {
        switch self {
        case .normal: return "Normal set"
        case .warmup: return "Warm-up set"
        case .dropset: return "Drop set"
        case .failure: return "Failure set"
        }
    }
}

/// One row of the set table. Weight and reps are kept as typed (in the workout's unit) so editing never
/// rewrites what you type; numbers are parsed when needed.
struct LoggedSet: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var kind: LoggedSetKind = .normal
    var weightText = ""
    var repsText = ""
    var done = false
    /// Timed and cardio exercises (Hevy `duration_seconds`); nil for weight × reps sets.
    var durationSeconds: Int? = nil
    /// Cardio exercises (Hevy `distance_meters`); nil otherwise.
    var distanceMeters: Double? = nil
    /// When "Log set" checked it off (measures the rest you really took; routine auto-update). Nil on older saves.
    var doneAt: Date? = nil
}

struct LoggedExercise: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    /// Hevy exercise template id; nil when no library entry matched (such exercises can't be sent to Hevy).
    var templateId: String?
    var title: String
    var notes = ""
    /// Rest after a checked set, seconds (0 = off).
    var restSeconds = 90
    var sets: [LoggedSet] = [LoggedSet()]
    /// Hevy template `type` ("weight_reps", "bodyweight_reps", "duration", "distance_duration"...); nil = weight × reps.
    var exerciseType: String? = nil
}

/// A running rest timer, saved with the workout so a relaunch keeps counting down.
struct LoggedRest: Codable, Equatable, Sendable {
    var endsAt: Date
    var total: Int
    var exercise: String?
}

/// One "Log set" step, so "Undo last set" can put the set back exactly as it was and stop the rest it started.
struct LoggedUndo: Codable, Equatable, Sendable {
    var exerciseId: UUID
    var before: LoggedSet
    /// The rest this log started (nil when none), and the one running before it.
    var startedRest: LoggedRest?
    var previousRest: LoggedRest?
    var previousExerciseId: UUID?
    var previousSelectedSetId: UUID?
}

struct LoggedWorkout: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    /// Routine (or plan) the workout started from; the default title on Finish.
    var routineTitle: String?
    var startedAt: Date
    /// Unit the weights are typed in (Settings → lb/kg when the workout started).
    var lbs: Bool
    var exercises: [LoggedExercise] = []
    /// Live screen cursor: the exercise shown and the set the bottom panel edits (nil = first open set).
    var currentExerciseId: UUID? = nil
    var selectedSetId: UUID? = nil
    /// Rest timer, persisted so it survives a relaunch.
    var rest: LoggedRest? = nil
    /// Newest last; capped.
    var undoStack: [LoggedUndo]? = nil
}

/// A finished workout Hevy didn't accept yet (offline, bad key...). Kept on disk with a Retry button.
struct PendingHevyWorkout: Codable, Identifiable, Equatable, Sendable {
    var id: UUID { workout.id }
    var workout: LoggedWorkout
    var title: String
    var description: String
    var endedAt: Date
    var lastError: String?
    /// Upload tries so far. After the first one Hevy may already have the workout (app killed mid-request),
    /// so later tries check Hevy's recent workouts first: saved once, never twice.
    var attempts: Int? = nil
    /// "Save without counting": once Hevy returns the id it goes into `UncountedWorkouts`.
    var uncounted: Bool? = nil
}

// MARK: - Pure math (unit-tested)

enum WorkoutLogMath {
    static let kgToLb = 2.20462

    /// "62,5" or "62.5" → 62.5. Empty or junk → nil.
    static func number(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !t.isEmpty, let v = Double(t), v.isFinite, v >= 0 else { return nil }
        return v
    }

    static func reps(_ text: String) -> Int? {
        guard let v = number(text) else { return nil }
        return Int(v.rounded())
    }

    /// Typed weight → kg (2 decimals) for Hevy.
    static func kg(_ text: String, lbs: Bool) -> Double? {
        guard let v = number(text) else { return nil }
        let kg = lbs ? v / kgToLb : v
        return (kg * 100).rounded() / 100
    }

    /// kg → the text shown in the workout's unit, without float noise (nearest 0.5 lb / 0.25 kg).
    static func displayText(kg: Double, lbs: Bool) -> String {
        let v = lbs ? kg * kgToLb : kg
        let step = lbs ? 0.5 : 0.25
        let clean = (v / step).rounded() * step
        if clean.rounded() == clean { return String(Int(clean)) }
        let s = String(format: "%.2f", clean)
        return s.hasSuffix("0") ? String(s.dropLast()) : s
    }

    // MARK: Totals

    /// Volume of checked sets in the workout's unit (weight × reps, warm-ups included, as a live counter shows).
    static func volume(_ w: LoggedWorkout) -> Double {
        w.exercises.reduce(0) { total, e in
            total + e.sets.filter(\.done).reduce(0) { $0 + (number($1.weightText) ?? 0) * Double(reps($1.repsText) ?? 0) }
        }
    }

    static func doneSets(_ w: LoggedWorkout) -> Int { w.exercises.reduce(0) { $0 + $1.sets.filter(\.done).count } }
    static func totalSets(_ w: LoggedWorkout) -> Int { w.exercises.reduce(0) { $0 + $1.sets.count } }

    /// SET column labels: warm-ups "W", drop sets "D", failure "F", others numbered (warm-ups don't count).
    static func setLabels(_ sets: [LoggedSet]) -> [String] {
        var n = 0
        return sets.map { s in
            if s.kind != .warmup { n += 1 }
            return s.kind.letter ?? String(n)
        }
    }

    /// "Morning Workout" / "Afternoon Workout" / "Evening Workout" / "Night Workout" by start hour.
    static func defaultTitle(startedAt: Date, routine: String?, calendar: Calendar = .current) -> String {
        if let r = routine?.trimmingCharacters(in: .whitespaces), !r.isEmpty { return r }
        let h = calendar.component(.hour, from: startedAt)
        switch h {
        case 5..<12: return "Morning Workout"
        case 12..<17: return "Afternoon Workout"
        case 17..<22: return "Evening Workout"
        default: return "Night Workout"
        }
    }

    /// "1:05:09" or "12:04".
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    // MARK: Previous values

    /// An exercise's sets from the newest Hevy workout before `before` that has it (template id, else title).
    static func previousSets(templateId: String?, title: String, in workouts: [HevyWorkout], before: Date = .distantFuture) -> [HevySet] {
        for w in workouts.filter({ $0.startTime < before }).sorted(by: { $0.startTime > $1.startTime }) {
            let sets = w.exercises.filter { e in
                if let a = templateId, let b = e.exerciseTemplateId { return a == b }
                return e.title.caseInsensitiveCompare(title) == .orderedSame
            }.flatMap(\.sets)
            if !sets.isEmpty { return sets }
        }
        return []
    }

    /// The previous set for row `index`: warm-ups pair with last time's warm-ups, other sets with last
    /// time's working sets, in order (2nd working set ↔ 2nd working set).
    static func previous(for sets: [LoggedSet], index: Int, history: [HevySet]) -> HevySet? {
        guard sets.indices.contains(index) else { return nil }
        let warm = sets[index].kind == .warmup
        let position = sets[..<index].filter { ($0.kind == .warmup) == warm }.count
        let pool = history.filter { ($0.type == "warmup") == warm }
        return pool.indices.contains(position) ? pool[position] : nil
    }

    /// "135 × 8" in the workout's unit; "8 reps" without weight; "-" when nothing usable.
    static func previousText(_ s: HevySet?, lbs: Bool) -> String {
        guard let s, let r = s.reps else { return "-" }
        if let w = s.weightKg, w > 0 { return "\(displayText(kg: w, lbs: lbs)) × \(r)" }
        return "\(r) reps"
    }

    /// Checking a set with empty fields fills them from last time (or leaves them empty without history).
    static func filledFromPrevious(_ set: LoggedSet, previous: HevySet?, lbs: Bool) -> LoggedSet {
        var s = set
        if number(s.weightText) == nil, let w = previous?.weightKg, w > 0 { s.weightText = displayText(kg: w, lbs: lbs) }
        if reps(s.repsText) == nil, let r = previous?.reps { s.repsText = String(r) }
        return s
    }

    /// "+ Add set": a copy of the last set's type and values, not checked.
    static func nextSet(after sets: [LoggedSet]) -> LoggedSet {
        guard let last = sets.last else { return LoggedSet() }
        return LoggedSet(kind: last.kind == .warmup ? .warmup : .normal, weightText: last.weightText, repsText: last.repsText, done: false)
    }

    // MARK: PRs

    enum PRKind: String, Equatable, Sendable { case heaviest = "Heaviest weight", e1rm = "Best est. 1RM", reps = "Most reps" }

    struct PR: Equatable, Identifiable, Sendable {
        var id: String { exercise + kind.rawValue }
        let exercise: String
        let kind: PRKind
        /// kg for weight PRs, reps for `.reps`.
        let value: Double
    }

    /// A record has to beat the old one by more than this (kg). Typing in lb rounds to 0.01 kg, so re-logging
    /// last time's 225 lb (102.058 kg in Hevy) as 102.06 kg must not read as a new record.
    static let prToleranceKg = 0.05

    static func e1rm(kg: Double, reps: Int) -> Double {
        guard kg > 0, reps > 0 else { return 0 }
        return reps == 1 ? kg : kg * (1 + Double(min(reps, 15)) / 30)
    }

    /// Records beaten by this workout's checked working sets vs every earlier Hevy workout with the same
    /// exercise. Exercises with no history get none (a first time isn't a record).
    static func prs(_ w: LoggedWorkout, history workouts: [HevyWorkout]) -> [PR] {
        w.exercises.flatMap { e -> [PR] in
            let now = e.sets.filter { $0.done && $0.kind != .warmup }.compactMap { s -> (kg: Double, reps: Int)? in
                guard let r = reps(s.repsText), r > 0 else { return nil }
                return (kg(s.weightText, lbs: w.lbs) ?? 0, r)
            }
            guard !now.isEmpty else { return [] }
            let past = workouts.filter { $0.startTime < w.startedAt }.flatMap { hw in
                hw.exercises.filter { x in
                    if let a = e.templateId, let b = x.exerciseTemplateId { return a == b }
                    return x.title.caseInsensitiveCompare(e.title) == .orderedSame
                }.flatMap(\.workingSets)
            }.compactMap { s -> (kg: Double, reps: Int)? in
                guard let r = s.reps, r > 0 else { return nil }
                return (s.weightKg ?? 0, r)
            }
            guard !past.isEmpty else { return [] }
            var out: [PR] = []
            let bestKg = now.map { $0.kg }.max() ?? 0, pastKg = past.map { $0.kg }.max() ?? 0
            if bestKg > 0 {
                if bestKg > pastKg + prToleranceKg { out.append(PR(exercise: e.title, kind: .heaviest, value: bestKg)) }
                let best1 = now.map { e1rm(kg: $0.kg, reps: $0.reps) }.max() ?? 0
                let past1 = past.map { e1rm(kg: $0.kg, reps: $0.reps) }.max() ?? 0
                if best1 > past1 + prToleranceKg { out.append(PR(exercise: e.title, kind: .e1rm, value: best1)) }
            } else if pastKg == 0 {
                // Bodyweight: more reps in one set than ever.
                let bestReps = now.map { $0.reps }.max() ?? 0, pastReps = past.map { $0.reps }.max() ?? 0
                if bestReps > pastReps { out.append(PR(exercise: e.title, kind: .reps, value: Double(bestReps))) }
            }
            return out
        }
    }

    // MARK: Hevy body

    /// Checked sets as Hevy's write API takes them (unchecked sets aren't logged).
    static func hevySets(_ e: LoggedExercise, lbs: Bool) -> [[String: Any]] {
        e.sets.filter(\.done).map { s in
            let raw: [String: Any] = [
                "type": s.kind.hevyType,
                "weight_kg": kg(s.weightText, lbs: lbs).map { $0 as Any } ?? NSNull(),
                "reps": reps(s.repsText).map { $0 as Any } ?? NSNull(),
                "duration_seconds": s.durationSeconds.map { $0 as Any } ?? NSNull(),
                "distance_meters": s.distanceMeters.map { $0 as Any } ?? NSNull(),
            ]
            return HevyWriter.setBody(raw, routine: false)
        }
    }

    /// Exercises with a template id and at least one checked set, in order.
    static func hevyExercises(_ w: LoggedWorkout) -> [[String: Any]] {
        w.exercises.compactMap { e in
            guard let id = e.templateId, !id.isEmpty else { return nil }
            let sets = hevySets(e, lbs: w.lbs)
            guard !sets.isEmpty else { return nil }
            let notes = e.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw: [String: Any] = ["exercise_template_id": id, "notes": notes.isEmpty ? NSNull() as Any : notes as Any, "sets": sets]
            return HevyWriter.exerciseBody(raw, routine: false)
        }
    }

    /// Checked exercises Hevy can't take (no library match), so the finish screen can say so.
    static func unsendable(_ w: LoggedWorkout) -> [String] {
        w.exercises.filter { ($0.templateId ?? "").isEmpty && $0.sets.contains(where: \.done) }.map(\.title)
    }

    static func hevyTime(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }

    static func hevyBody(_ w: LoggedWorkout, title: String, description: String, endedAt: Date) -> [String: Any] {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let d = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return HevyWriter.workoutCreateBody(title: t.isEmpty ? defaultTitle(startedAt: w.startedAt, routine: w.routineTitle) : t,
                                            description: d.isEmpty ? nil : d,
                                            startTime: hevyTime(w.startedAt), endTime: hevyTime(max(endedAt, w.startedAt)),
                                            isPrivate: false, exercises: hevyExercises(w))
    }

    // MARK: Starting points

    /// A workout from a Hevy routine (`GET /routines` JSON): its exercises, set types, weights, reps and rest.
    static func fromRoutine(_ r: [String: Any], lbs: Bool, now: Date = Date()) -> LoggedWorkout {
        let list = (r["exercises"] as? [[String: Any]]) ?? []
        let exercises = list.sorted { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }.map { e -> LoggedExercise in
            let sets = ((e["sets"] as? [[String: Any]]) ?? []).map { s -> LoggedSet in
                let kg = (s["weight_kg"] as? Double) ?? (s["weight_kg"] as? Int).map(Double.init)
                var reps = s["reps"] as? Int
                if reps == nil, let range = s["rep_range"] as? [String: Any] { reps = (range["end"] as? Int) ?? (range["start"] as? Int) }
                return LoggedSet(kind: LoggedSetKind(hevyType: s["type"] as? String),
                                 weightText: kg.flatMap { $0 > 0 ? displayText(kg: $0, lbs: lbs) : nil } ?? "",
                                 repsText: reps.map(String.init) ?? "")
            }
            return LoggedExercise(templateId: e["exercise_template_id"] as? String,
                                  title: (e["title"] as? String) ?? "Exercise",
                                  notes: (e["notes"] as? String) ?? "",
                                  restSeconds: (e["rest_seconds"] as? Int) ?? 90,
                                  sets: sets.isEmpty ? [LoggedSet()] : sets)
        }
        return LoggedWorkout(routineTitle: r["title"] as? String, startedAt: now, lbs: lbs, exercises: exercises)
    }

    /// A workout from the next-session targets (`AutoProgression.Plan`, weights already in display units).
    static func fromPlan(_ plan: AutoProgression.Plan, lbs: Bool, templates: [HevyExerciseTemplate], now: Date = Date()) -> LoggedWorkout {
        let exercises = plan.items.map { item -> LoggedExercise in
            let s = item.suggestion
            let set = LoggedSet(weightText: s.weight.map { Progression.format($0) } ?? "", repsText: String(s.reps))
            return LoggedExercise(templateId: item.templateId ?? HevyWriter.resolveTemplate(title: item.title, in: templates),
                                  title: item.title, sets: Array(repeating: set, count: max(1, s.sets)).map { var c = $0; c.id = UUID(); return c })
        }
        return LoggedWorkout(routineTitle: plan.workoutTitle, startedAt: now, lbs: lbs, exercises: exercises)
    }

    /// Template ids from your workouts, newest first (the library's "Recent").
    static func recentTemplateIds(_ workouts: [HevyWorkout], limit: Int = 30) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for w in workouts.sorted(by: { $0.startTime > $1.startTime }) {
            for e in w.exercises {
                guard let id = e.exerciseTemplateId, seen.insert(id).inserted else { continue }
                out.append(id)
                if out.count >= limit { return out }
            }
        }
        return out
    }
}
