import XCTest
@testable import Forge

/// "Snap food": parsing and validating the AI's JSON reply, portions, and what gets logged.
final class FoodPhotoEstimateTests: XCTestCase {
    private func estimate(_ reply: String, file: StaticString = #filePath, line: UInt = #line) -> FoodPhotoEstimate? {
        guard case .estimate(let e) = FoodPhotoEstimate.parse(reply) else {
            XCTFail("expected an estimate", file: file, line: line)
            return nil
        }
        return e
    }

    func testParsesFullReply() {
        let reply = """
        {"name": "Chicken rice bowl", "items": [{"name": "Grilled chicken", "portion": "150 g", "calories": 250, "protein_g": 46, "carbs_g": 0, "fat_g": 6},
        {"name": "White rice", "portion": "1 cup", "calories": 205, "protein_g": 4, "carbs_g": 45, "fat_g": 0.4}],
        "calories": 455, "protein_g": 50, "carbs_g": 45, "fat_g": 6.4, "confidence": "medium", "note": "Oil not visible"}
        """
        guard let e = estimate(reply) else { return }
        XCTAssertEqual(e.name, "Chicken rice bowl")
        XCTAssertEqual(e.items.count, 2)
        XCTAssertEqual(e.items[0].portion, "150 g")
        XCTAssertEqual(e.calories, 455)
        XCTAssertEqual(e.proteinG, 50)
        XCTAssertEqual(e.carbsG, 45)
        XCTAssertEqual(e.fatG, 6.4)
        XCTAssertEqual(e.confidence, .medium)
        XCTAssertEqual(e.note, "Oil not visible")
    }

    func testToleratesCodeFenceAndProse() {
        let reply = "Here you go:\n```json\n{\"name\": \"Apple\", \"calories\": 95, \"protein_g\": 0.5}\n```"
        guard let e = estimate(reply) else { return }
        XCTAssertEqual(e.name, "Apple")
        XCTAssertEqual(e.calories, 95)
        XCTAssertEqual(e.proteinG, 0.5)
        XCTAssertNil(e.carbsG, "missing values stay empty, never made up")
        XCTAssertNil(e.fatG)
        XCTAssertNil(e.confidence)
    }

