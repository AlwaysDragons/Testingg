import Foundation
import Observation

/// STUB (owner: gym-today agent). Hevy workout ids that shouldn't count toward stats/streaks.
/// The real version syncs via user_settings.features["gym_uncounted"]; this stub only caches locally so the
/// workout logger compiles and works. Replace this file with the owner's version on merge.
@MainActor
@Observable
final class UncountedWorkouts {
    static let shared = UncountedWorkouts()

    private static let key = "gym_uncounted"
    private(set) var ids: Set<String>

    private init() {
        ids = Set(UserDefaults.standard.stringArray(forKey: Self.key) ?? [])
    }

    func add(hevyId: String) {
        guard !hevyId.isEmpty else { return }
        ids.insert(hevyId)
        save()
    }

    func remove(hevyId: String) {
        ids.remove(hevyId)
        save()
    }

    func contains(_ hevyId: String) -> Bool { ids.contains(hevyId) }

    private func save() { UserDefaults.standard.set(Array(ids).sorted(), forKey: Self.key) }
}
