import Foundation

// Pure logic for "Snap food": the instruction sent with the photo, strict parsing and validation of
// the AI's JSON reply, portion scaling, and what gets logged. Nothing here makes up a number: a value
// the reply didn't give (or gave out of range) stays empty for the user to fill in.

/// One food in the photo, as the AI estimated it.
struct FoodPhotoItem: Equatable, Sendable {
    var name: String
    var portion: String?
    var calories: Double?
    var proteinG: Double?
    var carbsG: Double?
    var fatG: Double?
}

/// The AI's estimate of a whole meal from a photo.
struct FoodPhotoEstimate: Equatable, Sendable {
    enum Confidence: String, Equatable, Sendable {
        case low, medium, high

        var label: String {
            switch self {
            case .low: return "Low confidence"
            case .medium: return "Medium confidence"
            case .high: return "High confidence"
            }
        }

        /// "high" / "Medium" / 0.8 / "80%" → a level; anything else nil.
        static func parse(_ any: Any?) -> Confidence? {
            if let s = any as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if let c = Confidence(rawValue: t) { return c }
                if t.hasSuffix("%"), let n = FoodPhotoEstimate.number(String(t.dropLast())) { return fromFraction(n / 100) }
                if let n = FoodPhotoEstimate.number(t) { return fromFraction(n > 1 ? n / 100 : n) }
                return nil
            }
            if let n = FoodPhotoEstimate.number(any) { return fromFraction(n > 1 ? n / 100 : n) }
            return nil
        }

