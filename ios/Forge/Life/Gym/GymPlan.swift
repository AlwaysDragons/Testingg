import Foundation

// STUB (round 3 contract). The gym-today agent owns this file and replaces it with the real plan; Home only
// calls `GymPlan.recommended(model:)`. Returning nil makes Home fall back to the existing next-workout suggestion.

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
