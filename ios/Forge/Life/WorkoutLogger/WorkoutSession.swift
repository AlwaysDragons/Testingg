import AudioToolbox
import Foundation
import Observation
import UserNotifications

/// The one in-progress workout: live screen, mini-bar, rest timer, saving to Hevy.
/// Saved to disk on every change, so a crash or relaunch brings it back. Finished workouts Hevy didn't take
/// stay on disk ("pending") with a Retry button.
@MainActor
@Observable
final class WorkoutSession {
    static let shared = WorkoutSession()

    /// The workout being logged (nil when none).
    var workout: LoggedWorkout? { didSet { if workout != oldValue { save() } } }
    /// Live screen shown full screen; false = minimized to the mini-bar.
    var isPresented = false
    /// Finished workouts Hevy didn't accept yet.
    private(set) var pending: [PendingHevyWorkout] = []

    // Rest timer
    private(set) var restEndsAt: Date?
    private(set) var restTotal = 0
    private(set) var restExercise: String?
    @ObservationIgnored private var restTask: Task<Void, Never>?

    private(set) var isSaving = false
    var saveError: String?

    static let restNotificationId = "forge.workout.rest"

    private init() {
        workout = Self.read(LoggedWorkout.self, Self.currentURL)
        pending = Self.read([PendingHevyWorkout].self, Self.pendingURL) ?? []
    }

    var isActive: Bool { workout != nil }

    // MARK: Start / discard

    /// Starts a workout (replaces nothing: call only when none is running) and opens the live screen.
    func start(_ w: LoggedWorkout) {
        guard workout == nil else { isPresented = true; return }
        workout = w
        isPresented = true
        ForgeLiveActivity.startWorkout(title: WorkoutLogMath.defaultTitle(startedAt: w.startedAt, routine: w.routineTitle), startedAt: w.startedAt)
        pushLiveActivity()
        // Rest-timer alerts while the app is in the background; asked here, in context.
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        DS.Haptics.tap()
    }

    func startEmpty(lbs: Bool) { start(LoggedWorkout(startedAt: Date(), lbs: lbs)) }

