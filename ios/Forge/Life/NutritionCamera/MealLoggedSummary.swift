import Foundation

/// The short "Logged" confirmation after Snap food: what was logged and where today stands.
/// Today's totals are what was already logged before this meal plus this meal's own numbers, so a reload that
/// failed (or hadn't landed yet) can't leave the new meal out or count it twice.
enum MealLoggedSummary {
    /// "Chicken bowl · 520 kcal · 42 g protein"
    static func title(_ plan: FoodPhotoLog.Plan) -> String {
        var parts = [plan.note]
        if let c = value("calories", plan) { parts.append("\(LiveWorkoutEngine.grouped(c)) kcal") }
        if let p = value("protein_g", plan) { parts.append("\(LiveWorkoutEngine.grouped(p)) g protein") }
        return parts.joined(separator: " · ")
    }

    /// "Today: 1,940 of 2,400 kcal · 127 of 140 g protein". Only the targets this meal added to; nil when it
    /// logged no numbers (a name only).
    static func today(before: [Nutrition.Target], plan: FoodPhotoLog.Plan) -> String? {
        let order = ["calories", "protein_g"]
        let parts: [String] = order.compactMap { metric in
            guard let added = value(metric, plan) else { return nil }
            let target = before.first { $0.metric == metric }
            let total = (target?.today ?? 0) + added
            let unit = metric == "calories" ? "kcal" : "g protein"
            if let goal = target?.goal, goal > 0 {
                return "\(LiveWorkoutEngine.grouped(total)) of \(LiveWorkoutEngine.grouped(goal)) \(unit)"
            }
            return "\(LiveWorkoutEngine.grouped(total)) \(unit)"
        }
        return parts.isEmpty ? nil : "Today: " + parts.joined(separator: " · ")
    }

    private static func value(_ metric: String, _ plan: FoodPhotoLog.Plan) -> Double? {
        plan.metrics.first { $0.name == metric }?.value
    }
}
