import Foundation

/// Routine auto-update: brings a saved Hevy routine (Push, Pull…) up to date with your recent workouts.
/// Pure: no UI, no network, no stored state; every input is passed in, so it's unit-tested.
///
/// What it changes, and only this: each working set's `weight_kg` and `reps`, and the exercise's
/// `rest_seconds`. Exercises, their order, superset ids, notes, set count and set types, rep ranges,
/// distances and durations stay exactly as they are (`sameStructure` checks it before anything is sent).
///
/// - Weight and reps come from the one shared rule (`AutoProgression.suggest` → `ProgressionRule.decide`),
///   fed the same counted history as Gym Today's "Next workout", so both screens agree. Warm-up and drop
///   sets are left alone; sets at the routine's top weight get the new weight and reps; lighter working
///   sets (back-offs) move by the same amount. A set with a rep range keeps its range.
/// - No session of an exercise in the last `recentDays` days → that exercise is left as it is.
/// - Rest moves only on evidence: the time you actually took between sets in workouts logged in Forge
///   (`RestSample`), at least 3 gaps over 2 sessions. It moves toward that in 15 s steps, at most 30 s
///   per update, and stays within sensible bounds (big compound lifts 120–180 s, accessories 60–90 s;
///   a rest you set outside them is never pushed further out). No evidence → rest unchanged.
enum RoutineTune {
    /// An exercise with no session this recent is left unchanged.
    static let recentDays = 56
    /// Most a rest timer moves in one update, and the smallest move worth making.
    static let restStepLimit = 30
    static let minRestChange = 15
    /// Gaps used for rest evidence: at least this many, over at least this many sessions (newest 4 only).
    static let minRestSamples = 3
    static let minRestSessions = 2
    static let restSessionsUsed = 4

    // MARK: Lift kind and rest bounds

    enum Lift: Equatable, Sendable { case compound, accessory }

    struct RestBounds: Equatable, Sendable {
        let lo: Int
        let hi: Int
    }

    static func bounds(_ lift: Lift) -> RestBounds {
        lift == .compound ? RestBounds(lo: 120, hi: 180) : RestBounds(lo: 60, hi: 90)
    }

    private static let compoundWords = [
        "squat", "deadlift", "bench press", "overhead press", "military press", "shoulder press", "push press",
        "barbell row", "bent over row", "pendlay", "t bar row", "t-bar row", "pull up", "pull-up", "chin up", "chin-up",
        "dip", "leg press", "hip thrust", "romanian", "rdl", "clean", "snatch", "good morning", "hack",
    ]

    /// Big multi-joint lifts get longer rest; everything else counts as an accessory.
    static func lift(title: String) -> Lift {
        let s = title.lowercased()
        return compoundWords.contains { s.contains($0) } ? .compound : .accessory
    }

    // MARK: Rest evidence

    /// One measured rest: seconds between finishing a set and starting the next set of the same exercise.
    struct RestSample: Codable, Equatable, Hashable, Sendable {
        var templateId: String
        var date: Date
        var seconds: Int
    }

    /// One finished set of a workout logged in Forge, for measuring rest.
    struct DoneSet: Equatable, Sendable {
        let exercise: Int
        let templateId: String?
        let doneAt: Date
        let reps: Int?
        let timed: Bool
    }

    /// About 3 seconds a rep of work before a set is checked off (at least 10 s); not counted as rest.
    static func workSeconds(reps: Int?) -> Int { max(10, (reps ?? 0) * 3) }

    /// Rest between back-to-back sets of one exercise: the gap between check-offs minus the next set's work.
    /// Skipped: timed sets, gaps with another exercise's set in between (supersets, jumping around), and
    /// anything under 20 s or over 10 min (a forgotten check-off).
    static func restSamples(_ sets: [DoneSet]) -> [RestSample] {
        let ordered = sets.sorted { $0.doneAt < $1.doneAt }
        var out: [RestSample] = []
        for i in ordered.indices.dropFirst() {
            let a = ordered[i - 1], b = ordered[i]
            guard a.exercise == b.exercise, let id = b.templateId, !id.isEmpty, !a.timed, !b.timed else { continue }
            let gap = Int(b.doneAt.timeIntervalSince(a.doneAt).rounded())
            let rest = gap - workSeconds(reps: b.reps)
            guard (20...600).contains(rest) else { continue }
            out.append(RestSample(templateId: id, date: b.doneAt, seconds: rest))
        }
        return out
    }

