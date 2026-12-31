import Foundation

// Pure logic for the Nutrition "Log food" flow: estimates from the server (ai-agent mode food_estimate), the
// review card's math (½× / 1× / 2×, per-field edits), what a logged food writes, and the day view (meals grouped
// by time, totals, entries missing calories). One data model with the chat's log_food (ai-agent/food_log.ts):
// per food one meal log (data.meal = true + the estimate) and `calories` / `protein_g` metrics whose
// data.meal_id is that log's id. The rings sum those metrics; nothing here makes a number up.

/// One food's nutrition. Calories in kcal, sodium in mg, everything else grams; nil = unknown.
struct FoodNutrients: Equatable, Sendable {
    var calories: Double?
    var proteinG: Double?
    var carbsG: Double?
    var fatG: Double?
    var fiberG: Double?
    var sugarG: Double?
    var sodiumMg: Double?

    static let zero = FoodNutrients(calories: 0, proteinG: 0, carbsG: 0, fatG: 0, fiberG: 0, sugarG: 0, sodiumMg: 0)

    /// Every value × `factor`, rounded like a label (kcal and mg whole, grams to 0.1).
    func scaled(_ factor: Double) -> FoodNutrients {
        let f = factor.isFinite && factor > 0 ? factor : 1
        func g(_ v: Double?) -> Double? { v.map { ($0 * f * 10).rounded() / 10 } }
        func w(_ v: Double?) -> Double? { v.map { ($0 * f).rounded() } }
        return FoodNutrients(calories: w(calories), proteinG: g(proteinG), carbsG: g(carbsG), fatG: g(fatG),
                             fiberG: g(fiberG), sugarG: g(sugarG), sodiumMg: w(sodiumMg))
    }

    /// Sum; a value unknown on one side counts as 0 there (totals are of what's known).
    static func + (a: FoodNutrients, b: FoodNutrients) -> FoodNutrients {
        func s(_ x: Double?, _ y: Double?) -> Double? { x == nil && y == nil ? nil : (x ?? 0) + (y ?? 0) }
        return FoodNutrients(calories: s(a.calories, b.calories), proteinG: s(a.proteinG, b.proteinG), carbsG: s(a.carbsG, b.carbsG),
                             fatG: s(a.fatG, b.fatG), fiberG: s(a.fiberG, b.fiberG), sugarG: s(a.sugarG, b.sugarG), sodiumMg: s(a.sodiumMg, b.sodiumMg))
    }

    /// From JSON keys calories / protein_g / carbs_g / fat_g / fiber_g / sugar_g / sodium_mg.
    init(json: JSONValue) {
        func v(_ k: String) -> Double? {
            guard let d = json[k]?.double, d.isFinite, d >= 0 else { return nil }
            return d
        }
        self.init(calories: v("calories"), proteinG: v("protein_g"), carbsG: v("carbs_g"), fatG: v("fat_g"),
                  fiberG: v("fiber_g"), sugarG: v("sugar_g"), sodiumMg: v("sodium_mg"))
    }

    init(calories: Double?, proteinG: Double?, carbsG: Double?, fatG: Double?, fiberG: Double? = nil, sugarG: Double? = nil, sodiumMg: Double? = nil) {
        self.calories = calories
        self.proteinG = proteinG
        self.carbsG = carbsG
        self.fatG = fatG
        self.fiberG = fiberG
        self.sugarG = sugarG
        self.sodiumMg = sodiumMg
    }

    var json: [String: JSONValue] {
        var o: [String: JSONValue] = [:]
        if let calories { o["calories"] = .number(calories) }
        if let proteinG { o["protein_g"] = .number(proteinG) }
        if let carbsG { o["carbs_g"] = .number(carbsG) }
        if let fatG { o["fat_g"] = .number(fatG) }
        if let fiberG { o["fiber_g"] = .number(fiberG) }
        if let sugarG { o["sugar_g"] = .number(sugarG) }
        if let sodiumMg { o["sodium_mg"] = .number(sodiumMg) }
        return o
    }

