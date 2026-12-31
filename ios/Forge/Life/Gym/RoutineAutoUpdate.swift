import Foundation
import Observation

/// Gym → Routine auto-update: which Hevy routines Forge keeps up to date, the daily run, the quiet
/// "Updated Push: 3 changes · Undo" notes, and the copies Undo puts back. Off by default and opt-in per
/// routine. The rules live in `RoutineTune` (pure, tested); this only stores state and calls Hevy.
///
/// Saved on this phone only (UserDefaults + a file in Application Support), like the Hevy key it needs.
/// Never sends a notification: the note shows in Gym → Today until you dismiss it.
@MainActor
@Observable
final class RoutineAutoUpdate {
    static let shared = RoutineAutoUpdate()

    /// A routine as it was before an update, for Undo.
    struct Snapshot: Codable, Identifiable, Equatable {
        var id = UUID()
        var routineId: String
        var title: String
        var takenAt: Date
        /// The routine exactly as Hevy had it (JSON).
        var routine: Data
        /// One line per changed exercise ("Bench Press 80 → 82.5 kg × 8").
        var lines: [String]
        var auto: Bool
        var undone = false
    }

    private enum Keys {
        static let enabled = "gym.routineAuto.enabled"
        static let selected = "gym.routineAuto.selected"
        static let lastRun = "gym.routineAuto.lastRun"
        static let lastAttempt = "gym.routineAuto.lastAttempt"
        static let markers = "gym.routineAuto.markers"
        static let notes = "gym.routineAuto.notes"
        static let rest = "gym.routineAuto.rest"
    }

    /// The daily update. Off until you turn it on.
    var enabled: Bool { didSet { defaults.set(enabled, forKey: Keys.enabled) } }
    /// Routines it may change: id → title. Empty until you pick some.
    private(set) var selected: [String: String]
    private(set) var lastRun: Date?
    /// "Updated Push and Pull" / "Nothing to change" after the last run.
    private(set) var lastRunText: String?
    private(set) var snapshots: [Snapshot] = []
    /// Snapshot ids shown as notes in Gym → Today (newest first).
    private(set) var noteIds: [UUID]
    private(set) var isRunning = false
    var lastError: String?

    @ObservationIgnored private var markers: [String: Double]
    @ObservationIgnored private(set) var restSamples: [RoutineTune.RestSample]
    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored weak var model: AppModel?
    /// The Hevy calls (tests and previews swap this; tests never reach the real API).
    @ObservationIgnored var api: (String) -> RoutineHevyAPI = { LiveRoutineAPI(apiKey: $0) }
    private let defaults: UserDefaults
    private let fileURL: URL?

    static let snapshotLimit = 20
    static let restLimit = 600

    init(defaults: UserDefaults = .standard, fileURL: URL? = RoutineAutoUpdate.defaultFile) {
        self.defaults = defaults
        self.fileURL = fileURL
        enabled = defaults.object(forKey: Keys.enabled) as? Bool ?? false
        selected = (defaults.dictionary(forKey: Keys.selected) as? [String: String]) ?? [:]
        lastRun = defaults.object(forKey: Keys.lastRun) as? Date
        lastAttempt = defaults.object(forKey: Keys.lastAttempt) as? Date
        markers = (defaults.dictionary(forKey: Keys.markers) as? [String: Double]) ?? [:]
        noteIds = ((defaults.array(forKey: Keys.notes) as? [String]) ?? []).compactMap(UUID.init(uuidString:))
        restSamples = (defaults.data(forKey: Keys.rest)).flatMap { try? JSONDecoder().decode([RoutineTune.RestSample].self, from: $0) } ?? []
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let list = try? JSONDecoder().decode([Snapshot].self, from: data) {
            snapshots = list
        }
        noteIds = noteIds.filter { id in snapshots.contains { $0.id == id && !$0.undone } }
    }