        static func fromFraction(_ f: Double) -> Confidence? {
            guard f.isFinite, f >= 0, f <= 1 else { return nil }
            return f < 0.4 ? .low : (f < 0.75 ? .medium : .high)
        }
    }

    /// What the photo reply turned out to be.
    enum Outcome: Equatable, Sendable {
        case estimate(FoodPhotoEstimate)
        /// The AI said there's no food in the photo (its reason, if it gave one).
        case notFood(String?)
        /// The reply wasn't usable JSON, or had no believable calories.
        case unreadable
    }

    var name: String
    var items: [FoodPhotoItem]
    var calories: Double
    var proteinG: Double?
    var carbsG: Double?
    var fatG: Double?
    var confidence: Confidence?
    var note: String?

    // MARK: - Limits

    /// Largest believable value for one meal. Above it (or below zero) a value is dropped, not clamped.
    static let limits: (calories: Double, protein: Double, carbs: Double, fat: Double) = (5_000, 400, 1_000, 500)

    // MARK: - Prompt

    /// Sent with the photo. Asks for JSON only, and for no tool use (the assistant endpoint has tools).
    static let instruction = """
    Estimate the nutrition of the food in this photo. This is only a question: do NOT call any tools, do NOT log, save or change anything.
    Reply with ONE JSON object and nothing else (no markdown, no prose), in exactly this shape:
    {"name": "short meal name", "items": [{"name": "food", "portion": "e.g. 1 cup", "calories": 0, "protein_g": 0, "carbs_g": 0, "fat_g": 0}], "calories": 0, "protein_g": 0, "carbs_g": 0, "fat_g": 0, "confidence": "low|medium|high", "note": "one short caveat or null"}
    Numbers are your best estimate for the whole visible portion, as plain numbers (kcal and grams). If there is no food in the photo, reply {"not_food": true, "reason": "what you see"}.
    """

    // MARK: - Parsing

    /// Parses the AI's reply. Tolerates code fences or a sentence around the object; nothing else.
    static func parse(_ reply: String) -> Outcome {
        guard let json = jsonObject(in: reply),
              let data = json.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .unreadable }

        if let nf = obj["not_food"] as? Bool, nf {
            return .notFood(text(obj["reason"]))
        }

        let items: [FoodPhotoItem] = ((obj["items"] as? [Any]) ?? []).compactMap { any in
            guard let o = any as? [String: Any], let name = text(o["name"]) else { return nil }
            return FoodPhotoItem(name: name, portion: text(o["portion"]),
                                 calories: value(o["calories"] ?? o["kcal"], max: limits.calories),
                                 proteinG: value(o["protein_g"] ?? o["protein"], max: limits.protein),
                                 carbsG: value(o["carbs_g"] ?? o["carbs"], max: limits.carbs),
                                 fatG: value(o["fat_g"] ?? o["fat"], max: limits.fat))
        }

        // Totals: the reply's own, else the items' sum when every item has that value.
        func total(_ keys: [String], max: Double, _ path: KeyPath<FoodPhotoItem, Double?>) -> Double? {
            for k in keys { if let v = value(obj[k], max: max) { return v } }
            let parts = items.map { $0[keyPath: path] }
            guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
            let sum = parts.compactMap { $0 }.reduce(0, +)
            return sum <= max ? sum : nil
        }

        guard let calories = total(["calories", "kcal", "total_calories"], max: limits.calories, \.calories), calories > 0 else {
            return .unreadable
        }
        let name = text(obj["name"]) ?? (items.isEmpty ? nil : items.map(\.name).joined(separator: ", "))
        return .estimate(FoodPhotoEstimate(
            name: String((name ?? "Meal").prefix(200)),
            items: items,
            calories: calories,
            proteinG: total(["protein_g", "protein"], max: limits.protein, \.proteinG),
            carbsG: total(["carbs_g", "carbs"], max: limits.carbs, \.carbsG),
            fatG: total(["fat_g", "fat"], max: limits.fat, \.fatG),
            confidence: Confidence.parse(obj["confidence"]),
            note: text(obj["note"])))
    }

    /// The outermost `{ ... }` in the text (after stripping code fences), or nil.
    static func jsonObject(in reply: String) -> String? {
        var t = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard let start = t.firstIndex(of: "{"), let end = t.lastIndex(of: "}"), start < end else { return nil }
        return String(t[start...end])
    }

    /// A trimmed non-empty string, else nil ("null" text counts as nothing).
    static func text(_ any: Any?) -> String? {
        guard let s = (any as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s.lowercased() != "null" else { return nil }
        return s
    }

    /// A number from JSON: a real number (not a bool), or a string that starts with one ("450", "~450 kcal", "32g").
    static func number(_ any: Any?) -> Double? {
        if let n = any as? NSNumber {
            guard CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        guard let s = any as? String else { return nil }
        var digits = ""
        var started = false
        for ch in s.trimmingCharacters(in: .whitespaces) {
            if ch.isASCII, ch.isNumber || (ch == "." && started) || (ch == "," && started) {
                digits.append(ch == "," ? "." : ch)
                started = true
            } else if started {
                break
            } else if ch == "~" || ch == "≈" || ch == " " {
                continue
            } else {
                return nil   // "-5", "about 400": not a plain number
            }
        }
        guard let d = Double(digits), d.isFinite else { return nil }
        return d
    }

    /// A value within 0...max, else nil.
    static func value(_ any: Any?, max: Double) -> Double? {
        guard let v = number(any), v >= 0, v <= max else { return nil }
        return v
    }

    // MARK: - Portions

    /// Allowed portion multipliers ("I ate half of it", "two of these").
    static let portionRange: ClosedRange<Double> = 0.25...4
    static let portionStep: Double = 0.25

    /// The estimate with every number multiplied by `portion` (kept within the range above).
    func scaled(by portion: Double) -> FoodPhotoEstimate {
        let p = min(Self.portionRange.upperBound, max(Self.portionRange.lowerBound, portion.isFinite ? portion : 1))
        var e = self
        e.calories = calories * p
        e.proteinG = proteinG.map { $0 * p }
        e.carbsG = carbsG.map { $0 * p }
        e.fatG = fatG.map { $0 * p }
        return e
    }

    /// "1×", "0.5×", "1.25×".
    static func portionLabel(_ p: Double) -> String {
        let s = p == p.rounded() ? String(Int(p)) : String(format: "%g", p)
        return s + "×"
    }

    /// A number as it goes in an editable field: whole kcal / grams, "" when unknown.
    static func fieldText(_ v: Double?) -> String {
        guard let v, v.isFinite, v >= 0 else { return "" }
        return String(Int(v.rounded()))
    }
}

/// What "Log meal" writes, through the same path as the Log nutrition sheet: protein and calories as
/// metrics (they count toward the daily goals), then one meal log that keeps every number so Recent
/// meals can repeat it.
enum FoodPhotoLog {
    struct Plan: Equatable {
        var metrics: [RecentMeals.Entry]
        var note: String
        var data: JSONValue
    }

    /// The typed values (already validated) as a plan; nil when there's nothing to log.
    static func plan(name: String, calories: Double?, protein: Double?, carbs: Double?, fat: Double?,
                     confidence: FoodPhotoEstimate.Confidence?, aiEstimated: Bool) -> Plan? {
        func ok(_ v: Double?, _ max: Double) -> Double? {
            guard let v, v.isFinite, v > 0, v <= max else { return nil }
            return v
        }
        let c = ok(calories, FoodPhotoEstimate.limits.calories)
        let p = ok(protein, FoodPhotoEstimate.limits.protein)
        let cb = ok(carbs, FoodPhotoEstimate.limits.carbs)
        let f = ok(fat, FoodPhotoEstimate.limits.fat)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard c != nil || p != nil || cb != nil || f != nil || !trimmed.isEmpty else { return nil }

        var metrics: [RecentMeals.Entry] = []
        if let p { metrics.append(RecentMeals.Entry(name: "protein_g", value: p.rounded(), unit: "g")) }
        if let c { metrics.append(RecentMeals.Entry(name: "calories", value: c.rounded(), unit: "kcal")) }

        var data = RecentMeals.logData(protein: p?.rounded(), calories: c?.rounded())
        if let cb { data = data.setting("carbs_g", .number(cb.rounded())) }
        if let f { data = data.setting("fat_g", .number(f.rounded())) }
        data = data.setting("source", .string("photo"))
        if aiEstimated {
            // Same keys as typed and chat foods (FoodLogModel), so the day view shows "est." and the source.
            data = data.setting("ai_estimated", .bool(true)).setting("estimated", .bool(true)).setting("source_name", .string("Photo estimate"))
        }
        if let confidence { data = data.setting("confidence", .string(confidence.rawValue)) }
        return Plan(metrics: metrics, note: String((trimmed.isEmpty ? "Meal" : trimmed).prefix(200)), data: data)
    }
}
