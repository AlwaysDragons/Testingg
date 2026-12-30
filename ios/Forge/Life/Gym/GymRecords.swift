import Foundation

/// Records and session-to-session comparisons from Hevy history, shared by the live set rows, the Finish
/// screen, workout detail and lift detail. Same rules as `WorkoutLogMath.prs`: working sets only, a first
/// time is never a record, and a record has to beat the old one by more than `WorkoutLogMath.prToleranceKg`.
/// Pure and unit-tested (`Tests/ForgeTests/GymRecordsTests.swift`).
enum GymRecords {
    /// Same exercise: template id when both sides have one, else the title (case-insensitive).
    static func matches(_ e: HevyExercise, templateId: String?, title: String) -> Bool {
        if let a = templateId, let b = e.exerciseTemplateId { return a == b }
        return e.title.caseInsensitiveCompare(title) == .orderedSame
    }

    // MARK: Best so far

    /// The best working sets of one exercise before a date (kg and reps).
    struct Best: Equatable, Sendable {
        var heaviestKg = 0.0
        var e1rmKg = 0.0
        /// Most reps in one working set (the bodyweight record).
        var reps = 0
        /// At least one earlier working set with reps.
        var hasHistory = false
    }

    static func best(templateId: String?, title: String, in workouts: [HevyWorkout], before: Date, excluding id: String? = nil) -> Best {
        var b = Best()
        for w in workouts where w.startTime < before && w.id != id {
            for e in w.exercises where matches(e, templateId: templateId, title: title) {
                for s in e.workingSets {
                    guard let r = s.reps, r > 0 else { continue }
                    let kg = s.weightKg ?? 0
                    b.hasHistory = true
                    b.heaviestKg = max(b.heaviestKg, kg)
                    b.e1rmKg = max(b.e1rmKg, WorkoutLogMath.e1rm(kg: kg, reps: r))
                    b.reps = max(b.reps, r)
                }
            }
        }
        return b
    }

    /// Kinds of record one working set (kg, reps) beats. Weighted sets: heaviest and est. 1RM.
    /// Bodyweight sets (no weight now or before): most reps.
    static func kinds(kg: Double, reps: Int, best: Best) -> [WorkoutLogMath.PRKind] {
        guard best.hasHistory, reps > 0 else { return [] }
        let tol = WorkoutLogMath.prToleranceKg
        if kg > 0 {
            var out: [WorkoutLogMath.PRKind] = []
            if kg > best.heaviestKg + tol { out.append(.heaviest) }
            if WorkoutLogMath.e1rm(kg: kg, reps: reps) > best.e1rmKg + tol { out.append(.e1rm) }
            return out
        }
        return best.heaviestKg == 0 && reps > best.reps ? [.reps] : []
    }

    /// A checked working set in the live workout beats every earlier session: the trophy on its row.
    static func isRecord(_ s: LoggedSet, lbs: Bool, best: Best) -> Bool {
        guard s.done, s.kind != .warmup, let r = WorkoutLogMath.reps(s.repsText) else { return false }
        return !kinds(kg: WorkoutLogMath.kg(s.weightText, lbs: lbs) ?? 0, reps: r, best: best).isEmpty
    }

    // MARK: A saved workout

    /// Records a saved Hevy workout set, per exercise position, against the workouts before it.
    static func records(in workout: HevyWorkout, history: [HevyWorkout]) -> [Int: [WorkoutLogMath.PRKind]] {
        var out: [Int: [WorkoutLogMath.PRKind]] = [:]
        for (i, e) in workout.exercises.enumerated() {
            let b = best(templateId: e.exerciseTemplateId, title: e.title, in: history, before: workout.startTime, excluding: workout.id)
            var kinds = Set<WorkoutLogMath.PRKind>()
            for s in e.workingSets {
                guard let r = s.reps, r > 0 else { continue }
                kinds.formUnion(Self.kinds(kg: s.weightKg ?? 0, reps: r, best: b))
            }
            let ordered = [WorkoutLogMath.PRKind.heaviest, .e1rm, .reps].filter { kinds.contains($0) }
            if !ordered.isEmpty { out[i] = ordered }
        }
        return out
    }

    /// Best est. 1RM change vs the last earlier session of the same exercise, in percent (nil without one).
    static func e1rmChangePct(_ e: HevyExercise, before: Date, in workouts: [HevyWorkout], excluding id: String? = nil) -> Double? {
        guard let now = e.bestE1RM, now > 0 else { return nil }
        let earlier = workouts.filter { $0.startTime < before && $0.id != id }.sorted { $0.startTime > $1.startTime }
        for w in earlier {
            let prev = w.exercises.filter { matches($0, templateId: e.exerciseTemplateId, title: e.title) }.compactMap(\.bestE1RM).max()
            if let prev, prev > 0 { return (now - prev) / prev * 100 }
        }
        return nil
    }

    // MARK: Workout detail text

    /// Set labels: warm-ups "Warm-up", others "Set 1", "Set 2"... (warm-ups don't count).
    static func setLabels(_ sets: [HevySet]) -> [String] {
        var n = 0
        return sets.map { s in
            if s.type == "warmup" { return "Warm-up" }
            n += 1
            return "Set \(n)"
        }
    }