    /// "220 kcal · P 2 · C 28 · F 11" (only what's known).
    var line: String {
        var parts: [String] = []
        if let calories { parts.append("\(FoodFormat.whole(calories)) kcal") }
        if let proteinG { parts.append("P \(FoodFormat.grams(proteinG))") }
        if let carbsG { parts.append("C \(FoodFormat.grams(carbsG))") }
        if let fatG { parts.append("F \(FoodFormat.grams(fatG))") }
        return parts.joined(separator: " · ")
    }

    /// "220 calories, 2 grams protein, ..." for VoiceOver.
    var spoken: String {
        var parts: [String] = []
        if let calories { parts.append("\(FoodFormat.whole(calories)) calories") }
        if let proteinG { parts.append("\(FoodFormat.grams(proteinG)) grams protein") }
        if let carbsG { parts.append("\(FoodFormat.grams(carbsG)) grams carbs") }
        if let fatG { parts.append("\(FoodFormat.grams(fatG)) grams fat") }
        return parts.joined(separator: ", ")
    }
}

enum FoodFormat {
    static func whole(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: v.rounded())) ?? String(Int(v.rounded()))
    }

    /// Grams: whole from 10 up, one decimal below ("2.5", "12").
    static func grams(_ v: Double) -> String {
        if v >= 10 || v == v.rounded() { return String(Int(v.rounded())) }
        return String(format: "%.1f", v)
    }

    /// "0.5×", "1×", "1.5×".
    static func multiplier(_ m: Double) -> String {
        (m == m.rounded() ? String(Int(m)) : String(format: "%g", m)) + "×"
    }
}

/// How sure an estimate is, as the server says it.
enum FoodConfidence: String, Equatable, Sendable {
    case high, medium, low

    var label: String {
        switch self {
        case .high: return "High confidence"
        case .medium: return "Medium confidence"
        case .low: return "Low confidence"
        }
    }
}

/// One food from the estimator, as it came back.
struct FoodEstimateItem: Equatable, Sendable, Identifiable {
    var id = UUID()
    var text: String
    var name: String
    var brand: String?
    var servings: Double
    var servingLabel: String
    /// What was assumed, in words ("1 bag (1 oz, 28 g)").
    var serving: String
    var assumption: String?
    var grams: Double?
    /// At `servings`.
    var values: FoodNutrients
    var perServing: FoodNutrients
    /// label | usda | open_food_facts | ai_estimate | photo | manual
    var source: String
    var sourceName: String
    var confidence: FoodConfidence

    /// An item from the server's JSON; nil when it has no usable calories or name.
    static func from(_ j: JSONValue) -> FoodEstimateItem? {
        guard let name = j["name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
              let kcal = j["calories"]?.double, kcal.isFinite, kcal >= 0, kcal <= 10_000 else { return nil }
        let servings = j["servings"]?.double ?? 1
        return FoodEstimateItem(
            text: j["text"]?.string ?? name, name: String(name.prefix(200)), brand: j["brand"]?.string,
            servings: servings.isFinite && servings > 0 ? servings : 1,
            servingLabel: j["serving_label"]?.string ?? "1 serving", serving: j["serving"]?.string ?? "1 serving",
            assumption: j["assumption"]?.string, grams: j["grams"]?.double,
            values: FoodNutrients(json: j), perServing: FoodNutrients(json: j["per_serving"] ?? .emptyObject),
            source: j["source"]?.string ?? "ai_estimate", sourceName: j["source_name"]?.string ?? "AI estimate",
            confidence: FoodConfidence(rawValue: j["confidence"]?.string ?? "") ?? .medium)
    }

    /// The server's whole reply: items plus the foods it couldn't place (each with one question).
    static func parse(_ result: JSONValue) -> (items: [FoodEstimateItem], questions: [String], meal: MealSlot?) {
        let items = result["items"]?.array.compactMap(from) ?? []
        let questions = result["unresolved"]?.array.compactMap { $0["question"]?.string } ?? []
        return (items, questions, result["meal"]?.string.flatMap(MealSlot.init(rawValue:)))
    }

    /// "Lay's label", "USDA", "Open Food Facts", "AI estimate": short enough for a badge.
    var shortSource: String {
        switch source {
        case "usda": return "USDA"
        case "open_food_facts": return "Open Food Facts"
        case "ai_estimate": return "AI estimate"
        case "photo": return "Photo estimate"
        default: return sourceName
        }
    }
}

/// One food on the review card: the estimate, a portion multiplier and any numbers the user typed.
struct FoodReviewItem: Identifiable, Equatable, Sendable {
    enum Field: String, CaseIterable, Sendable { case calories, protein, carbs, fat }

