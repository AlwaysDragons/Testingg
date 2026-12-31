import Foundation

// MARK: - Exercise kinds

/// How a set is entered, from the Hevy template `type`: weight × reps, reps (bodyweight, optional added
/// weight), a duration (planks), or distance + duration (cardio).
enum LoggedExerciseMode: Equatable, Sendable {
    case weightReps, repsOnly, duration, distanceDuration

    init(hevyType: String?) {
        switch (hevyType ?? "").lowercased() {
        case "reps_only", "bodyweight_reps", "bodyweight_assisted_reps", "bodyweight_weighted": self = .repsOnly
        case "duration", "weight_duration", "floors_duration", "steps_duration": self = .duration
        case "distance_duration", "short_distance_weight": self = .distanceDuration
        default: self = .weightReps
        }
    }

    var showsReps: Bool { self == .weightReps || self == .repsOnly }
    var showsDuration: Bool { self == .duration || self == .distanceDuration }
    var showsDistance: Bool { self == .distanceDuration }
    /// Bodyweight shows weight as optional "added weight".
    var showsWeight: Bool { self == .weightReps || self == .repsOnly }
}

/// What the big button at the bottom of the live screen does.
enum LivePrimaryAction: Equatable, Sendable {
    /// Log the selected open set ("Log set 2").
    case log(setId: UUID, label: String)
    /// A finished set is selected for a correction; its values save as you change them ("Save set 2").
    case save(setId: UUID, label: String)
    /// The exercise is done: move on ("Next: Squat").
    case next(exerciseId: UUID, title: String)
    case finish
    case addExercise
}

/// What `logSet` did, so the session can give a haptic, start the timer and update the Live Activity.
struct LiveLogOutcome: Equatable, Sendable {
    let exerciseTitle: String
    let startedRest: LoggedRest?
    let exerciseComplete: Bool
}

// MARK: - Pure live-screen logic (unit-tested; WorkoutSession calls these)

enum LiveWorkoutEngine {
    static let undoLimit = 30

    // MARK: Cursor

    static func locate(_ w: LoggedWorkout, setId: UUID) -> (exercise: Int, set: Int)? {
        for (i, e) in w.exercises.enumerated() {
            if let j = e.sets.firstIndex(where: { $0.id == setId }) { return (i, j) }
        }
        return nil
    }

    /// The exercise on screen: the chosen one, else the one holding the selected set, else the first with an
    /// open set, else the last one.
    static func currentExerciseIndex(_ w: LoggedWorkout) -> Int? {
        if let id = w.currentExerciseId, let i = w.exercises.firstIndex(where: { $0.id == id }) { return i }
        if let sel = w.selectedSetId, let loc = locate(w, setId: sel) { return loc.exercise }
        if let i = w.exercises.firstIndex(where: { $0.sets.contains { !$0.done } }) { return i }
        return w.exercises.isEmpty ? nil : w.exercises.count - 1
    }

    static func currentExercise(_ w: LoggedWorkout) -> LoggedExercise? {
        currentExerciseIndex(w).map { w.exercises[$0] }
    }

    /// The set the bottom panel edits: the chosen one if it's in the current exercise, else its first open set.
    static func selectedSetId(_ w: LoggedWorkout) -> UUID? {
        guard let e = currentExercise(w) else { return nil }
        if let sel = w.selectedSetId, e.sets.contains(where: { $0.id == sel }) { return sel }
        return e.sets.first(where: { !$0.done })?.id
    }

    /// The next set to log: first open set of the current exercise, then of the ones after it, then before it.
    static func nextOpenSetId(_ w: LoggedWorkout) -> UUID? {
        guard let ci = currentExerciseIndex(w) else { return nil }
        let order = Array(w.exercises[ci...]) + Array(w.exercises[..<ci])
        for e in order {
            if let s = e.sets.first(where: { !$0.done }) { return s.id }
        }
        return nil
    }

    /// The exercise "Next:" goes to: the first after the current one with an open set, else one before it.
    static func nextExerciseWithOpenSets(_ w: LoggedWorkout) -> LoggedExercise? {
        guard let ci = currentExerciseIndex(w) else { return nil }
        let after = w.exercises[(ci + 1)...].first { $0.sets.contains { !$0.done } }
        return after ?? w.exercises[..<ci].first { $0.sets.contains { !$0.done } }
    }

    static func select(_ w: inout LoggedWorkout, setId: UUID) {
        guard let loc = locate(w, setId: setId) else { return }
        w.currentExerciseId = w.exercises[loc.exercise].id
        w.selectedSetId = setId
    }

