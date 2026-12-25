import Foundation

/// STUB (owner: gym-today agent). The one recommended workout for Gym, Home and the brief.
/// This stub returns nil so callers compile; replace this file with the owner's version on merge.
struct RecommendedWorkout {
    let title: String
    let reason: String
    let exercises: [Item]

    struct Item {
        let title: String
        let templateId: String?
        let lastText: String?
        let plannedWeightKg: Double?
        let plannedReps: Int?
        let sets: Int
    }
}

@MainActor
enum GymPlan {
    static func recommended(model: AppModel) -> RecommendedWorkout? { nil }
}