    var id: UUID { base.id }
    var base: FoodEstimateItem
    var name: String
    /// ½×, 1×, 2× ... of what the estimate assumed.
    var multiplier: Double = 1
    /// Typed values, stored per 1× so changing the portion keeps scaling them.
    private(set) var overrides: [Field: Double] = [:]

    static let multiplierRange: ClosedRange<Double> = 0.25...10
    static let quickMultipliers: [Double] = [0.5, 1, 2]

    init(_ base: FoodEstimateItem) {
        self.base = base
        self.name = base.name
    }

    /// What will be logged: the estimate (with typed values) × the portion.
    var values: FoodNutrients {
        var v = base.values
        for (f, x) in overrides {
            switch f {
            case .calories: v.calories = x
            case .protein: v.proteinG = x
            case .carbs: v.carbsG = x
            case .fat: v.fatG = x
            }
        }
        // Fiber, sugar, sodium follow the portion too; they aren't editable here.
        return v.scaled(multiplier)
    }

    var isEdited: Bool { !overrides.isEmpty || name != base.name }

    mutating func setMultiplier(_ m: Double) {
        guard m.isFinite else { return }
        multiplier = min(Self.multiplierRange.upperBound, max(Self.multiplierRange.lowerBound, m))
    }

    /// A typed total for the current portion (nil clears the field back to the estimate).
    mutating func set(_ field: Field, _ total: Double?) {
        guard let total else { overrides[field] = nil; return }
        guard total.isFinite, total >= 0, total <= Self.limit(field) else { return }
        overrides[field] = total / multiplier
    }

    static func limit(_ f: Field) -> Double {
        switch f {
        case .calories: return 10_000
        case .protein: return 500
        case .carbs: return 1_500
        case .fat: return 700
        }
    }

    /// "1 bag (1 oz, 28 g)" or "2× 1 bag (1 oz, 28 g)".
    var servingText: String {
        multiplier == 1 ? base.serving : "\(FoodFormat.multiplier(multiplier)) \(base.serving)"
    }

    /// Still an estimate unless the user typed the calories themselves.
    var isEstimate: Bool { overrides[.calories] == nil }
}

/// Breakfast / lunch / dinner / snacks: from what was said, else the time of day.
enum MealSlot: String, CaseIterable, Sendable {
    case breakfast, lunch, dinner, snack

    var title: String {
        switch self {
        case .breakfast: return "Breakfast"
        case .lunch: return "Lunch"
        case .dinner: return "Dinner"
        case .snack: return "Snacks"
        }
    }

    /// 4:00-10:59 breakfast, 11:00-15:59 lunch, 17:00-21:59 dinner, everything else snacks.
    static func at(_ date: Date, calendar: Calendar = .current) -> MealSlot {
        let c = calendar.dateComponents([.hour], from: date)
        switch c.hour ?? 12 {
        case 4..<11: return .breakfast
        case 11..<16: return .lunch
        case 17..<22: return .dinner
        default: return .snack
        }
    }
}

/// What logging one reviewed food writes (same shape as ai-agent/food_log.ts `foodEntry`).
enum FoodLogWrite {
    struct Plan: Equatable, Sendable {
        var logId: UUID
        var note: String
        var data: JSONValue
        /// calories (kcal) and protein_g (g), only when above zero; data.meal_id = logId.
        var metrics: [RecentMeals.Entry]
        var metricData: JSONValue
        var values: FoodNutrients
    }