    /// The new rest timer, or nil to leave it. Needs a timer that's on and enough recent evidence.
    static func restTarget(current: Int?, samples: [RestSample], lift: Lift, now: Date = Date(),
                           calendar: Calendar = .current) -> Int? {
        guard let current, current > 0 else { return nil }
        let recent = samples.filter { ProgressionRule.days(from: $0.date, to: now, calendar: calendar) <= recentDays }
        let days = Set(recent.map { calendar.startOfDay(for: $0.date) }).sorted(by: >).prefix(restSessionsUsed)
        let used = recent.filter { days.contains(calendar.startOfDay(for: $0.date)) }
        guard days.count >= minRestSessions, used.count >= minRestSamples else { return nil }
        let observed = Int((Double(median(used.map(\.seconds))) / 15).rounded()) * 15
        let b = bounds(lift)
        let lo = min(b.lo, current), hi = max(b.hi, current)
        let target = min(max(observed, lo), hi)
        let step = max(-restStepLimit, min(restStepLimit, target - current))
        guard abs(step) >= minRestChange else { return nil }
        return current + step
    }

    static func median(_ v: [Int]) -> Int {
        let s = v.sorted()
        guard !s.isEmpty else { return 0 }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    // MARK: Diff

    /// One set that changes.
    struct SetEdit: Equatable, Sendable {
        let index: Int
        let oldKg: Double?
        let newKg: Double?
        let oldReps: Int?
        let newReps: Int?
    }

    /// One exercise that changes.
    struct Change: Equatable, Identifiable, Sendable {
        /// Position in the routine + template id: stable between the preview and a fresh copy.
        var id: String { "\(position)-\(templateId)" }
        let position: Int
        let templateId: String
        let title: String
        let sets: [SetEdit]
        /// The top set before and after (kg; nil for bodyweight), and its reps.
        let fromKg: Double?
        let toKg: Double?
        let fromReps: Int?
        let toReps: Int?
        let fromRest: Int?
        /// Nil: rest stays.
        let toRest: Int?
        /// The rule's plain line ("hit 3×8 last time → +2.5 kg"), or the rest reason.
        let reason: String

        var weightChanged: Bool { sets.contains { !same($0.oldKg, $0.newKg) } }
        var repsChanged: Bool { sets.contains { $0.oldReps != $0.newReps } }
        var restChanged: Bool { toRest != nil && toRest != fromRest }
    }

    struct Diff: Equatable, Sendable {
        let routineId: String
        let title: String
        let changes: [Change]
        /// Exercises left as they are because there's no recent session of them.
        let noData: [String]
        var isEmpty: Bool { changes.isEmpty }
    }

    /// The changes for one routine (Hevy `GET /routines` JSON) from your counted workouts.
    /// `group` names an exercise's muscle group (template id, title); it picks the +5 / +10 lb step.
    static func diff(routine: [String: Any], workouts: [HevyWorkout], rest: [RestSample], lbs: Bool,
                     group: (String?, String) -> MuscleGroup = { MuscleGroup.guess(fromTitle: $1) },
                     now: Date = Date(), calendar: Calendar = .current) -> Diff {
        let list = (routine["exercises"] as? [[String: Any]]) ?? []
        var changes: [Change] = []
        var noData: [String] = []
        for (position, e) in list.enumerated() {
            let title = (e["title"] as? String)?.nilIfBlank ?? "Exercise"
            guard let tid = e["exercise_template_id"] as? String, !tid.isEmpty else { continue }
            let sets = (e["sets"] as? [[String: Any]]) ?? []
            let history = Progression.sessions(title: title, templateId: tid, in: workouts)
            let newest = history.map(\.date).max()
            let recent = newest.map { ProgressionRule.days(from: $0, to: now, calendar: calendar) <= recentDays } ?? false
            guard recent else { noData.append(title); continue }

            var edits: [SetEdit] = []
            var reason = ""
            let region = Progression.region(title: title, group: group(tid, title))
            if let s = AutoProgression.suggest(sessions: history, lbs: lbs, region: region, now: now, calendar: calendar) {
                edits = setEdits(sets, suggestion: s, lbs: lbs)
                reason = s.reason
            }
            let currentRest = int(e["rest_seconds"])
            let restSamples = rest.filter { $0.templateId == tid }
            let newRest = restTarget(current: currentRest, samples: restSamples, lift: lift(title: title), now: now, calendar: calendar)
            if let r = newRest, let c = currentRest {
                let line = "you've been resting about \(median(restSamples.map(\.seconds))) s → rest \(c) → \(r) s"
                reason = reason.isEmpty ? line : reason + "; " + line
            }
            guard !edits.isEmpty || newRest != nil else { continue }
            let top = topSetIndex(sets)
            let topEdit = edits.first { $0.index == top } ?? edits.first
            let topSet = top.map { sets[$0] }
            changes.append(Change(position: position, templateId: tid, title: title, sets: edits,
                                  fromKg: topEdit?.oldKg ?? topSet.flatMap { num($0["weight_kg"]) },
                                  toKg: topEdit?.newKg ?? topSet.flatMap { num($0["weight_kg"]) },
                                  fromReps: topEdit?.oldReps ?? topSet.flatMap { int($0["reps"]) },
                                  toReps: topEdit?.newReps ?? topSet.flatMap { int($0["reps"]) },
                                  fromRest: currentRest, toRest: newRest, reason: reason))
        }
        return Diff(routineId: (routine["id"] as? String) ?? "", title: (routine["title"] as? String)?.nilIfBlank ?? "Routine",
                    changes: changes, noData: noData)
    }

    /// Warm-ups and drop sets aren't working sets here (Hevy type nil counts as normal).
    static func isWorking(_ s: [String: Any]) -> Bool {
        let t = ((s["type"] as? String) ?? "normal").lowercased()
        return t == "normal" || t == "failure"
    }

    /// The first working set at the routine's top weight (or the first working set when none has a weight).
    static func topSetIndex(_ sets: [[String: Any]]) -> Int? {
        let working = sets.indices.filter { isWorking(sets[$0]) }
        let top = working.compactMap { num(sets[$0]["weight_kg"]) }.filter { $0 > 0 }.max()
        guard let top else { return working.first }
        return working.first { num(sets[$0]["weight_kg"]).map { abs($0 - top) < 0.01 } ?? false }
    }

    /// The sets that change for one suggestion. Only sets whose weight or reps really move are returned.
    static func setEdits(_ sets: [[String: Any]], suggestion s: AutoProgression.Suggestion, lbs: Bool) -> [SetEdit] {
        let working = sets.indices.filter { isWorking(sets[$0]) }
        guard !working.isEmpty else { return [] }
        let weights = working.compactMap { num(sets[$0]["weight_kg"]) }.filter { $0 > 0 }
        let top = weights.max()
        let newKg = s.weight.map { AutoProgression.kg($0, lbs: lbs) }
        // Bodyweight suggestion on a routine that has weights: the weighted plan wins; nothing to say.
        if newKg == nil && top != nil { return [] }
        var out: [SetEdit] = []
        for j in working {
            let set = sets[j]
            let oldKg = num(set["weight_kg"])
            let oldReps = int(set["reps"])
            let isTop: Bool
            if let top { isTop = oldKg.map { abs($0 - top) < 0.01 } ?? false } else { isTop = true }
            var kg = oldKg
            if let n = newKg {
                if isTop { kg = n } else if let o = oldKg, o > 0, let t = top { kg = max(0, ((o + n - t) * 100).rounded() / 100) }
            }
            var reps = oldReps
            let hasRange = set["rep_range"] is [String: Any]
            if isTop && !hasRange { reps = s.reps }
            if !same(kg, oldKg) || reps != oldReps {
                out.append(SetEdit(index: j, oldKg: oldKg, newKg: kg, oldReps: oldReps, newReps: reps))
            }
        }
        return out
    }

    // MARK: Applying

    enum TuneError: LocalizedError, Equatable {
        /// The routine changed in Hevy since the preview (an exercise moved or went away).
        case changedInHevy
        /// The update would have touched more than weight, reps and rest: nothing is sent.
        case structureChanged
        case badSnapshot

        var errorDescription: String? {
            switch self {
            case .changedInHevy: return "This routine changed in Hevy. Open the preview again."
            case .structureChanged: return "Nothing was changed: the update would have touched more than weights, reps and rest."
            case .badSnapshot: return "The saved copy of this routine couldn't be read, so nothing was changed."
            }
        }
    }

    /// The PUT body: the routine as Hevy has it, with only the included changes' weights, reps and rest.
    /// Throws (nothing sent) when the routine no longer matches or anything else would change.
    static func updateBody(routine: [String: Any], diff: Diff, excluding: Set<String> = []) throws -> [String: Any] {
        var list = (routine["exercises"] as? [[String: Any]]) ?? []
        for c in diff.changes where !excluding.contains(c.id) {
            guard list.indices.contains(c.position), (list[c.position]["exercise_template_id"] as? String) == c.templateId else {
                throw TuneError.changedInHevy
            }
            var e = list[c.position]
            var sets = (e["sets"] as? [[String: Any]]) ?? []
            for edit in c.sets {
                guard sets.indices.contains(edit.index) else { throw TuneError.changedInHevy }
                var s = sets[edit.index]
                if !same(edit.newKg, edit.oldKg), let kg = edit.newKg { s["weight_kg"] = kg }
                if edit.newReps != edit.oldReps, let r = edit.newReps { s["reps"] = r }
                sets[edit.index] = s
            }
            e["sets"] = sets
            if c.restChanged, let r = c.toRest { e["rest_seconds"] = r }
            list[c.position] = e
        }
        var updated = routine
        updated["exercises"] = list
        let before = try HevyWriter.routineUpdateBody(existing: routine)
        let after = try HevyWriter.routineUpdateBody(existing: updated)
        guard sameStructure(before, after) else { throw TuneError.structureChanged }
        return after
    }

    /// The PUT body that puts a routine back exactly as the snapshot had it (Undo).
    static func restoreBody(snapshot: Data) throws -> [String: Any] {
        guard let r = (try? JSONSerialization.jsonObject(with: snapshot)) as? [String: Any] else { throw TuneError.badSnapshot }
        return try HevyWriter.routineUpdateBody(existing: r)
    }

    /// True when two routine PUT bodies differ in nothing but sets' weight / reps and exercises' rest:
    /// same title and notes, same exercises in the same order with the same superset ids and notes, and
    /// the same number of sets with the same types, rep ranges, distances and durations.
    static func sameStructure(_ a: [String: Any], _ b: [String: Any]) -> Bool {
        func shape(_ body: [String: Any]) -> [String] {
            let r = (body["routine"] as? [String: Any]) ?? [:]
            var out = ["title=\(text(r["title"]))", "notes=\(text(r["notes"]))"]
            for e in (r["exercises"] as? [[String: Any]]) ?? [] {
                out.append("ex=\(text(e["exercise_template_id"]))|ss=\(text(e["superset_id"]))|notes=\(text(e["notes"]))")
                for s in (e["sets"] as? [[String: Any]]) ?? [] {
                    out.append("set=\(text(s["type"]))|range=\(text(s["rep_range"]))|d=\(text(s["distance_meters"]))|t=\(text(s["duration_seconds"]))|m=\(text(s["custom_metric"]))")
                }
            }
            return out
        }
        return shape(a) == shape(b)
    }

    private static func text(_ v: Any?) -> String {
        guard let v, !(v is NSNull) else { return "null" }
        if let d = v as? [String: Any] { return d.keys.sorted().map { "\($0):\(text(d[$0]))" }.joined(separator: ",") }
        if let n = num(v) { return Progression.format(n) }
        return String(describing: v)
    }

    // MARK: Text

    /// "80 → 82.5 kg × 8" (or "× 10 → 11" for bodyweight); nil when weight and reps stay.
    static func setLine(_ c: Change, lbs: Bool) -> String? {
        guard c.weightChanged || c.repsChanged else { return nil }
        let unit = lbs ? "lb" : "kg"
        func w(_ kg: Double?) -> String { kg.map { Progression.format(Progression.clean(Progression.display($0, lbs: lbs), lbs: lbs)) } ?? "–" }
        let reps: String
        if let to = c.toReps, let from = c.fromReps, from != to, !c.weightChanged { reps = "× \(from) → \(to)" }
        else { reps = c.toReps.map { "× \($0)" } ?? "" }
        if c.weightChanged, c.toKg != nil {
            return "\(w(c.fromKg)) → \(w(c.toKg)) \(unit) \(reps)".trimmingCharacters(in: .whitespaces)
        }
        return reps.isEmpty ? nil : reps
    }

    /// "rest 120 → 150 s"; nil when rest stays.
    static func restLine(_ c: Change) -> String? {
        guard c.restChanged, let to = c.toRest else { return nil }
        return "rest \(c.fromRest ?? 0) → \(to) s"
    }

    /// "Bench Press (Barbell) 80 → 82.5 kg × 8, rest 120 → 150 s"
    static func line(_ c: Change, lbs: Bool) -> String {
        let parts = [setLine(c, lbs: lbs), restLine(c)].compactMap { $0 }
        return parts.isEmpty ? c.title : c.title + " " + parts.joined(separator: ", ")
    }

    /// "Updated Push: Bench Press (Barbell) 80 → 82.5 kg × 8; +2 more"
    static func summary(_ d: Diff, applied: [Change], lbs: Bool) -> String {
        guard let first = applied.first else { return "\(d.title) is already up to date with your recent workouts." }
        let more = applied.count > 1 ? "; +\(applied.count - 1) more" : ""
        return "Updated \(d.title): \(line(first, lbs: lbs))\(more)"
    }

    // MARK: Auto-run gates

    /// The daily run: on, at least one routine picked, Hevy just synced fine (not sample data, under 6 h old),
    /// and not already run today.
    static func isDue(enabled: Bool, selectedCount: Int, lastRun: Date?, syncOK: Bool, lastSync: Date?, demo: Bool,
                      now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard enabled, selectedCount > 0, syncOK, !demo, let lastSync, now.timeIntervalSince(lastSync) < 6 * 3600 else { return false }
        if let lastRun, calendar.isDate(lastRun, inSameDayAs: now) { return false }
        return true
    }

    /// Auto runs only after a new counted workout with one of the routine's exercises since the last update,
    /// so an edit you made in Hevy yourself isn't undone every morning. `since` nil: never updated yet.
    static func hasNewWorkout(routine: [String: Any], workouts: [HevyWorkout], since: Date?) -> Bool {
        let ids = Set(((routine["exercises"] as? [[String: Any]]) ?? []).compactMap { $0["exercise_template_id"] as? String })
        return workouts.contains { w in
            (since.map { w.startTime > $0 } ?? true) && w.exercises.contains { e in e.exerciseTemplateId.map(ids.contains) ?? false }
        }
    }

    /// Newest counted workout with one of the routine's exercises (the marker saved after an update).
    static func newestWorkout(routine: [String: Any], workouts: [HevyWorkout]) -> Date? {
        let ids = Set(((routine["exercises"] as? [[String: Any]]) ?? []).compactMap { $0["exercise_template_id"] as? String })
        return workouts.filter { w in w.exercises.contains { e in e.exerciseTemplateId.map(ids.contains) ?? false } }
            .map(\.startTime).max()
    }

    // MARK: JSON numbers

    /// Hevy numbers arrive as Int, Double or NSNumber.
    static func num(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        return nil
    }

    static func int(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let d = v as? Double, d.isFinite { return Int(d.rounded()) }
        if let n = v as? NSNumber { return n.intValue }
        return nil
    }

    static func same(_ a: Double?, _ b: Double?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return abs(x - y) < 0.01
        default: return false
        }
    }
}

