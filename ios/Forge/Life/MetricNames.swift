import Foundation

/// Display names and chart style for stored metric names ("hrv" → "HRV").
/// Names in the database stay as they are; this is presentation only.
enum MetricNames {
    static let display: [String: String] = [
        "hrv": "HRV",
        "resting_hr": "Resting heart rate",
        "active_energy": "Active energy",
        "steps": "Steps",
        "sleep_hours": "Sleep",
        "bodyweight": "Bodyweight",
        "body_fat": "Body fat",
        "vo2_max": "VO₂ max",
        "protein": "Protein",
        "protein_g": "Protein",
        "calories_in": "Calories eaten",
        "calories": "Calories",
        "water_ml": "Water",
        "readiness": "Readiness",
        "expense": "Expenses",
        "weight": "Weight",
        "waist": "Waist",
        "chest": "Chest",
        "arm": "Arm",
        "thigh": "Thigh",
        "hips": "Hips",
        "neck": "Neck",
    ]

    /// Short words that read as acronyms when a name isn't in `display`.
    private static let acronyms: Set<String> = ["hrv", "hr", "bmi", "vo2", "rpe", "kcal"]

    /// Sentence-case display name: "hrv" → "HRV", "sleep_hours" → "Sleep", "deep_work_minutes" → "Deep work minutes".
    static func name(_ metric: String) -> String {
        if let d = display[metric.lowercased()] { return d }
        let words = metric.replacingOccurrences(of: "_", with: " ").split(separator: " ").map(String.init)
        guard !words.isEmpty else { return metric }
        let fixed = words.enumerated().map { i, w -> String in
            if acronyms.contains(w.lowercased()) { return w.uppercased() }
            return i == 0 ? w.prefix(1).uppercased() + w.dropFirst() : w
        }
        return fixed.joined(separator: " ")
    }

    /// Metrics that are a total per day (shown as bars), as opposed to readings (shown as dots).
    static let dailyTotals: Set<String> = ["steps", "active_energy", "calories_in", "protein", "protein_g", "calories", "water_ml", "expense", "sleep_hours"]

    static func isDailyTotal(_ metric: String) -> Bool { dailyTotals.contains(metric.lowercased()) }
}