    static func selectExercise(_ w: inout LoggedWorkout, id: UUID) {
        guard w.exercises.contains(where: { $0.id == id }) else { return }
        w.currentExerciseId = id
        w.selectedSetId = nil
    }

    /// ‹ / › : the exercise before or after the current one (no wrap).
    static func moveCurrent(_ w: inout LoggedWorkout, by offset: Int) {
        guard let ci = currentExerciseIndex(w) else { return }
        let j = ci + offset
        guard w.exercises.indices.contains(j) else { return }
        selectExercise(&w, id: w.exercises[j].id)
    }

    // MARK: Logging

    /// Marks the set done (no-op if it already is). Empty fields take the nearest earlier set's values.
    /// Starts the exercise's rest, remembers how to undo it and selects the next open set of the same exercise
    /// (none when the exercise is complete, so the button reads "Next: …").
    @discardableResult
    static func logSet(_ w: inout LoggedWorkout, setId: UUID, now: Date = Date()) -> LiveLogOutcome? {
        guard let loc = locate(w, setId: setId) else { return nil }
        let e = w.exercises[loc.exercise]
        let before = e.sets[loc.set]
        guard !before.done else { return nil }

        var s = filledFromEarlier(e.sets, index: loc.set)
        s.done = true
        s.doneAt = now
        w.exercises[loc.exercise].sets[loc.set] = s

        let undo = LoggedUndo(exerciseId: e.id, before: before, startedRest: nil, previousRest: w.rest,
                              previousExerciseId: w.currentExerciseId, previousSelectedSetId: w.selectedSetId)
        var started: LoggedRest?
        if e.restSeconds > 0 {
            started = LoggedRest(endsAt: now.addingTimeInterval(TimeInterval(e.restSeconds)), total: e.restSeconds, exercise: e.title)
            w.rest = started
        }
        var entry = undo
        entry.startedRest = started
        var stack = w.undoStack ?? []
        stack.append(entry)
        if stack.count > undoLimit { stack.removeFirst(stack.count - undoLimit) }
        w.undoStack = stack

        w.currentExerciseId = e.id
        let sets = w.exercises[loc.exercise].sets
        let nextOpen = sets[(loc.set + 1)...].first(where: { !$0.done }) ?? sets.first(where: { !$0.done })
        w.selectedSetId = nextOpen?.id
        return LiveLogOutcome(exerciseTitle: e.title, startedRest: started, exerciseComplete: nextOpen == nil)
    }

    /// Puts the last logged set back exactly as it was before "Log set", stops the rest that log started and
    /// selects that set again. Returns false when there is nothing to undo.
    @discardableResult
    static func undoLast(_ w: inout LoggedWorkout) -> Bool {
        guard var stack = w.undoStack, let u = stack.popLast() else { return false }
        w.undoStack = stack
        if let ei = w.exercises.firstIndex(where: { $0.id == u.exerciseId }),
           let si = w.exercises[ei].sets.firstIndex(where: { $0.id == u.before.id }) {
            w.exercises[ei].sets[si] = u.before
            w.currentExerciseId = u.exerciseId
            w.selectedSetId = u.before.id
        }
        if let started = u.startedRest, w.rest == started { w.rest = nil }
        return true
    }

    /// Unchecks a finished set (old check-box behavior). Doesn't touch the undo history.
    static func unlog(_ w: inout LoggedWorkout, setId: UUID) {
        guard let loc = locate(w, setId: setId) else { return }
        w.exercises[loc.exercise].sets[loc.set].done = false
    }

    /// ±15 s. Never below zero; reaching zero ends the rest.
    static func adjustRest(_ w: inout LoggedWorkout, by seconds: Int, now: Date = Date()) {
        guard var r = w.rest else { return }
        let newEnd = r.endsAt.addingTimeInterval(TimeInterval(seconds))
        guard newEnd > now else { w.rest = nil; return }
        r.endsAt = newEnd
        r.total = max(1, r.total + seconds)
        w.rest = r
    }

    /// "+ Add set": a copy of the last set (unchecked), selected.
    @discardableResult
    static func addSet(_ w: inout LoggedWorkout, exerciseId: UUID) -> UUID? {
        guard let i = w.exercises.firstIndex(where: { $0.id == exerciseId }) else { return nil }
        var s = WorkoutLogMath.nextSet(after: w.exercises[i].sets)
        if let last = w.exercises[i].sets.last {
            s.durationSeconds = last.durationSeconds
            s.distanceMeters = last.distanceMeters
        }
        w.exercises[i].sets.append(s)
        w.currentExerciseId = exerciseId
        w.selectedSetId = s.id
        return s.id
    }