    static func plan(_ item: FoodReviewItem, id: UUID = UUID(), slot: MealSlot?, group: UUID?, via: String = "app") -> Plan? {
        let v = item.values
        guard let kcal = v.calories, kcal.isFinite else { return nil }
        let note = String(item.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !note.isEmpty else { return nil }
        var o = v.json
        o["meal"] = .bool(true)
        o["servings"] = .number((item.base.servings * item.multiplier * 1000).rounded() / 1000)
        o["serving"] = .string(item.servingText)
        o["serving_label"] = .string(item.base.servingLabel)
        o["per_serving"] = .object(item.base.perServing.json)
        o["source"] = .string(item.base.source)
        o["source_name"] = .string(item.base.sourceName)
        o["confidence"] = .string(item.base.confidence.rawValue)
        o["estimated"] = .bool(item.isEstimate)
        o["food_text"] = .string(item.base.text)
        o["via"] = .string(via)
        if item.isEdited { o["edited"] = .bool(true) }
        if let b = item.base.brand { o["brand"] = .string(b) }
        if let a = item.base.assumption { o["assumption"] = .string(a) }
        if let g = item.base.grams { o["grams"] = .number((g * item.multiplier).rounded()) }
        if let slot { o["meal_slot"] = .string(slot.rawValue) }
        if let group { o["entry_group"] = .of(group) }
        return Plan(logId: id, note: note, data: .object(o), metrics: metrics(v), metricData: metricData(id, estimated: item.isEstimate), values: v)
    }

    static func metrics(_ v: FoodNutrients) -> [RecentMeals.Entry] {
        var m: [RecentMeals.Entry] = []
        if let c = v.calories, c > 0 { m.append(.init(name: "calories", value: c, unit: "kcal")) }
        if let p = v.proteinG, p > 0 { m.append(.init(name: "protein_g", value: p, unit: "g")) }
        return m
    }

    static func metricData(_ id: UUID, estimated: Bool) -> JSONValue {
        .object(["meal_id": .of(id), "estimated": .bool(estimated)])
    }

    /// Logging a day-view entry again: its data (new id, repeated_from) and its own numbers.
    static func again(_ e: FoodDayEntry, id: UUID = UUID()) -> Plan {
        var o = e.log.data.object
        o["meal"] = .bool(true)
        o["repeated_from"] = .of(e.id)
        o.removeValue(forKey: "entry_group")
        o.removeValue(forKey: "meal_slot")
        for (k, v) in e.values.json { o[k] = v }
        return Plan(logId: id, note: e.name, data: .object(o), metrics: metrics(e.values),
                    metricData: metricData(id, estimated: e.estimated), values: e.values)
    }
}

/// One food in the day view.
struct FoodDayEntry: Identifiable, Equatable, Sendable {
    var id: UUID { log.id }
    let log: LogEntry
    let name: String
    let slot: MealSlot
    /// Its numbers; calories nil = logged without calories (offer "Add estimate").
    let values: FoodNutrients
    /// The metrics that hold its calories / protein (meal_id links, or older ones logged with it), for edit and delete.
    let metricIds: [String: UUID]
    let estimated: Bool
    let serving: String?
    let sourceName: String?

    var missingCalories: Bool { values.calories == nil }
}

/// The day view: entries, meal groups and totals.
enum FoodDay {
    /// A food entry: a meal log, or a plain note in the Nutrition area (the assistant used to log food that way).
    static func isFood(_ log: LogEntry) -> Bool {
        if log.data["meal"]?.bool == true { return true }
        guard log.itemId == nil, log.data["supplement"] == nil, log.data["focus"] == nil, log.data["water"] == nil,
              let note = log.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else { return false }
        return true
    }

