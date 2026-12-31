import AudioToolbox
import Foundation
import Network
import Observation
import SwiftUI
import UIKit
import UserNotifications

/// The one in-progress workout: live screen, mini-bar, rest timer, saving to Hevy.
/// Saved to disk on every change (rest timer included), so a crash or relaunch brings it back.
/// Finishing writes the workout to the pending list FIRST, then clears it, then uploads: a force-quit mid-upload
/// never loses it. Pending workouts retry on launch, when the app comes back and when the network returns,
/// checking Hevy first so a workout is saved once.
@MainActor
@Observable
final class WorkoutSession {
    static let shared = WorkoutSession(folder: WorkoutSession.defaultFolder)

    /// The workout being logged (nil when none).
    var workout: LoggedWorkout? { didSet { if workout != oldValue { save() } } }
    /// Live screen shown full screen; false = minimized to the mini-bar.
    var isPresented = false
    /// Finished workouts Hevy didn't accept yet.
    private(set) var pending: [PendingHevyWorkout] = []

    // Rest timer (persisted inside the workout)
    var restEndsAt: Date? { workout?.rest?.endsAt }
    var restTotal: Int { workout?.rest?.total ?? 0 }
    var restExercise: String? { workout?.rest?.exercise }
    @ObservationIgnored private var restTask: Task<Void, Never>?

    private(set) var isSaving = false
    var saveError: String?

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var inFlight = Set<UUID>()
    @ObservationIgnored private weak var retryModel: AppModel?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?

    static let restNotificationId = "forge.workout.rest"
    /// False inside unit tests (no app bundle): notifications and Live Activities are skipped there.
    private static let isAppProcess = Bundle.main.bundleURL.pathExtension == "app"