    func discard() {
        skipRest()
        workout = nil
        isPresented = false
        ForgeLiveActivity.endWorkout()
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
            w.exercises += templates.map { LoggedExercise(templateId: $0.id, title: $0.title, restSeconds: defaultRest) }
        }
    }

    func replaceExercise(_ id: UUID, with t: HevyExerciseTemplate) {
        updateExercise(id) { e in
            e.templateId = t.id
            e.title = t.title
            // Values typed for the old exercise don't carry over.
            e.sets = e.sets.map { LoggedSet(kind: $0.kind) }
        }
    }

    func removeExercise(_ id: UUID) {
        update { $0.exercises.removeAll { $0.id == id } }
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

    func addSet(_ exerciseId: UUID) {
        updateExercise(exerciseId) { $0.sets.append(WorkoutLogMath.nextSet(after: $0.sets)) }
        pushLiveActivity()
    }

    func deleteSet(_ exerciseId: UUID, _ setId: UUID) {
        updateExercise(exerciseId) { $0.sets.removeAll { $0.id == setId } }
        pushLiveActivity()
    }

    /// Check / uncheck a set. Checking fills empty fields from last time, gives a haptic and starts the rest timer.
    func toggleSet(_ exerciseId: UUID, _ setId: UUID, previous: HevySet?) {
        guard let w = workout, let e = w.exercises.first(where: { $0.id == exerciseId }),
              let s = e.sets.first(where: { $0.id == setId }) else { return }
        if s.done {
            updateSet(exerciseId, setId) { $0.done = false }
            DS.Haptics.selection()
            pushLiveActivity()
            return
        }
        updateSet(exerciseId, setId) { set in
            set = WorkoutLogMath.filledFromPrevious(set, previous: previous, lbs: w.lbs)
            set.done = true
        }
        DS.Haptics.success()
        if e.restSeconds > 0 { startRest(seconds: e.restSeconds, exercise: e.title) } else { pushLiveActivity(exercise: e.title) }
    }

    // MARK: Rest timer

    func startRest(seconds: Int, exercise: String?) {
        restTotal = seconds
        restExercise = exercise
        restEndsAt = Date().addingTimeInterval(TimeInterval(seconds))
        armRestEnd()
        pushLiveActivity(exercise: exercise)
    }

    /// ±15 s buttons. Never below zero; reaching zero ends the rest.
    func adjustRest(by seconds: Int) {
        guard let end = restEndsAt else { return }
        let newEnd = end.addingTimeInterval(TimeInterval(seconds))
        guard newEnd > Date() else { skipRest(); return }
        restEndsAt = newEnd
        restTotal = max(1, restTotal + seconds)
        armRestEnd()
        pushLiveActivity(exercise: restExercise)
        DS.Haptics.selection()
    }

    func skipRest() {
        restTask?.cancel()
        restTask = nil
        restEndsAt = nil
        cancelRestNotification()
        if workout != nil { pushLiveActivity(exercise: restExercise) }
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
        restEndsAt = nil
        restTask = nil
        DS.Haptics.warning()
        AudioServicesPlaySystemSound(1005)
        pushLiveActivity(exercise: restExercise)
    }

    /// Called when the app goes to the background: a local notification when the rest ends.
    func scheduleRestNotification() {
        guard let end = restEndsAt, end.timeIntervalSinceNow > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = restExercise.map { "Next set: \($0)" } ?? "Time for your next set"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: end.timeIntervalSinceNow, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.restNotificationId, content: content, trigger: trigger), withCompletionHandler: nil)
    }

    func cancelRestNotification() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.restNotificationId])
    }

    /// Back in the foreground: drop the notification and catch a rest that ended meanwhile.
    func didBecomeActive() {
        cancelRestNotification()
        if let end = restEndsAt, end <= Date() { restEndsAt = nil; restTask?.cancel(); restTask = nil }
    }

    private func pushLiveActivity(exercise: String? = nil) {
        guard let w = workout else { return }
        let current = exercise ?? w.exercises.first(where: { $0.sets.contains { !$0.done } })?.title
        ForgeLiveActivity.updateWorkout(exercise: current, setsDone: WorkoutLogMath.doneSets(w),
                                        totalSets: WorkoutLogMath.totalSets(w), restEndsAt: restEndsAt)
    }

    // MARK: Finish → Hevy

    /// Posts the workout to Hevy. On success the workout is cleared and Forge re-syncs; on failure it stays
    /// on disk as pending (Retry). Returns true when Hevy accepted it.
    @discardableResult
    func finish(title: String, description: String, model: AppModel) async -> Bool {
        guard let w = workout else { return false }
        let item = PendingHevyWorkout(workout: w, title: title, description: description, endedAt: Date(), lastError: nil)
        skipRest()
        workout = nil
        isPresented = false
        ForgeLiveActivity.endWorkout()
        return await upload(item, model: model)
    }

    func retry(_ item: PendingHevyWorkout, model: AppModel) async {
        await upload(item, model: model)
    }

    func dropPending(_ item: PendingHevyWorkout) {
        pending.removeAll { $0.id == item.id }
        savePending()
    }

    @discardableResult
    private func upload(_ item: PendingHevyWorkout, model: AppModel) async -> Bool {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            let body = WorkoutLogMath.hevyBody(item.workout, title: item.title, description: item.description, endedAt: item.endedAt)
            guard !WorkoutLogMath.hevyExercises(item.workout).isEmpty else {
                throw NothingToSave()
            }
            let writer = HevyWriter(apiKey: model.hevyKey.trimmingCharacters(in: .whitespacesAndNewlines))
            _ = try await writer.createWorkout(body: body)
            pending.removeAll { $0.id == item.id }
            savePending()
            DS.Haptics.success()
            await model.refreshAll()
            return true
        } catch {
            var failed = item
            failed.lastError = error.localizedDescription
            saveError = failed.lastError
            if let i = pending.firstIndex(where: { $0.id == item.id }) { pending[i] = failed } else { pending.append(failed) }
            savePending()
            return false
        }
    }

    struct NothingToSave: LocalizedError {
        var errorDescription: String? { "No checked sets with a Hevy exercise to save." }
    }

    // MARK: Disk

    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("WorkoutLogger", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private static var currentURL: URL { folder.appendingPathComponent("current.json") }
    private static var pendingURL: URL { folder.appendingPathComponent("pending.json") }

    private static func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save() {
        if let w = workout, let data = try? JSONEncoder().encode(w) {
            try? data.write(to: Self.currentURL, options: .atomic)
        } else if workout == nil {
            try? FileManager.default.removeItem(at: Self.currentURL)
        }
    }

    private func savePending() {
        if let data = try? JSONEncoder().encode(pending) { try? data.write(to: Self.pendingURL, options: .atomic) }
    }
}

// MARK: - Start from the recommended workout
// Minimal stub of the shared contract (`func start(from rec: RecommendedWorkout)`), added by the Gym Today
// work because it wasn't in this branch yet. The live-workout owner's version replaces this one on merge.
extension WorkoutSession {
    /// Starts a workout with the recommended exercises, sets, weights and reps filled in (or resumes the running one).
    func start(from rec: RecommendedWorkout) {
        guard workout == nil else { isPresented = true; return }
        let lbs = UserDefaults.standard.object(forKey: "useLbs") as? Bool ?? true
        let exercises = rec.exercises.map { item -> LoggedExercise in
            let weight = item.plannedWeightKg.map { WorkoutLogMath.displayText(kg: $0, lbs: lbs) } ?? ""
            let reps = item.plannedReps.map(String.init) ?? ""
            let sets = (0..<max(1, item.sets)).map { _ in LoggedSet(weightText: weight, repsText: reps) }
            return LoggedExercise(templateId: item.templateId, title: item.title, sets: sets)
        }
        start(LoggedWorkout(routineTitle: rec.title, startedAt: Date(), lbs: lbs, exercises: exercises))
    }
}