    static func entries(logs: [LogEntry], metrics: [Metric], day: Date, calendar: Calendar = .current) -> [FoodDayEntry] {
        let dayLogs = logs.filter { isFood($0) && calendar.isDate($0.loggedAt, inSameDayAs: day) }.sorted { $0.loggedAt < $1.loggedAt }
        let nutrientMetrics = metrics.filter { $0.name == "calories" || $0.name == "protein_g" }
        var linked: [UUID: [Metric]] = [:]
        var loose: [Metric] = []
        for m in nutrientMetrics {
            if let s = m.data["meal_id"]?.string, let id = UUID(uuidString: s) { linked[id, default: []].append(m) } else { loose.append(m) }
        }
        var claimed = Set<UUID>()
        return dayLogs.map { log in
            var ids: [String: UUID] = [:]
            for m in linked[log.id] ?? [] { ids[m.name] = m.id }
            func value(_ key: String) -> Double? {
                // Its own metric: linked by meal_id, else (older meals) the one written a moment before the note
                // that no other meal has claimed. Claimed even when the log carries the number, so the
                // "logged without a food" line never counts it again.
                var metric = (linked[log.id] ?? []).first { $0.name == key }
                if metric == nil {
                    let window = RecentMeals.pairingWindow
                    metric = loose.filter {
                        $0.name == key && !claimed.contains($0.id) && $0.value > 0 &&
                            $0.recordedAt >= log.loggedAt.addingTimeInterval(-window) && $0.recordedAt <= log.loggedAt.addingTimeInterval(5)
                    }.min { abs($0.recordedAt.timeIntervalSince(log.loggedAt)) < abs($1.recordedAt.timeIntervalSince(log.loggedAt)) }
                    if let m = metric { claimed.insert(m.id) }
                }
                if let m = metric { ids[key] = m.id }
                if let d = log.data[key]?.double, d.isFinite, d >= 0 { return d }
                return metric?.value
            }
            let kcal = value("calories")
            let protein = value("protein_g")
            let v = FoodNutrients(calories: kcal, proteinG: protein, carbsG: log.data["carbs_g"]?.double, fatG: log.data["fat_g"]?.double,
                                  fiberG: log.data["fiber_g"]?.double, sugarG: log.data["sugar_g"]?.double, sodiumMg: log.data["sodium_mg"]?.double)
            let slot = log.data["meal_slot"]?.string.flatMap(MealSlot.init(rawValue:)) ?? MealSlot.at(log.loggedAt, calendar: calendar)
            let estimated = log.data["estimated"]?.bool ?? (log.data["ai_estimated"]?.bool ?? false)
            return FoodDayEntry(log: log, name: (log.note ?? "Food").trimmingCharacters(in: .whitespacesAndNewlines), slot: slot,
                                values: v, metricIds: ids, estimated: estimated, serving: log.data["serving"]?.string,
                                sourceName: log.data["source_name"]?.string)
        }
    }

    struct Group: Identifiable, Equatable, Sendable {
        var id: MealSlot { slot }
        let slot: MealSlot
        let entries: [FoodDayEntry]
        var total: FoodNutrients { entries.map(\.values).reduce(FoodNutrients(calories: nil, proteinG: nil, carbsG: nil, fatG: nil), +) }
    }

    /// Breakfast, lunch, dinner, snacks, leaving out the empty ones.
    static func groups(_ entries: [FoodDayEntry]) -> [Group] {
        MealSlot.allCases.compactMap { slot in
            let e = entries.filter { $0.slot == slot }
            return e.isEmpty ? nil : Group(slot: slot, entries: e)
        }
    }

    /// The day's totals. Calories and protein are the metrics (what the rings show, also numbers logged without a
    /// food); carbs and fat come from the entries.
    static func totals(entries: [FoodDayEntry], metrics: [Metric], day: Date, calendar: Calendar = .current) -> FoodNutrients {
        func sum(_ name: String) -> Double {
            metrics.filter { $0.name == name && calendar.isDate($0.recordedAt, inSameDayAs: day) }.map(\.value).reduce(0, +)
        }
        let carbs = entries.compactMap(\.values.carbsG).reduce(0, +)
        let fat = entries.compactMap(\.values.fatG).reduce(0, +)
        return FoodNutrients(calories: sum("calories"), proteinG: sum("protein_g"),
                             carbsG: (carbs * 10).rounded() / 10, fatG: (fat * 10).rounded() / 10)
    }

    /// Calories logged today that no entry shows (numbers typed without a meal): shown as one line so the
    /// entries add up to the ring.
    static func unlabeledCalories(entries: [FoodDayEntry], metrics: [Metric], day: Date, calendar: Calendar = .current) -> Double {
        let shown = Set(entries.compactMap { $0.metricIds["calories"] })
        return metrics.filter { $0.name == "calories" && calendar.isDate($0.recordedAt, inSameDayAs: day) && !shown.contains($0.id) }
            .map(\.value).reduce(0, +).rounded()
    }
}

/// Changing a logged food: the new log data and what happens to its metrics.
enum FoodEntryEdit {
    enum MetricChange: Equatable, Sendable {
        case update(UUID, Double)
        case insert(name: String, value: Double, unit: String)
        case delete(UUID)
    }