    func testNumbersAsStrings() {
        guard let e = estimate(#"{"name": "Pizza slice", "calories": "~285 kcal", "protein_g": "12g", "carbs_g": "36", "fat_g": "10,5"}"#) else { return }
        XCTAssertEqual(e.calories, 285)
        XCTAssertEqual(e.proteinG, 12)
        XCTAssertEqual(e.carbsG, 36)
        XCTAssertEqual(e.fatG, 10.5)
    }

    func testTotalsFromItemsWhenMissing() {
        let reply = #"{"name": "Snack", "items": [{"name": "A", "calories": 100, "protein_g": 5}, {"name": "B", "calories": 50}]}"#
        guard let e = estimate(reply) else { return }
        XCTAssertEqual(e.calories, 150)
        XCTAssertNil(e.proteinG, "not every item had protein, so no total is guessed")
    }

    func testNameFromItemsWhenMissing() {
        guard let e = estimate(#"{"items": [{"name": "Eggs", "calories": 140}, {"name": "Toast", "calories": 80}]}"#) else { return }
        XCTAssertEqual(e.name, "Eggs, Toast")
        XCTAssertEqual(e.calories, 220)
    }

    func testNotFood() {
        XCTAssertEqual(FoodPhotoEstimate.parse(#"{"not_food": true, "reason": "A photo of a keyboard"}"#), .notFood("A photo of a keyboard"))
        XCTAssertEqual(FoodPhotoEstimate.parse(#"{"not_food": true}"#), .notFood(nil))
    }

    func testUnreadable() {
        XCTAssertEqual(FoodPhotoEstimate.parse("I think this is about 500 calories."), .unreadable)
        XCTAssertEqual(FoodPhotoEstimate.parse(""), .unreadable)
        XCTAssertEqual(FoodPhotoEstimate.parse("{not json}"), .unreadable)
        XCTAssertEqual(FoodPhotoEstimate.parse(#"{"name": "Salad"}"#), .unreadable, "no calories at all")
        XCTAssertEqual(FoodPhotoEstimate.parse(#"{"name": "Salad", "calories": 0}"#), .unreadable)
        XCTAssertEqual(FoodPhotoEstimate.parse(#"{"name": "Salad", "calories": true}"#), .unreadable, "a bool is not a number")
    }

    func testOutOfRangeValuesAreDropped() {
        XCTAssertEqual(FoodPhotoEstimate.parse(#"{"name": "Feast", "calories": 25000}"#), .unreadable)
        XCTAssertEqual(FoodPhotoEstimate.parse(#"{"name": "Bad", "calories": -200}"#), .unreadable)
        guard let e = estimate(#"{"name": "Shake", "calories": 400, "protein_g": 900, "fat_g": -3, "carbs_g": "lots"}"#) else { return }
        XCTAssertNil(e.proteinG)
        XCTAssertNil(e.fatG)
        XCTAssertNil(e.carbsG)
    }

    func testConfidenceForms() {
        XCTAssertEqual(FoodPhotoEstimate.Confidence.parse("High"), .high)
        XCTAssertEqual(FoodPhotoEstimate.Confidence.parse(0.2), .low)
        XCTAssertEqual(FoodPhotoEstimate.Confidence.parse(0.6), .medium)
        XCTAssertEqual(FoodPhotoEstimate.Confidence.parse("85%"), .high)
        XCTAssertEqual(FoodPhotoEstimate.Confidence.parse(70), .medium)
        XCTAssertNil(FoodPhotoEstimate.Confidence.parse("sure"))
        XCTAssertNil(FoodPhotoEstimate.Confidence.parse(nil))
    }

    func testPortionScaling() {
        guard let e = estimate(#"{"name": "Bowl", "calories": 600, "protein_g": 40, "fat_g": 20}"#) else { return }
        let half = e.scaled(by: 0.5)
        XCTAssertEqual(half.calories, 300)
        XCTAssertEqual(half.proteinG, 20)
        XCTAssertEqual(half.fatG, 10)
        XCTAssertNil(half.carbsG)
        XCTAssertEqual(e.scaled(by: 10).calories, 2400, "kept within 4×")
        XCTAssertEqual(e.scaled(by: 0).calories, 150, "kept at 0.25× or more")
        XCTAssertEqual(FoodPhotoEstimate.portionLabel(1), "1×")
        XCTAssertEqual(FoodPhotoEstimate.portionLabel(1.5), "1.5×")
        XCTAssertEqual(FoodPhotoEstimate.portionLabel(0.25), "0.25×")
    }

    func testFieldText() {
        XCTAssertEqual(FoodPhotoEstimate.fieldText(nil), "")
        XCTAssertEqual(FoodPhotoEstimate.fieldText(12.6), "13")
        XCTAssertEqual(FoodPhotoEstimate.fieldText(450), "450")
    }

    func testLogPlanUsesExistingMealShape() {
        let plan = FoodPhotoLog.plan(name: " Chicken bowl ", calories: 455.4, protein: 50, carbs: 45, fat: 6.4, confidence: .medium, aiEstimated: true)
        XCTAssertEqual(plan?.note, "Chicken bowl")
        XCTAssertEqual(plan?.metrics, [RecentMeals.Entry(name: "protein_g", value: 50, unit: "g"),
                                       RecentMeals.Entry(name: "calories", value: 455, unit: "kcal")])
        let data = plan?.data
        XCTAssertEqual(data?["meal"]?.bool, true, "shows in Recent meals")
        XCTAssertEqual(data?["protein_g"]?.double, 50)
        XCTAssertEqual(data?["calories"]?.double, 455)
        XCTAssertEqual(data?["carbs_g"]?.double, 45)
        XCTAssertEqual(data?["fat_g"]?.double, 6)
        XCTAssertEqual(data?["source"]?.string, "photo")
        XCTAssertEqual(data?["ai_estimated"]?.bool, true)
        XCTAssertEqual(data?["estimated"]?.bool, true)
        XCTAssertEqual(data?["source_name"]?.string, "Photo estimate")
        XCTAssertEqual(data?["confidence"]?.string, "medium")
    }

    func testLogPlanManualAndEmpty() {
        let manual = FoodPhotoLog.plan(name: "", calories: 300, protein: nil, carbs: nil, fat: nil, confidence: nil, aiEstimated: false)
        XCTAssertEqual(manual?.note, "Meal")
        XCTAssertEqual(manual?.metrics.map(\.name), ["calories"])
        XCTAssertNil(manual?.data["ai_estimated"])
        XCTAssertNil(FoodPhotoLog.plan(name: "  ", calories: nil, protein: nil, carbs: nil, fat: nil, confidence: nil, aiEstimated: false))
        let tooBig = FoodPhotoLog.plan(name: "x", calories: 99_999, protein: 2_000, carbs: nil, fat: nil, confidence: nil, aiEstimated: false)
        XCTAssertEqual(tooBig?.metrics, [], "out-of-range values are not logged")
    }
}