// MARK: - Hevy access (mockable: tests never call the real Hevy API)

/// The three routine calls the auto-update needs.
protocol RoutineHevyAPI {
    func routines() async throws -> [[String: Any]]
    func routine(id: String) async throws -> [String: Any]
    func updateRoutine(id: String, body: [String: Any]) async throws
}

/// The real one: the same key, requests and errors as `HevyWriter` and the routine picker.
struct LiveRoutineAPI: RoutineHevyAPI {
    let apiKey: String

    func routines() async throws -> [[String: Any]] { try await HevyRoutineList.fetch(apiKey: apiKey) }
    func routine(id: String) async throws -> [String: Any] { try await HevyWriter(apiKey: apiKey).routine(id) }
    func updateRoutine(id: String, body: [String: Any]) async throws { try await HevyWriter(apiKey: apiKey).updateRoutine(id: id, body: body) }
}

/// Fetch → diff → snapshot → PUT, and Undo. No stored state of its own.
struct RoutineTuneRunner {
    let api: RoutineHevyAPI

    /// Ready to send: the diff, the changes you kept, the PUT body and the copy Undo puts back.
    struct Prepared {
        let routineId: String
        let fresh: [String: Any]
        let diff: RoutineTune.Diff
        /// The changes that will be sent (the diff minus the ones you left out).
        let applied: [RoutineTune.Change]
        let body: [String: Any]
        /// The routine exactly as Hevy had it before (JSON), for Undo.
        let snapshot: Data
    }