    /// Removes a set. The selection moves off it (to the exercise's next open set) and its undo entries go,
    /// so "Undo" never targets a set that is gone (it used to pop that entry and change nothing visible).
    static func deleteSet(_ w: inout LoggedWorkout, exerciseId: UUID, setId: UUID) {
        guard let i = w.exercises.firstIndex(where: { $0.id == exerciseId }),
              let j = w.exercises[i].sets.firstIndex(where: { $0.id == setId }) else { return }
        w.exercises[i].sets.remove(at: j)
        if let stack = w.undoStack { w.undoStack = stack.filter { $0.before.id != setId } }
        if w.selectedSetId == setId {
            let sets = w.exercises[i].sets
            let next = sets[min(j, sets.count)...].first(where: { !$0.done }) ?? sets.first(where: { !$0.done })
            w.selectedSetId = next?.id
        }
    }

    /// Empty fields take the values of the nearest earlier set that has them.
    static func filledFromEarlier(_ sets: [LoggedSet], index: Int) -> LoggedSet {
        var s = sets[index]
        let earlier = sets[..<index].reversed()
        if WorkoutLogMath.number(s.weightText) == nil, let v = earlier.first(where: { WorkoutLogMath.number($0.weightText) != nil }) {
            s.weightText = v.weightText
        }
        if WorkoutLogMath.reps(s.repsText) == nil, let v = earlier.first(where: { WorkoutLogMath.reps($0.repsText) != nil }) {
            s.repsText = v.repsText
        }
        if s.durationSeconds == nil { s.durationSeconds = earlier.first(where: { $0.durationSeconds != nil })?.durationSeconds }
        if s.distanceMeters == nil { s.distanceMeters = earlier.first(where: { $0.distanceMeters != nil })?.distanceMeters }
        return s
    }

    /// Fills empty fields of the exercise's open sets from last time (history), else from the set before.
    /// Idempotent: typed or planned values are never replaced.
    static func prefill(_ e: inout LoggedExercise, history: [HevySet], lbs: Bool) {
        for i in e.sets.indices where !e.sets[i].done {
            let prev = WorkoutLogMath.previous(for: e.sets, index: i, history: history)
            var s = WorkoutLogMath.filledFromPrevious(e.sets[i], previous: prev, lbs: lbs)
            if s.durationSeconds == nil, let d = prev?.durationSeconds, d > 0 { s.durationSeconds = Int(d.rounded()) }
            if s.distanceMeters == nil, let m = prev?.distanceMeters, m > 0 { s.distanceMeters = m }
            e.sets[i] = s
            e.sets[i] = filledFromEarlier(e.sets, index: i)
        }
    }

    // MARK: The big button

    static func primaryAction(_ w: LoggedWorkout) -> LivePrimaryAction {
        guard let e = currentExercise(w) else { return w.exercises.isEmpty ? .addExercise : .finish }
        if let sel = selectedSetId(w), let i = e.sets.firstIndex(where: { $0.id == sel }) {
            let label = WorkoutLogMath.setLabels(e.sets)[i]
            return e.sets[i].done ? .save(setId: sel, label: label) : .log(setId: sel, label: label)
        }
        if let n = nextExerciseWithOpenSets(w) { return .next(exerciseId: n.id, title: n.title) }
        return .finish
    }

    static func primaryTitle(_ a: LivePrimaryAction) -> String {
        switch a {
        case .log(_, let label): return Int(label) != nil ? "Log set \(label)" : "Log \(setKindWord(label)) set"
        case .save(_, let label): return Int(label) != nil ? "Save set \(label)" : "Save \(setKindWord(label)) set"
        case .next(_, let title): return "Next: \(title)"
        case .finish: return "Finish workout"
        case .addExercise: return "Add exercise"
        }
    }

    private static func setKindWord(_ letter: String) -> String {
        switch letter {
        case "W": return "warm-up"
        case "D": return "drop"
        case "F": return "failure"
        default: return letter
        }
    }

    // MARK: Header and progress

    /// Fraction of each exercise's sets done, for the segmented bar.
    static func segments(_ w: LoggedWorkout) -> [Double] {
        w.exercises.map { e in
            e.sets.isEmpty ? 0 : Double(e.sets.filter(\.done).count) / Double(e.sets.count)
        }
    }

    /// "4 sets · 5,150 lb".
    static func summary(_ w: LoggedWorkout) -> String {
        "\(SiriSpeech.count(WorkoutLogMath.doneSets(w), "set")) · \(grouped(WorkoutLogMath.volume(w))) \(w.lbs ? "lb" : "kg")"
    }