    /// "Records: Heaviest weight, Best est. 1RM · Est. 1RM +3% vs last time". Nil when there is nothing to say.
    static func exerciseFooter(kinds: [WorkoutLogMath.PRKind], change: Double?) -> String? {
        var parts: [String] = []
        if !kinds.isEmpty { parts.append("Records: " + kinds.map(\.rawValue).joined(separator: ", ")) }
        if let change, abs(change) >= 0.5 { parts.append(String(format: "Est. 1RM %+.0f%% vs last time", change)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Workout vs last time

    /// Working-set volume of the checked sets in kg (warm-ups left out, like Hevy's own totals).
    static func workingVolumeKg(_ w: LoggedWorkout) -> Double {
        w.exercises.reduce(0) { total, e in
            total + e.sets.filter { $0.done && $0.kind != .warmup }.reduce(0) {
                $0 + (WorkoutLogMath.kg($1.weightText, lbs: w.lbs) ?? 0) * Double(WorkoutLogMath.reps($1.repsText) ?? 0)
            }
        }
    }

    /// The newest earlier workout with the same title (case- and space-insensitive).
    static func previousSameWorkout(title: String, before: Date, in workouts: [HevyWorkout]) -> HevyWorkout? {
        let key = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        return workouts
            .filter { $0.startTime < before && $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }
            .max { $0.startTime < $1.startTime }
    }

    struct Comparison: Equatable, Sendable {
        let previousDate: Date
        /// Volume change in percent; nil when last time had no weighted volume.
        let volumePct: Double?
        let setsNow: Int
        let setsBefore: Int
    }

    /// This workout against the last one with the same title. Nil when there isn't one.
    static func comparison(_ w: LoggedWorkout, title: String, history: [HevyWorkout]) -> Comparison? {
        guard let prev = previousSameWorkout(title: title, before: w.startedAt, in: history) else { return nil }
        let before = prev.tonnageKg, now = workingVolumeKg(w)
        let sets = w.exercises.reduce(0) { $0 + $1.sets.filter { $0.done && $0.kind != .warmup }.count }
        return Comparison(previousDate: prev.startTime,
                          volumePct: before > 0 && now > 0 ? (now - before) / before * 100 : nil,
                          setsNow: sets, setsBefore: prev.workingSetCount)
    }

    /// "Volume +8% vs last time (Dec 12)" / "Same volume as last time (Dec 12)". Nil without a volume change to show.
    static func comparisonLine(_ c: Comparison) -> String? {
        guard let pct = c.volumePct else { return nil }
        let date = c.previousDate.formatted(.dateTime.month(.abbreviated).day())
        if abs(pct) < 0.5 { return "Same volume as last time (\(date))" }
        return String(format: "Volume %+.0f%% vs last time", pct) + " (\(date))"
    }

    // MARK: One lift, all time

    struct SetRecord: Equatable, Sendable {
        let date: Date
        let weightKg: Double
        let reps: Int
    }

    /// All-time bests of one lift. Ties keep the first time it was done.
    struct LiftBests: Equatable, Sendable {
        var heaviest: SetRecord?
        var bestE1rm: SetRecord?
        var e1rmKg = 0.0
        var mostReps: SetRecord?
        var bestVolumeKg = 0.0
        var bestVolumeDate: Date?
        var sessions = 0
    }

    static func liftBests(title: String, templateId: String? = nil, in workouts: [HevyWorkout]) -> LiftBests {
        var b = LiftBests()
        for w in workouts.sorted(by: { $0.startTime < $1.startTime }) {
            let exercises = w.exercises.filter { matches($0, templateId: templateId, title: title) }
            guard !exercises.isEmpty else { continue }
            var volume = 0.0, any = false
            for e in exercises {
                for s in e.workingSets {
                    guard let r = s.reps, r > 0 else { continue }
                    any = true
                    let kg = s.weightKg ?? 0
                    volume += kg * Double(r)
                    let rec = SetRecord(date: w.startTime, weightKg: kg, reps: r)
                    if kg > 0, kg > (b.heaviest?.weightKg ?? 0) { b.heaviest = rec }
                    let e1 = WorkoutLogMath.e1rm(kg: kg, reps: r)
                    if e1 > b.e1rmKg { b.e1rmKg = e1; b.bestE1rm = rec }
                    if r > (b.mostReps?.reps ?? 0) { b.mostReps = rec }
                }
            }
            if any { b.sessions += 1 }
            if volume > b.bestVolumeKg { b.bestVolumeKg = volume; b.bestVolumeDate = w.startTime }
        }
        return b
    }
}

/// The lift chart's range: the last month, quarter, year, or everything.
enum LiftChartRange: String, CaseIterable, Identifiable, Sendable {
    case month = "30D", quarter = "90D", year = "1Y", all = "All"
    var id: String { rawValue }

    /// Points inside the range. "All" keeps every point.
    func filter<T>(_ items: [T], date: (T) -> Date, now: Date = Date()) -> [T] {
        let days: Int
        switch self {
        case .month: days = 30
        case .quarter: days = 90
        case .year: days = 365
        case .all: return items
        }
        let start = now.addingTimeInterval(-Double(days) * 86_400)
        return items.filter { date($0) >= start }
    }
}