    /// Reads a fresh copy and works out the update. Nil when nothing would change.
    /// `groups`: template id → muscle group (the +5 / +10 lb step); missing ones are guessed from the title.
    func prepare(routineId: String, workouts: [HevyWorkout], rest: [RoutineTune.RestSample], lbs: Bool,
                 groups: [String: MuscleGroup] = [:], excluding: Set<String> = [], only: Set<String>? = nil,
                 now: Date = Date()) async throws -> Prepared? {
        let fresh = try await api.routine(id: routineId)
        let diff = RoutineTune.diff(routine: fresh, workouts: workouts, rest: rest, lbs: lbs,
                                    group: { id, title in id.flatMap { groups[$0] } ?? MuscleGroup.guess(fromTitle: title) }, now: now)
        // `only` (a previewed run): nothing you didn't see in the preview is sent.
        let applied = diff.changes.filter { !excluding.contains($0.id) && (only?.contains($0.id) ?? true) }
        guard !applied.isEmpty else { return nil }
        let skip = Set(diff.changes.map(\.id)).subtracting(applied.map(\.id))
        let body = try RoutineTune.updateBody(routine: fresh, diff: diff, excluding: skip)
        let snapshot = try JSONSerialization.data(withJSONObject: fresh)
        let id = (fresh["id"] as? String)?.nilIfBlank ?? routineId
        return Prepared(routineId: id, fresh: fresh, diff: diff, applied: applied, body: body, snapshot: snapshot)
    }