    /// `folder` is where current.json and pending.json live (tests pass a temporary one).
    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        workout = Self.read(LoggedWorkout.self, folder.appendingPathComponent("current.json"))
        pending = Self.read([PendingHevyWorkout].self, folder.appendingPathComponent("pending.json")) ?? []
        // A rest that was running when the app was killed keeps counting; one that ended meanwhile is cleared.
        if let end = workout?.rest?.endsAt {
            if end > Date() { armRestEnd() } else { workout?.rest = nil }
        }
    }

    var isActive: Bool { workout != nil }

    // MARK: Start / discard

    /// Starts a workout (replaces nothing: call only when none is running) and opens the live screen.
    func start(_ w: LoggedWorkout) {
        guard workout == nil else { isPresented = true; return }
        workout = w
        isPresented = true
        if Self.isAppProcess {
            ForgeLiveActivity.startWorkout(title: WorkoutLogMath.defaultTitle(startedAt: w.startedAt, routine: w.routineTitle), startedAt: w.startedAt)
        }
        pushLiveActivity()
        // Rest-timer alerts while the app is in the background; asked here, in context.
        if Self.isAppProcess { Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) } }
        DS.Haptics.tap()
    }

    func startEmpty(lbs: Bool) { start(LoggedWorkout(startedAt: Date(), lbs: lbs)) }

    /// Starts the recommended workout (GymPlan) in the unit from Settings.
    func start(from rec: RecommendedWorkout) {
        start(from: rec, lbs: UserDefaults.standard.object(forKey: "useLbs") as? Bool ?? true)
    }

    func start(from rec: RecommendedWorkout, lbs: Bool) {
        start(LiveWorkoutEngine.workout(from: rec, lbs: lbs))
    }

    func discard() {
        skipRest()
        workout = nil
        isPresented = false
        if Self.isAppProcess { ForgeLiveActivity.endWorkout() }
    }

    // MARK: Editing

    func update(_ change: (inout LoggedWorkout) -> Void) {
        guard var w = workout else { return }
        change(&w)
        workout = w
    }

    func updateExercise(_ id: UUID, _ change: (inout LoggedExercise) -> Void) {
        update { w in
            guard let i = w.exercises.firstIndex(where: { $0.id == id }) else { return }
            change(&w.exercises[i])
        }
    }

    func updateSet(_ exerciseId: UUID, _ setId: UUID, _ change: (inout LoggedSet) -> Void) {
        updateExercise(exerciseId) { e in
            guard let j = e.sets.firstIndex(where: { $0.id == setId }) else { return }
            change(&e.sets[j])
        }
    }

    func addExercises(_ templates: [HevyExerciseTemplate], defaultRest: Int = 90) {
        update { w in
            w.exercises += templates.map {
                LoggedExercise(templateId: $0.id, title: $0.title, restSeconds: defaultRest, exerciseType: $0.type)
            }
        }
    }

    func replaceExercise(_ id: UUID, with t: HevyExerciseTemplate) {
        updateExercise(id) { e in
            e.templateId = t.id
            e.title = t.title
            e.exerciseType = t.type
            // Values typed for the old exercise don't carry over.
            e.sets = e.sets.map { LoggedSet(kind: $0.kind) }
        }
    }

    func removeExercise(_ id: UUID) {
        update { w in
            w.exercises.removeAll { $0.id == id }
            if w.currentExerciseId == id { w.currentExerciseId = nil; w.selectedSetId = nil }
            w.undoStack = w.undoStack?.filter { $0.exerciseId != id }
        }
        pushLiveActivity()
    }

    func moveExercise(_ id: UUID, by offset: Int) {
        update { w in
            guard let i = w.exercises.firstIndex(where: { $0.id == id }) else { return }
            let j = i + offset
            guard w.exercises.indices.contains(j) else { return }
            w.exercises.swapAt(i, j)
        }
    }

    /// Drag-to-reorder in the exercise list.
    func moveExercises(from source: IndexSet, to destination: Int) {
        update { $0.exercises.move(fromOffsets: source, toOffset: destination) }
    }

    func addSet(_ exerciseId: UUID) {
        update { LiveWorkoutEngine.addSet(&$0, exerciseId: exerciseId) }
        pushLiveActivity()
    }

    func deleteSet(_ exerciseId: UUID, _ setId: UUID) {
        update { LiveWorkoutEngine.deleteSet(&$0, exerciseId: exerciseId, setId: setId) }
        pushLiveActivity()
    }

    // MARK: Live screen cursor

    func select(setId: UUID) {
        update { LiveWorkoutEngine.select(&$0, setId: setId) }
        DS.Haptics.selection()
    }

    func selectExercise(_ id: UUID) {
        update { LiveWorkoutEngine.selectExercise(&$0, id: id) }
        pushLiveActivity()
    }

    func moveCurrentExercise(by offset: Int) {
        update { LiveWorkoutEngine.moveCurrent(&$0, by: offset) }
        DS.Haptics.selection()
        pushLiveActivity()
    }

    /// The next set to log (current exercise first). Used by the Live Activity buttons.
    var nextOpenSetId: UUID? { workout.flatMap(LiveWorkoutEngine.nextOpenSetId) }

    /// Fills the open sets of an exercise from last time, so steppers and one-tap logging start from real numbers.
    func prefill(_ exerciseId: UUID, history: [HevySet]) {
        guard let w = workout, let e = w.exercises.first(where: { $0.id == exerciseId }) else { return }
        var filled = e
        LiveWorkoutEngine.prefill(&filled, history: history, lbs: w.lbs)
        if filled != e { updateExercise(exerciseId) { $0 = filled } }
    }

    // MARK: Logging

    /// Logs a set (idempotent: no-op if it's already done), gives a haptic, starts the rest timer and selects
    /// the next open set.
    func logSet(id: UUID) {
        guard var w = workout, let outcome = LiveWorkoutEngine.logSet(&w, setId: id) else { return }
        workout = w
        DS.Haptics.success()
        if outcome.startedRest != nil { armRestEnd(); syncRestNotificationInBackground() }
        pushLiveActivity(exercise: outcome.exerciseTitle)
    }

    /// Logs a set, first filling empty fields from last time.
    func logSet(id: UUID, previous: HevySet?) {
        guard let w = workout, let loc = LiveWorkoutEngine.locate(w, setId: id) else { return }
        let e = w.exercises[loc.exercise]
        guard !e.sets[loc.set].done else { return }
        updateSet(e.id, id) { $0 = WorkoutLogMath.filledFromPrevious($0, previous: previous, lbs: w.lbs) }
        logSet(id: id)
    }

    /// Puts the last logged set back as it was and stops the rest timer that log started.
    func undoLast() {
        guard var w = workout, LiveWorkoutEngine.undoLast(&w) else { return }
        let hadRest = workout?.rest != nil
        workout = w
        if hadRest && w.rest == nil { stopRestTimer() }
        DS.Haptics.selection()
        pushLiveActivity()
    }

    var canUndo: Bool { !(workout?.undoStack ?? []).isEmpty }

    /// Check / uncheck a set (older check-box rows). Checking logs it; unchecking reopens it.
    func toggleSet(_ exerciseId: UUID, _ setId: UUID, previous: HevySet?) {
        guard let w = workout, let e = w.exercises.first(where: { $0.id == exerciseId }),
              let s = e.sets.first(where: { $0.id == setId }) else { return }
        if s.done {
            update { LiveWorkoutEngine.unlog(&$0, setId: setId) }
            DS.Haptics.selection()
            pushLiveActivity()
        } else {
            logSet(id: setId, previous: previous)
        }
    }

    // MARK: Rest timer

    func startRest(seconds: Int, exercise: String?) {
        update { $0.rest = LoggedRest(endsAt: Date().addingTimeInterval(TimeInterval(seconds)), total: seconds, exercise: exercise) }
        armRestEnd()
        syncRestNotificationInBackground()
        pushLiveActivity(exercise: exercise)
    }

    /// ±15 s buttons. Never below zero; reaching zero ends the rest.
    func adjustRest(by seconds: Int) {
        guard workout?.rest != nil else { return }
        update { LiveWorkoutEngine.adjustRest(&$0, by: seconds) }
        if workout?.rest == nil { stopRestTimer() } else { armRestEnd(); syncRestNotificationInBackground() }
        pushLiveActivity(exercise: restExercise)
        DS.Haptics.selection()
    }

    func skipRest() {
        let exercise = restExercise
        if workout?.rest != nil { update { $0.rest = nil } }
        stopRestTimer()
        if workout != nil { pushLiveActivity(exercise: exercise) }
    }

    private func stopRestTimer() {
        restTask?.cancel()
        restTask = nil
        cancelRestNotification()
    }

    private func armRestEnd() {
        restTask?.cancel()
        guard let end = restEndsAt else { return }
        restTask = Task { [weak self] in
            let wait = max(0, end.timeIntervalSinceNow)
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, let self, self.restEndsAt == end else { return }
            self.restFinished()
        }
    }

    private func restFinished() {
        let exercise = restExercise
        update { $0.rest = nil }
        restTask = nil
        DS.Haptics.warning()
        AudioServicesPlaySystemSound(1005)
        pushLiveActivity(exercise: exercise)
    }

    /// Called when the app goes to the background: a local notification when the rest ends.
    func scheduleRestNotification() {
        guard Self.isAppProcess, let end = restEndsAt, end.timeIntervalSinceNow > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = restExercise.map { "Next set: \($0)" } ?? "Time for your next set"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: end.timeIntervalSinceNow, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.restNotificationId, content: content, trigger: trigger), withCompletionHandler: nil)
    }

    /// Lock Screen buttons (log a set, +15 s) run while the app is in the background, where the in-app timer
    /// can't sound: move the "Rest over" alert to the new end (it was scheduled for the old one, or not at all).
    private func syncRestNotificationInBackground() {
        guard Self.isAppProcess, UIApplication.shared.applicationState == .background else { return }
        cancelRestNotification()
        scheduleRestNotification()
    }

    func cancelRestNotification() {
        guard Self.isAppProcess else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.restNotificationId])
    }

    /// Back in the foreground: drop the notification, catch a rest that ended meanwhile, retry pending saves.
    func didBecomeActive() {
        cancelRestNotification()
        if let end = restEndsAt {
            if end <= Date() {
                let exercise = restExercise
                update { $0.rest = nil }
                restTask?.cancel()
                restTask = nil
                // The Lock Screen / Dynamic Island still showed the finished rest until the next change.
                pushLiveActivity(exercise: exercise)
            } else if restTask == nil { armRestEnd() }
        }
        Task { await retryAllPending() }
    }

    private func pushLiveActivity(exercise: String? = nil) {
        guard Self.isAppProcess, let w = workout else { return }
        let current = exercise ?? LiveWorkoutEngine.currentExercise(w)?.title
        // Set text, "Set 2 of 3" and the next open set id feed the Lock Screen "Log set" button.
        ForgeLiveActivity.updateWorkout(from: w, restEndsAt: restEndsAt, exercise: current)
    }

    // MARK: Finish → Hevy

    /// Step 1 of finishing: the workout goes into pending.json BEFORE current.json is removed, so it survives
    /// a force-quit during the upload. Returns the item to upload.
    @discardableResult
    func handOff(title: String, description: String, uncounted: Bool = false, endedAt: Date = Date()) -> PendingHevyWorkout? {
        guard var w = workout else { return nil }
        w.rest = nil
        w.undoStack = nil
        let item = PendingHevyWorkout(workout: w, title: title, description: description, endedAt: endedAt, lastError: nil,
                                      attempts: 0, uncounted: uncounted ? true : nil)
        pending = WorkoutFinishMath.pendingAfterHandOff(pending, adding: item)
        savePending()
        stopRestTimer()
        workout = nil
        if Self.isAppProcess { ForgeLiveActivity.endWorkout() }
        return item
    }

    /// Hands the workout off and uploads it. On failure it stays pending (auto-retry + Retry button).
    /// Returns true when Hevy has it. The live screen stays up so Finish can show the result.
    @discardableResult
    func finish(title: String, description: String, uncounted: Bool = false, model: AppModel) async -> Bool {
        guard let item = handOff(title: title, description: description, uncounted: uncounted) else { return false }
        // Rest you really took between sets, for routine auto-update (only workouts that count).
        if !uncounted { RoutineAutoUpdate.shared.recordRest(from: item.workout) }
        retryModel = model
        return await upload(item, model: model)
    }

    @discardableResult
    func retry(_ item: PendingHevyWorkout, model: AppModel) async -> Bool {
        // An automatic retry (back online, app reopened) may already be sending it: a tap then used to return
        // false at once and show "Not in Hevy yet" while that send was about to succeed. Wait for it instead.
        if inFlight.contains(item.id) {
            var waited = 0
            while inFlight.contains(item.id) && waited < 200 {
                try? await Task.sleep(nanoseconds: 300_000_000)
                waited += 1
            }
            if !inFlight.contains(item.id) { return WorkoutFinishMath.isSaved(item.id, pending: pending) }
            return false
        }
        if WorkoutFinishMath.isSaved(item.id, pending: pending) { return true }
        let current = pending.first(where: { $0.id == item.id }) ?? item
        return await upload(current, model: model)
    }

    func dropPending(_ item: PendingHevyWorkout) {
        pending.removeAll { $0.id == item.id }
        savePending()
    }

    /// Retries every pending workout on launch, on return to the app and when the network comes back.
    func enableAutoRetry(model: AppModel) {
        retryModel = model
        if pathMonitor == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                guard path.status == .satisfied else { return }
                Task { @MainActor in await WorkoutSession.shared.retryAllPending() }
            }
            monitor.start(queue: DispatchQueue(label: "forge.workout.network"))
            pathMonitor = monitor
        }
        Task { await retryAllPending() }
    }

    func retryAllPending() async {
        guard let model = retryModel, model.hasHevy else { return }
        for item in pending where !inFlight.contains(item.id) {
            // Workouts Hevy can't take (no checked sets with a library exercise) need the user, not a retry.
            guard !WorkoutLogMath.hevyExercises(item.workout).isEmpty else { continue }
            await upload(item, model: model)
        }
    }

    @discardableResult
    private func upload(_ stale: PendingHevyWorkout, model: AppModel) async -> Bool {
        guard !inFlight.contains(stale.id) else { return false }
        // Always work from the copy on disk: if it's gone it was saved (or deleted) meanwhile, and its try count
        // must be current so a second try checks Hevy first.
        guard let item = pending.first(where: { $0.id == stale.id }) else { return false }
        inFlight.insert(item.id)
        isSaving = true
        saveError = nil
        defer {
            inFlight.remove(item.id)
            isSaving = !inFlight.isEmpty
        }
        // Count the try on disk before sending: if the app dies mid-request, the next try checks Hevy first.
        let earlierTries = item.attempts ?? 0
        var tried = item
        tried.attempts = earlierTries + 1
        replacePending(tried)
        do {
            guard !WorkoutLogMath.hevyExercises(item.workout).isEmpty else { throw NothingToSave() }
            let key = model.hevyKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = WorkoutFinishMath.sentTitle(item)
            var hevyId: String?
            var alreadyInHevy = false
            if earlierTries > 0 {
                let recent = try await HevyUploadDedupe.recent(apiKey: key)
                hevyId = HevyUploadDedupe.matchingId(in: recent, startedAt: item.workout.startedAt, title: title)
                alreadyInHevy = hevyId != nil
            }
            if !alreadyInHevy {
                let body = WorkoutLogMath.hevyBody(item.workout, title: item.title, description: item.description, endedAt: item.endedAt)
                hevyId = try await HevyWriter(apiKey: key).createWorkout(body: body)
            }
            // Saved. From here on nothing may re-send it.
            pending.removeAll { $0.id == item.id }
            savePending()
            if item.uncounted == true {
                if hevyId == nil, let recent = try? await HevyUploadDedupe.recent(apiKey: key) {
                    hevyId = HevyUploadDedupe.matchingId(in: recent, startedAt: item.workout.startedAt, title: title)
                }
                if let id = hevyId { UncountedWorkouts.shared.add(hevyId: id) }
            }
            DS.Haptics.success()
            // "Saved" shows now; the refresh (Hevy + Apple Health) runs after, without holding the Finish screen.
            Task { [weak self] in await self?.refreshAfterSave(model) }
            return true
        } catch {
            tried.lastError = error.localizedDescription
            saveError = tried.lastError
            replacePending(tried)
            return false
        }
    }

    /// Pulls the new workout in so history, "Last" values and the next plan include it. `refreshAll` skips a
    /// call while a sync is running (often the foreground sync that started as you finished), which used to
    /// leave the saved workout out until the next sync: wait for that one (up to 30 s), then refresh.
    private func refreshAfterSave(_ model: AppModel) async {
        var waited = 0
        while model.isSyncing && waited < 100 {
            try? await Task.sleep(nanoseconds: 300_000_000)
            waited += 1
        }
        await model.refreshAll()
    }

    private func replacePending(_ item: PendingHevyWorkout) {
        pending = WorkoutFinishMath.pendingAfterHandOff(pending, adding: item)
        savePending()
    }

    struct NothingToSave: LocalizedError {
        var errorDescription: String? { "No checked sets with a Hevy exercise to save." }
    }

    // MARK: Disk

    static var defaultFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("WorkoutLogger", isDirectory: true)
    }
    var currentURL: URL { folder.appendingPathComponent("current.json") }
    var pendingURL: URL { folder.appendingPathComponent("pending.json") }

    private static func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save() {
        if let w = workout, let data = try? JSONEncoder().encode(w) {
            try? data.write(to: currentURL, options: .atomic)
        } else if workout == nil {
            try? FileManager.default.removeItem(at: currentURL)
        }
    }

    private func savePending() {
        if let data = try? JSONEncoder().encode(pending) { try? data.write(to: pendingURL, options: .atomic) }
    }
}