    /// "5,150". Read on every live-screen redraw, so the formatter is made once.
    static func grouped(_ v: Double) -> String {
        guard v.isFinite else { return "0" }
        return groupedFormatter.string(from: NSNumber(value: v.rounded())) ?? String(Int(v.rounded()))
    }

    private static let groupedFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    /// "3 sets, 140 lb" for the Up next card.
    static func upNextText(_ e: LoggedExercise, lbs: Bool) -> String {
        let count = SiriSpeech.count(e.sets.count, "set")
        if let w = e.sets.compactMap({ WorkoutLogMath.number($0.weightText) }).first, w > 0 {
            return "\(count), \(number(w)) \(lbs ? "lb" : "kg")"
        }
        return count
    }

    // MARK: Steppers

    static func weightStep(lbs: Bool) -> Double { lbs ? 5 : 2.5 }
    static let durationStep = 15
    static func distanceStepMeters(lbs: Bool) -> Double { lbs ? 160.9344 : 100 }

    /// "140", "62.5", "0" — no float noise.
    static func number(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        if r.rounded() == r { return String(Int(r)) }
        var s = String(format: "%.2f", r)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }

    /// The typed text moved by `delta`, never below zero ("" counts as 0).
    static func stepped(_ text: String, by delta: Double) -> String {
        number(max(0, (WorkoutLogMath.number(text) ?? 0) + delta))
    }

    /// Distance in the workout's unit (mi or km) for display.
    static func distanceText(meters: Double?, lbs: Bool) -> String {
        guard let m = meters else { return "–" }
        return number(lbs ? m / 1609.344 : m / 1000)
    }

    static func meters(fromText text: String, lbs: Bool) -> Double? {
        WorkoutLogMath.number(text).map { lbs ? $0 * 1609.344 : $0 * 1000 }
    }

    /// "1:30" → 90, "90" → 90.
    static func seconds(fromText text: String) -> Int? {
        let parts = text.split(separator: ":").map { String($0) }
        if parts.count == 2, let m = Int(parts[0]), let s = Int(parts[1]), m >= 0, s >= 0 { return m * 60 + s }
        return WorkoutLogMath.reps(text)
    }

    // MARK: Row text and VoiceOver

    /// "140 × 10", "10 reps", "BW +25 × 10", "1:30", "1.2 mi · 12:00".
    static func valueText(_ s: LoggedSet, mode: LoggedExerciseMode, lbs: Bool) -> String {
        let w = WorkoutLogMath.number(s.weightText), r = WorkoutLogMath.reps(s.repsText)
        switch mode {
        case .weightReps:
            return "\(w.map(number) ?? "–") × \(r.map(String.init) ?? "–")"
        case .repsOnly:
            if let w, w > 0 { return "+\(number(w)) × \(r.map(String.init) ?? "–")" }
            return r.map { SiriSpeech.count($0, "rep") } ?? "– reps"
        case .duration:
            return s.durationSeconds.map { WorkoutLogMath.clock($0) } ?? "–:––"
        case .distanceDuration:
            return "\(distanceText(meters: s.distanceMeters, lbs: lbs)) \(lbs ? "mi" : "km") · \(s.durationSeconds.map { WorkoutLogMath.clock($0) } ?? "–:––")"
        }
    }

    /// "Last 140 × 12" (nil without history).
    static func lastText(_ h: HevySet?, mode: LoggedExerciseMode, lbs: Bool) -> String? {
        guard let h else { return nil }
        switch mode {
        case .weightReps, .repsOnly:
            let t = WorkoutLogMath.previousText(h, lbs: lbs)
            return t == "-" ? nil : t
        case .duration:
            return h.durationSeconds.map { WorkoutLogMath.clock(Int($0.rounded())) }
        case .distanceDuration:
            guard h.distanceMeters != nil || h.durationSeconds != nil else { return nil }
            return "\(distanceText(meters: h.distanceMeters, lbs: lbs)) \(lbs ? "mi" : "km") · \(h.durationSeconds.map { WorkoutLogMath.clock(Int($0.rounded())) } ?? "–")"
        }
    }