    nonisolated static var defaultFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("routine-auto-update.json")
    }

    // MARK: Picking routines

    func isSelected(_ id: String) -> Bool { selected[id] != nil }

    func toggle(id: String, title: String) {
        var s = selected
        if s[id] != nil { s[id] = nil } else { s[id] = title }
        selected = s
        defaults.set(s, forKey: Keys.selected)
    }

    /// Keeps saved titles in step with Hevy (a routine renamed there).
    func refreshTitles(_ routines: [[String: Any]]) {
        var s = selected
        for r in routines {
            if let id = r["id"] as? String, s[id] != nil, let t = r["title"] as? String, !t.isEmpty { s[id] = t }
        }
        guard s != selected else { return }
        selected = s
        defaults.set(s, forKey: Keys.selected)
    }

    /// "Tomorrow, after Hevy syncs" etc. Nil when off.
    func nextRunText(now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard enabled else { return nil }
        guard !selected.isEmpty else { return "Pick a routine first" }
        if let lastRun, calendar.isDate(lastRun, inSameDayAs: now) { return "Tomorrow, after Hevy syncs" }
        return "Next time Hevy syncs"
    }

    var notes: [Snapshot] { noteIds.compactMap { id in snapshots.first { $0.id == id && !$0.undone } } }

    func dismissNote(_ id: UUID) {
        noteIds.removeAll { $0 == id }
        defaults.set(noteIds.map(\.uuidString), forKey: Keys.notes)
    }

    // MARK: Inputs

    /// Template id → muscle group from your Hevy library (picks the +5 / +10 lb step).
    private func groups(_ model: AppModel) -> [String: MuscleGroup] {
        var out: [String: MuscleGroup] = [:]
        for (id, t) in model.templates {
            if let p = t.primaryMuscleGroup, let g = MuscleGroup(rawValue: p) { out[id] = g }
        }
        return out
    }

    /// The preview for one routine (`GET /routines` JSON), from your counted workouts.
    func preview(_ routine: [String: Any], model: AppModel, now: Date = Date()) -> RoutineTune.Diff {
        let g = groups(model)
        return RoutineTune.diff(routine: routine, workouts: model.countedWorkouts, rest: restSamples, lbs: model.useLbs,
                                group: { id, title in id.flatMap { g[$0] } ?? MuscleGroup.guess(fromTitle: title) })
    }

    // MARK: Applying

    /// Updates one routine from a fresh copy (`excluding`: change ids you switched off). Nil: nothing to change.
    /// `since` (daily runs): only when a counted workout newer than that has one of the routine's exercises.
    @discardableResult
    func apply(routineId: String, excluding: Set<String> = [], only: Set<String>? = nil, auto: Bool = false, model: AppModel,
               onlyIfNewSince since: Date?? = nil) async throws -> Snapshot? {
        let key = model.hevyKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw HevyWriter.WriteError.missingKey }
        let workouts = model.countedWorkouts
        let lbs = model.useLbs
        let runner = RoutineTuneRunner(api: api(key))
        guard let p = try await runner.prepare(routineId: routineId, workouts: workouts, rest: restSamples, lbs: lbs,
                                               groups: groups(model), excluding: excluding, only: only) else { return nil }
        if let since, !RoutineTune.hasNewWorkout(routine: p.fresh, workouts: workouts, since: since) { return nil }
        // Saved before the PUT: if the app dies mid-request, Undo still has the old copy.
        let snap = Snapshot(routineId: p.routineId, title: p.diff.title, takenAt: Date(), routine: p.snapshot,
                            lines: p.applied.map { RoutineTune.line($0, lbs: lbs) }, auto: auto)
        store(snap)
        do {
            try await runner.send(p)
        } catch {
            remove(snap.id)
            throw error
        }
        if let newest = RoutineTune.newestWorkout(routine: p.fresh, workouts: workouts) { setMarker(p.routineId, newest) }
        if selected[p.routineId] != nil { refreshTitles([["id": p.routineId, "title": p.diff.title]]) }
        return snap
    }

    /// Puts the routine back as it was before that update.
    func undo(_ snap: Snapshot, model: AppModel) async throws {
        let key = model.hevyKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw HevyWriter.WriteError.missingKey }
        try await RoutineTuneRunner(api: api(key)).undo(routineId: snap.routineId, snapshot: snap.routine)
        var s = snap
        s.undone = true
        store(s)
        dismissNote(snap.id)
    }

    // MARK: Daily run

    /// Once a day after a good Hevy sync (`AppModel.refreshAll`), for the routines you picked. Each routine
    /// only when a new counted workout has one of its exercises since its last update.
    func runDailyIfDue(model: AppModel, syncOK: Bool, now: Date = Date()) async {
        self.model = model
        guard !isRunning,
              RoutineTune.isDue(enabled: enabled, selectedCount: selected.count, lastRun: lastRun, syncOK: syncOK,
                                lastSync: model.lastHevySync, demo: model.demoMode, now: now) else { return }
        // After a failed try, wait an hour (opening the app again shouldn't hammer Hevy).
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < 3600, lastError != nil { return }
        lastAttempt = now
        defaults.set(now, forKey: Keys.lastAttempt)
        isRunning = true
        defer { isRunning = false }
        var updated: [Snapshot] = []
        var failed = false
        for (id, _) in selected.sorted(by: { $0.value < $1.value }) {
            let since = markers[id].map { Date(timeIntervalSince1970: $0) }
            do {
                if let s = try await apply(routineId: id, auto: true, model: model, onlyIfNewSince: .some(since)) {
                    updated.append(s)
                }
            } catch HevyWriter.WriteError.notFound(_) {
                // Deleted in Hevy: stop trying it (pick it again once it's back).
                toggle(id: id, title: "")
            } catch {
                failed = true
                lastError = PlainError.message(error)
            }
        }
        guard !failed else { return }
        lastError = nil
        lastRun = now
        defaults.set(now, forKey: Keys.lastRun)
        lastRunText = updated.isEmpty ? "Nothing to change" : "Updated " + updated.map(\.title).joined(separator: ", ")
        noteIds = updated.map(\.id) + noteIds.filter { id in !updated.contains { $0.id == id } }
        noteIds = Array(noteIds.prefix(3))
        defaults.set(noteIds.map(\.uuidString), forKey: Keys.notes)
    }

    // MARK: Assistant

    /// "Update my push routine from my last workouts": resolve by id or title, apply, and return the line for the
    /// chat plus Undo's PUT body (the routine as it was).
    func applyFromChat(ref: String, model: AppModel) async throws -> (message: String, routineId: String, undoBody: [String: Any]?) {
        let key = model.hevyKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw HevyWriter.WriteError.missingKey }
        let list = try await api(key).routines()
        guard let r = RoutineTuneRunner.resolve(ref, in: list), let id = r["id"] as? String else {
            throw HevyWriter.WriteError.notFound("the routine \"\(ref)\"")
        }
        let title = (r["title"] as? String) ?? ref
        guard let snap = try await apply(routineId: id, model: model) else {
            return ("\(title) is already up to date with your recent workouts.", id, nil)
        }
        let first = snap.lines.first ?? ""
        let more = snap.lines.count > 1 ? "; +\(snap.lines.count - 1) more" : ""
        return ("Updated \(snap.title): \(first)\(more)", id, try? RoutineTune.restoreBody(snapshot: snap.routine))
    }

    // MARK: Rest evidence

    /// Called when a workout logged in Forge is finished (and counts): the rest you took between sets.
    func recordRest(from w: LoggedWorkout) {
        let samples = RoutineTune.restSamples(Self.doneSets(w))
        guard !samples.isEmpty else { return }
        var all = restSamples + samples
        if all.count > Self.restLimit { all.removeFirst(all.count - Self.restLimit) }
        restSamples = all
        if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: Keys.rest) }
    }

    nonisolated static func doneSets(_ w: LoggedWorkout) -> [RoutineTune.DoneSet] {
        w.exercises.enumerated().flatMap { i, e in
            e.sets.compactMap { s -> RoutineTune.DoneSet? in
                guard s.done, s.kind != .warmup, let at = s.doneAt else { return nil }
                return RoutineTune.DoneSet(exercise: i, templateId: e.templateId, doneAt: at, reps: WorkoutLogMath.reps(s.repsText),
                                           timed: s.durationSeconds != nil || s.distanceMeters != nil)
            }
        }
    }

    // MARK: Storage

    private func setMarker(_ id: String, _ date: Date) {
        markers[id] = date.timeIntervalSince1970
        defaults.set(markers, forKey: Keys.markers)
    }

    private func remove(_ id: UUID) {
        snapshots.removeAll { $0.id == id }
        save()
    }

    private func store(_ s: Snapshot) {
        var list = snapshots
        if let i = list.firstIndex(where: { $0.id == s.id }) { list[i] = s } else { list.insert(s, at: 0) }
        if list.count > Self.snapshotLimit { list.removeLast(list.count - Self.snapshotLimit) }
        snapshots = list
        save()
    }

    private func save() {
        let list = snapshots
        guard let fileURL, let data = try? JSONEncoder().encode(list) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
