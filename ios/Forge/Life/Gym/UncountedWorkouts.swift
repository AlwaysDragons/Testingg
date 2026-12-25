import Foundation
import Observation

/// Hevy workouts you marked "Not counted" (a test session, a walk logged as a workout, a duplicate).
/// They stay in History with a badge, but every analysis leaves them out: the weekly goal count, stalls,
/// next-workout suggestions and targets, readiness training load, gaps and the assistant's context
/// (`AppModel.countedWorkouts`, which `AppModel.recompute()` feeds to the analyzer and planner).
///
/// Saved on the phone (`gym.uncounted`) and in the cloud as `user_settings.features.gym_uncounted`
/// (`{"ids": [...], "updated_at": <seconds>}`, so no schema change). The newer copy wins, like the
/// Home layout (`HomeLayoutStore`). Nothing is ever written to Hevy.
@MainActor
@Observable
final class UncountedWorkouts {
    static let shared = UncountedWorkouts()
    static let defaultsKey = "gym.uncounted"
    static let cloudKey = "gym_uncounted"

    /// Hevy ids of the workouts left out of every count.
    private(set) var ids: Set<String>
    private(set) var updatedAt: Double

    @ObservationIgnored weak var store: LifeStore?
    /// Called after the set changes (wired to `AppModel.recompute()` so counts update right away).
    @ObservationIgnored var onChange: (@MainActor () -> Void)?
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    @ObservationIgnored private var attached = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = Self.decode(defaults.object(forKey: Self.defaultsKey) as? [String: Any])
        ids = saved.ids
        updatedAt = saved.updatedAt
    }

    func contains(_ hevyId: String) -> Bool { ids.contains(hevyId) }

    func add(hevyId: String) {
        guard !hevyId.isEmpty, !ids.contains(hevyId) else { return }
        var n = ids
        n.insert(hevyId)
        set(n)
    }

    func remove(hevyId: String) {
        guard ids.contains(hevyId) else { return }
        var n = ids
        n.remove(hevyId)
        set(n)
    }

    /// Count ↔ not counted.
    func toggle(hevyId: String) {
        if contains(hevyId) { remove(hevyId: hevyId) } else { add(hevyId: hevyId) }
    }

    private func set(_ new: Set<String>, now: Date = Date()) {
        ids = new
        updatedAt = now.timeIntervalSince1970
        saveLocal()
        onChange?()
        schedulePush()
    }

    // MARK: Sync

    /// Wires cloud sync and recomputing; safe to call more than once.
    func attach(store: LifeStore, model: AppModel) {
        self.store = store
        onChange = { [weak model] in model?.recompute() }
        adoptCloud(store.settings)
        guard !attached else { return }
        attached = true
        store.onReloaded.append { [weak self, weak store] in
            guard let self, let store else { return }
            self.adoptCloud(store.settings)
        }
    }

    /// Takes the cloud copy when it's newer than the phone's (changed on another device).
    func adoptCloud(_ settings: UserSettings?) {
        guard let v = settings?.features[Self.cloudKey] else { return }
        let cloud = Self.decode(v)
        guard cloud.updatedAt > updatedAt else { return }
        let changed = cloud.ids != ids
        ids = cloud.ids
        updatedAt = cloud.updatedAt
        saveLocal()
        if changed { onChange?() }
    }

    private var cloudValue: JSONValue {
        .object(["ids": .of(ids.sorted()), "updated_at": .number(updatedAt)])
    }

    private func saveLocal() {
        defaults.set(["ids": ids.sorted(), "updated_at": updatedAt] as [String: Any], forKey: Self.defaultsKey)
    }

    /// Pushes to `user_settings.features.gym_uncounted` (debounced). Signed out: phone only.
    private func schedulePush() {
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, let self, let store = self.store, let s = store.settings else { return }
            let value = self.cloudValue
            if s.features[Self.cloudKey] == value { return }
            await store.updateSettings(["features": s.features.setting(Self.cloudKey, value)])
        }
    }

    // MARK: Pure helpers (unit-tested)

    /// The workouts that count: every one whose Hevy id isn't in `uncounted`.
    nonisolated static func filter(_ workouts: [HevyWorkout], uncounted: Set<String>) -> [HevyWorkout] {
        uncounted.isEmpty ? workouts : workouts.filter { !uncounted.contains($0.id) }
    }

    nonisolated static func decode(_ v: JSONValue) -> (ids: Set<String>, updatedAt: Double) {
        (Set(v["ids"]?.array.compactMap(\.string) ?? []), v["updated_at"]?.double ?? 0)
    }

    nonisolated static func decode(_ d: [String: Any]?) -> (ids: Set<String>, updatedAt: Double) {
        (Set((d?["ids"] as? [String]) ?? []), (d?["updated_at"] as? Double) ?? 0)
    }
}

extension AppModel {
    /// Workouts that count for analysis (all of them minus the ones marked "Not counted").
    /// History lists `workouts`; everything that measures training reads this.
    var countedWorkouts: [HevyWorkout] {
        UncountedWorkouts.filter(workouts, uncounted: UncountedWorkouts.shared.ids)
    }
}