    /// The PUT. Save `p.snapshot` first, so Undo is possible even if the app dies mid-request.
    func send(_ p: Prepared) async throws {
        try await api.updateRoutine(id: p.routineId, body: p.body)
    }

    /// prepare → gate → beforeWrite(snapshot) → send, in one call (tests and simple callers).
    func apply(routineId: String, workouts: [HevyWorkout], rest: [RoutineTune.RestSample], lbs: Bool,
               groups: [String: MuscleGroup] = [:], excluding: Set<String> = [], only: Set<String>? = nil, now: Date = Date(),
               gate: ([String: Any]) -> Bool = { _ in true },
               beforeWrite: (Data) -> Void = { _ in }) async throws -> Prepared? {
        guard let p = try await prepare(routineId: routineId, workouts: workouts, rest: rest, lbs: lbs, groups: groups,
                                        excluding: excluding, only: only, now: now), gate(p.fresh) else { return nil }
        beforeWrite(p.snapshot)
        try await send(p)
        return p
    }

    /// Puts the routine back as the snapshot had it.
    func undo(routineId: String, snapshot: Data) async throws {
        try await api.updateRoutine(id: routineId, body: RoutineTune.restoreBody(snapshot: snapshot))
    }

    /// A routine by id, exact title (any case), or the only title containing the words ("push" → "Push A").
    static func resolve(_ ref: String, in routines: [[String: Any]]) -> [String: Any]? {
        let q = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        if let byId = routines.first(where: { ($0["id"] as? String) == q }) { return byId }
        let titled = routines.filter { (($0["title"] as? String) ?? "").caseInsensitiveCompare(q) == .orderedSame }
        if titled.count == 1 { return titled[0] }
        let nq = HevyWriter.normalizedTitle(q)
        let contains = routines.filter { HevyWriter.normalizedTitle(($0["title"] as? String) ?? "").contains(nq) }
        return contains.count == 1 ? contains[0] : nil
    }
}