    /// "Set 2, 140 pounds, 10 reps, not done".
    static func accessibilityText(_ s: LoggedSet, label: String, mode: LoggedExerciseMode, lbs: Bool) -> String {
        var parts: [String] = []
        switch label {
        case "W": parts.append("Warm-up set")
        case "D": parts.append("Drop set")
        case "F": parts.append("Failure set")
        default: parts.append("Set \(label)")
        }
        let unit = lbs ? "pounds" : "kilograms"
        if mode.showsWeight, let w = WorkoutLogMath.number(s.weightText), w > 0 {
            parts.append(mode == .repsOnly ? "plus \(number(w)) \(unit)" : "\(number(w)) \(unit)")
        }
        if mode.showsReps, let r = WorkoutLogMath.reps(s.repsText) { parts.append(SiriSpeech.count(r, "rep")) }
        if mode.showsDistance, let m = s.distanceMeters { parts.append("\(distanceText(meters: m, lbs: lbs)) \(lbs ? "miles" : "kilometers")") }
        if mode.showsDuration, let d = s.durationSeconds {
            parts.append(d >= 60 ? "\(SiriSpeech.count(d / 60, "minute")) \(SiriSpeech.count(d % 60, "second"))" : SiriSpeech.count(d, "second"))
        }
        parts.append(s.done ? "done" : "not done")
        return parts.joined(separator: ", ")
    }

    // MARK: Starting from the recommended workout

    /// A workout from `GymPlan.recommended` (planned weights are kg; shown in the workout's unit).
    static func workout(from rec: RecommendedWorkout, lbs: Bool, now: Date = Date()) -> LoggedWorkout {
        let exercises = rec.exercises.map { item -> LoggedExercise in
            let sets = (0..<max(1, item.sets)).map { _ in
                LoggedSet(weightText: item.plannedWeightKg.flatMap { $0 > 0 ? WorkoutLogMath.displayText(kg: $0, lbs: lbs) : nil } ?? "",
                          repsText: item.plannedReps.map(String.init) ?? "")
            }
            return LoggedExercise(templateId: item.templateId, title: item.title, sets: sets)
        }
        return LoggedWorkout(routineTitle: rec.title, startedAt: now, lbs: lbs, exercises: exercises)
    }
}

// MARK: - Finish

enum WorkoutFinishMath {
    static let minimumSeconds: TimeInterval = 5 * 60
    static let minimumSets = 3

    /// Under 5 minutes or under 3 sets: ask whether it should count before saving.
    static func isTiny(_ w: LoggedWorkout, endedAt: Date) -> Bool {
        endedAt.timeIntervalSince(w.startedAt) < minimumSeconds || WorkoutLogMath.doneSets(w) < minimumSets
    }

    /// The title Hevy gets (what the dedupe check compares against).
    static func sentTitle(_ item: PendingHevyWorkout) -> String {
        let t = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? WorkoutLogMath.defaultTitle(startedAt: item.workout.startedAt, routine: item.workout.routineTitle) : t
    }

    /// The pending list after a workout is handed off: the item added (or replaced), before anything else happens.
    static func pendingAfterHandOff(_ pending: [PendingHevyWorkout], adding item: PendingHevyWorkout) -> [PendingHevyWorkout] {
        var out = pending
        if let i = out.firstIndex(where: { $0.id == item.id }) { out[i] = item } else { out.append(item) }
        return out
    }

    /// A finished workout leaves the pending list only once Hevy has it (or you deleted it), so "not pending" = done.
    static func isSaved(_ id: UUID, pending: [PendingHevyWorkout]) -> Bool {
        !pending.contains { $0.id == id }
    }
}

/// Exactly-once upload: before trying again, look for the workout in Hevy's recent list.
enum HevyUploadDedupe {
    /// The id of a Hevy workout with the same start time (to the second) and title, if any.
    static func matchingId(in remote: [[String: Any]], startedAt: Date, title: String) -> String? {
        let want = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for r in remote {
            guard let st = (r["start_time"] as? String).flatMap(LifeCoding.parse),
                  abs(st.timeIntervalSince(startedAt)) < 2 else { continue }
            let t = ((r["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.caseInsensitiveCompare(want) == .orderedSame else { continue }
            if let id = r["id"] as? String, !id.isEmpty { return id }
        }
        return nil
    }

    /// Your newest Hevy workouts (`GET /v1/workouts`, page 1), same key and request as `HevyWriter`.
    static func recent(apiKey: String, session: URLSession = .shared) async throws -> [[String: Any]] {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw HevyWriter.WriteError.missingKey }
        let req = HevyWriter.request("GET", "workouts", apiKey: key, query: ["page": "1", "pageSize": "10"])
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw HevyWriter.WriteError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw HevyWriter.WriteError.http(http.statusCode, HevyWriter.redacting(key, in: HevyWriter.errorText(data)))
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (json?["workouts"] as? [[String: Any]]) ?? []
    }
}
