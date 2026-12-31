import Foundation

// Pure logic for the Nutrition area page: goal progress, editable goals, recent meals with
// one-tap repeat, and water amounts in the user's units. No numbers are made up: a meal
// repeats only the values that were logged with it.

/// Progress of one daily total against its goal, and goal edits written to `config.targets`.
enum NutritionGoals {
    struct Progress: Equatable {
        let today: Double
        let goal: Double
        /// 0...1 (clamped); 0 when there's no usable goal.
        var fraction: Double { goal > 0 ? min(1, max(0, today / goal)) : 0 }
        /// What's left to reach the goal (0 once met); nil without a usable goal.
        var remaining: Double? { goal > 0 ? max(0, goal - today) : nil }
        var isMet: Bool { goal > 0 && today >= goal }
        /// Whole percent, can pass 100 (e.g. 120% of calories).
        var percent: Int? { goal > 0 ? Int((max(0, today) / goal * 100).rounded()) : nil }
    }

    static func progress(today: Double, goal: Double) -> Progress {
        Progress(today: max(0, today), goal: goal.isFinite ? goal : 0)
    }

    /// Largest goal accepted per metric, so a typo ("25000" protein) can't be saved.
    static let limits: [String: Double] = ["water_ml": 10_000, "protein_g": 1_000, "calories": 20_000]

    /// A typed goal: a positive finite number within the metric's limit, else nil.
    static func parseGoal(_ text: String, metric: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let v = Double(t), v.isFinite, v > 0 else { return nil }
        if let max = limits[metric], v > max { return nil }
        return v
    }

    /// `config` with `targets.<metric>` set for each goal; every other key (supplements, other targets) is kept.
    static func config(_ config: JSONValue, setting goals: [String: Double]) -> JSONValue {
        var targets = config["targets"] ?? .emptyObject
        for (metric, goal) in goals.sorted(by: { $0.key < $1.key }) where goal > 0 && goal.isFinite {
            targets = targets.setting(metric, .number(goal))
        }
        return config.setting("targets", targets)
    }
}

/// Meals logged in the Nutrition area (logs with `data.meal == true`) and how to log one again.
enum RecentMeals {
    struct Meal: Identifiable, Equatable {
        let id: UUID          // the meal log's id
        let note: String
        let proteinG: Double?
        let calories: Double?
        let loggedAt: Date

        /// "40 g protein · 650 kcal", or nil when the meal had no numbers.
        var detail: String? {
            let parts = [proteinG.map { "\(Summaries.number($0)) g protein" }, calories.map { "\(Summaries.number($0)) kcal" }].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }

    /// One metric to write when repeating a meal.
    struct Entry: Equatable {
        let name: String
        let value: Double
        let unit: String
    }

    /// Older meal logs kept only the note; their protein and calories were saved as metrics a moment
    /// before the note. Metrics this close to a meal log (before it, or just after) count as that meal's.
    static let pairingWindow: TimeInterval = 120

    static func isMeal(_ log: LogEntry) -> Bool { log.data["meal"]?.bool == true }

    /// Data stored on a new meal log, so the meal can be repeated exactly later.
    static func logData(protein: Double?, calories: Double?, repeatedFrom: UUID? = nil) -> JSONValue {
        var o: [String: JSONValue] = ["meal": .bool(true)]
        if let protein, protein > 0, protein.isFinite { o["protein_g"] = .number(protein) }
        if let calories, calories > 0, calories.isFinite { o["calories"] = .number(calories) }
        if let repeatedFrom { o["repeated_from"] = .of(repeatedFrom) }
        return .object(o)
    }

    /// Distinct meals, newest first (the same note typed twice shows once, with its latest numbers).
    static func recent(logs: [LogEntry], metrics: [Metric], limit: Int = 5) -> [Meal] {
        var seen = Set<String>()
        var out: [Meal] = []
        for log in logs.filter(isMeal).sorted(by: { $0.loggedAt > $1.loggedAt }) {
            guard let note = log.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else { continue }
            let key = note.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            out.append(Meal(id: log.id, note: note,
                            proteinG: value("protein_g", log: log, metrics: metrics),
                            calories: value("calories", log: log, metrics: metrics),
                            loggedAt: log.loggedAt))
            if out.count >= limit { break }
        }
        return out
    }

    /// The meal's own value, else (older logs) the nearest metric of that name logged with it.
    static func value(_ name: String, log: LogEntry, metrics: [Metric]) -> Double? {
        if let v = log.data[name]?.double, v > 0 { return v }
        let candidates = metrics.filter {
            // A metric linked to another meal (data.meal_id) is that meal's, not this one's.
            $0.name == name && $0.value > 0 && ($0.data["meal_id"]?.string).map { $0 == log.id.uuidString.lowercased() } != false &&
                $0.recordedAt >= log.loggedAt.addingTimeInterval(-pairingWindow) && $0.recordedAt <= log.loggedAt.addingTimeInterval(5)
        }
        return candidates.min { abs($0.recordedAt.timeIntervalSince(log.loggedAt)) < abs($1.recordedAt.timeIntervalSince(log.loggedAt)) }?.value
    }

    /// What one tap on "Repeat" writes: the meal's metrics (only those it had) and a new meal log.
    static func repeatEntries(_ meal: Meal) -> (metrics: [Entry], note: String, data: JSONValue) {
        var metrics: [Entry] = []
        if let p = meal.proteinG, p > 0 { metrics.append(Entry(name: "protein_g", value: p, unit: "g")) }
        if let c = meal.calories, c > 0 { metrics.append(Entry(name: "calories", value: c, unit: "kcal")) }
        return (metrics, meal.note, logData(protein: meal.proteinG, calories: meal.calories, repeatedFrom: meal.id))
    }
}

/// Water in the user's units: a thin alias over `WaterUnits` (the one source of the conversion and
/// formatting), kept for the callers that want labelled quick-add buttons and goals in ml.
enum WaterAmount {
    static var mlPerFlOz: Double { WaterUnits.mlPerFlOz }

    static func flOz(_ ml: Double) -> Double { WaterUnits.display(ml: ml, imperial: true) }
    static func ml(flOz: Double) -> Double { WaterUnits.toMl(flOz, imperial: true) }

    /// "750 ml" / "25 fl oz".
    static func text(ml: Double, imperial: Bool) -> String { WaterUnits.text(ml: ml, imperial: imperial) }

    /// Just the number in the user's unit ("750" / "25").
    static func number(ml: Double, imperial: Bool) -> String { WaterUnits.number(ml: ml, imperial: imperial) }

    static func unit(imperial: Bool) -> String { WaterUnits.unit(imperial: imperial) }

    /// Quick-add buttons: a glass, a bottle, a big bottle. Values are ml to store.
    static func quickAmounts(imperial: Bool) -> [(label: String, ml: Double)] {
        WaterUnits.quickAmounts(imperial: imperial).map { v in
            (label: "+\(Int(v)) \(WaterUnits.unit(imperial: imperial))", ml: WaterUnits.toMl(v, imperial: imperial).rounded())
        }
    }

    /// A goal typed in the user's unit, as ml to store.
    static func goalMl(_ typed: Double, imperial: Bool) -> Double { WaterUnits.toMl(typed, imperial: imperial).rounded() }
}