    static func plan(_ entry: FoodDayEntry, name: String, values: FoodNutrients) -> (note: String, data: JSONValue, metrics: [MetricChange]) {
        var o = entry.log.data.object
        for k in ["calories", "protein_g", "carbs_g", "fat_g", "fiber_g", "sugar_g", "sodium_mg"] { o.removeValue(forKey: k) }
        for (k, v) in values.json { o[k] = v }
        o["meal"] = .bool(true)
        if values != entry.values { o["edited"] = .bool(true) }
        var changes: [MetricChange] = []
        for (key, unit, v) in [("calories", "kcal", values.calories), ("protein_g", "g", values.proteinG)] {
            let existing = entry.metricIds[key]
            switch (existing, v) {
            case (let id?, let x?) where x > 0: if x != (key == "calories" ? entry.values.calories : entry.values.proteinG) { changes.append(.update(id, x)) }
            case (let id?, _): changes.append(.delete(id))
            case (nil, let x?) where x > 0: changes.append(.insert(name: key, value: x, unit: unit))
            default: break
            }
        }
        let note = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (note.isEmpty ? entry.name : String(note.prefix(200)), .object(o), changes)
    }

    /// "Add estimate" on an entry logged without calories: the estimate's numbers and sources go onto that log.
    static func attach(_ entry: FoodDayEntry, items: [FoodReviewItem]) -> (data: JSONValue, metrics: [MetricChange])? {
        guard !items.isEmpty else { return nil }
        let total = items.map(\.values).reduce(FoodNutrients(calories: nil, proteinG: nil, carbsG: nil, fatG: nil), +)
        guard total.calories != nil else { return nil }
        var o = entry.log.data.object
        for (k, v) in total.json { o[k] = v }
        o["meal"] = .bool(true)
        o["estimated"] = .bool(items.allSatisfy(\.isEstimate))
        o["serving"] = .string(items.map { "\($0.name) \($0.servingText)" }.joined(separator: " + "))
        let sources = Array(Set(items.map(\.base.sourceName))).sorted()
        o["source_name"] = .string(sources.joined(separator: ", "))
        o["source"] = .string(items.count == 1 ? items[0].base.source : "mixed")
        o["confidence"] = .string(items.map(\.base.confidence).contains(.low) ? "low" : items.map(\.base.confidence).contains(.medium) ? "medium" : "high")
        var changes: [MetricChange] = []
        if entry.metricIds["calories"] == nil, let c = total.calories, c > 0 { changes.append(.insert(name: "calories", value: c, unit: "kcal")) }
        if entry.metricIds["protein_g"] == nil, let p = total.proteinG, p > 0 { changes.append(.insert(name: "protein_g", value: p, unit: "g")) }
        return (.object(o), changes)
    }
}

/// One-tap chips: foods logged recently and the ones logged most often (last 30 days).
enum FoodQuickPicks {
    struct Pick: Identifiable, Equatable, Sendable {
        var id: UUID { entry.id }
        let entry: FoodDayEntry
        let count: Int
    }

    static func picks(logs: [LogEntry], metrics: [Metric], now: Date = Date(), calendar: Calendar = .current, limit: Int = 8) -> [Pick] {
        let since = now.addingTimeInterval(-30 * 86_400)
        // Each day's entries (so values are paired the same way as the day view), only foods with calories.
        let days = Set(logs.filter { $0.loggedAt >= since && isFoodWithNumbers($0) }.map { calendar.startOfDay(for: $0.loggedAt) })
        var all: [FoodDayEntry] = []
        for d in days { all += FoodDay.entries(logs: logs, metrics: metrics, day: d, calendar: calendar) }
        var byName: [String: (latest: FoodDayEntry, count: Int)] = [:]
        for e in all where e.values.calories != nil {
            let key = e.name.lowercased()
            if let cur = byName[key] {
                byName[key] = (e.log.loggedAt > cur.latest.log.loggedAt ? e : cur.latest, cur.count + 1)
            } else {
                byName[key] = (e, 1)
            }
        }
        // Most often first, then most recent.
        return byName.values.sorted { a, b in
            a.count != b.count ? a.count > b.count : a.latest.log.loggedAt > b.latest.log.loggedAt
        }.prefix(limit).map { Pick(entry: $0.latest, count: $0.count) }
    }

    private static func isFoodWithNumbers(_ log: LogEntry) -> Bool { FoodDay.isFood(log) }
}
