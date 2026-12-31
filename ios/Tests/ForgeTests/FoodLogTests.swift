import XCTest
@testable import Forge

/// Nutrition "Log food": review card math, what a logged food writes, day grouping, totals and edits.
final class FoodLogTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func at(_ h: Int, _ m: Int = 0, day: Int = 31) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }

    private let barJSON: JSONValue = .object([
        "text": .string("a hershey cookies and creme bar"), "name": .string("Hershey's Cookies 'n' Creme bar"), "brand": .string("Hershey's"),
        "servings": .number(1), "serving_label": .string("1 bar (1.55 oz, 43 g)"), "serving": .string("1 bar (1.55 oz, 43 g)"),
        "calories": .number(220), "protein_g": .number(2), "carbs_g": .number(28), "fat_g": .number(11), "fiber_g": .number(0),
        "sugar_g": .number(22), "sodium_mg": .number(110),
        "per_serving": .object(["calories": .number(220), "protein_g": .number(2), "carbs_g": .number(28), "fat_g": .number(11)]),
        "source": .string("label"), "source_name": .string("Hershey's label"), "confidence": .string("high"), "estimated": .bool(true),
    ])

    private func bar() -> FoodEstimateItem { FoodEstimateItem.from(barJSON)! }

    // MARK: Estimates in

    func testParsesServerReply() {
        let reply: JSONValue = .object([
            "items": .array([barJSON, .object(["name": .string("No calories")])]),
            "unresolved": .array([.object(["question": .string("What was the casserole?")])]),
            "meal": .string("snack"),
        ])
        let p = FoodEstimateItem.parse(reply)
        XCTAssertEqual(p.items.count, 1, "an item without calories is dropped, never filled in")
        XCTAssertEqual(p.items[0].values.calories, 220)
        XCTAssertEqual(p.items[0].confidence, .high)
        XCTAssertEqual(p.items[0].shortSource, "Hershey's label")
        XCTAssertEqual(p.questions, ["What was the casserole?"])
        XCTAssertEqual(p.meal, .snack)
    }

    // MARK: Review card math

    func testMultiplierScalesEveryValue() {
        var r = FoodReviewItem(bar())
        r.setMultiplier(2)
        XCTAssertEqual(r.values.calories, 440)
        XCTAssertEqual(r.values.proteinG, 4)
        XCTAssertEqual(r.values.fatG, 22)
        XCTAssertEqual(r.values.sodiumMg, 220)
        XCTAssertEqual(r.servingText, "2× 1 bar (1.55 oz, 43 g)")
        r.setMultiplier(0.5)
        XCTAssertEqual(r.values.calories, 110)
        XCTAssertEqual(r.values.carbsG, 14)
        r.setMultiplier(100)
        XCTAssertEqual(r.multiplier, FoodReviewItem.multiplierRange.upperBound)
    }

    func testTypedValueIsTheTotalAndKeepsFollowingThePortion() {
        var r = FoodReviewItem(bar())
        r.set(.calories, 250)           // the user read the label: 250 for this portion
        XCTAssertEqual(r.values.calories, 250)
        XCTAssertFalse(r.isEstimate)
        r.setMultiplier(2)
        XCTAssertEqual(r.values.calories, 500)
        r.set(.protein, 6)               // typed at 2×
        XCTAssertEqual(r.values.proteinG, 6)
        r.setMultiplier(1)
        XCTAssertEqual(r.values.proteinG, 3)
        r.set(.calories, nil)
        XCTAssertEqual(r.values.calories, 220, "cleared → back to the estimate")
        r.set(.fat, -5)
        XCTAssertEqual(r.values.fatG, 11, "a bad value is ignored")
    }

    // MARK: What gets written

    func testPlanMatchesTheServerShape() {
        var r = FoodReviewItem(bar())
        r.setMultiplier(2)
        let id = UUID(), group = UUID()
        let plan = FoodLogWrite.plan(r, id: id, slot: .snack, group: group)!
        XCTAssertEqual(plan.logId, id)
        XCTAssertEqual(plan.note, "Hershey's Cookies 'n' Creme bar")
        XCTAssertEqual(plan.data["meal"]?.bool, true)
        XCTAssertEqual(plan.data["calories"]?.double, 440)
        XCTAssertEqual(plan.data["servings"]?.double, 2)
        XCTAssertEqual(plan.data["estimated"]?.bool, true)
        XCTAssertEqual(plan.data["source"]?.string, "label")
        XCTAssertEqual(plan.data["meal_slot"]?.string, "snack")
        XCTAssertEqual(plan.data["per_serving"]?["calories"]?.double, 220)
        XCTAssertEqual(plan.metrics, [.init(name: "calories", value: 440, unit: "kcal"), .init(name: "protein_g", value: 4, unit: "g")])
        XCTAssertEqual(plan.metricData["meal_id"]?.string, id.uuidString.lowercased())
        // Zero-calorie drinks log the food but no metric.
        var water = FoodReviewItem(bar())
        water.set(.calories, 0)
        water.set(.protein, 0)
        XCTAssertEqual(FoodLogWrite.plan(water, slot: nil, group: nil)?.metrics, [])
    }

    // MARK: Day view

    private func log(_ note: String, _ date: Date, _ data: JSONValue = .emptyObject, id: UUID = UUID(), item: UUID? = nil) -> LogEntry {
        LogEntry(id: id, areaId: UUID(), itemId: item, note: note, data: data, loggedAt: date)
    }

    private func metric(_ name: String, _ v: Double, _ date: Date, mealId: UUID? = nil) -> Metric {
        Metric(id: UUID(), areaId: UUID(), name: name, value: v, unit: name == "calories" ? "kcal" : "g", recordedAt: date,
               data: mealId.map { .object(["meal_id": .of($0)]) } ?? .emptyObject, source: "ai")
    }

    func testEntriesGroupsAndTotals() {
        let barId = UUID(), chipsId = UUID(), eggsId = UUID()
        let logs = [
            log("Eggs", at(8), .object(["meal": .bool(true), "calories": .number(144), "protein_g": .number(12.6), "carbs_g": .number(0.8), "fat_g": .number(9.6)]), id: eggsId),
            log("Hershey's bar", at(15, 10), .object(["meal": .bool(true), "calories": .number(220), "protein_g": .number(2), "carbs_g": .number(28), "fat_g": .number(11), "estimated": .bool(true)]), id: barId),
            log("Lay's", at(15, 10), .object(["meal": .bool(true), "calories": .number(150), "protein_g": .number(2), "meal_slot": .string("snack")]), id: chipsId),
            log("Creatine", at(9), .object(["supplement": .string("Creatine")])),
            log("Yesterday's dinner", at(19, day: 30), .object(["meal": .bool(true), "calories": .number(800)])),
        ]
        let metrics = [
            metric("calories", 144, at(8), mealId: eggsId), metric("protein_g", 12.6, at(8), mealId: eggsId),
            metric("calories", 220, at(15, 10), mealId: barId), metric("protein_g", 2, at(15, 10), mealId: barId),
            metric("calories", 150, at(15, 10), mealId: chipsId), metric("protein_g", 2, at(15, 10), mealId: chipsId),
            metric("calories", 300, at(12)),   // typed in the Log nutrition sheet without a meal
        ]
        let entries = FoodDay.entries(logs: logs, metrics: metrics, day: at(12), calendar: cal)
        XCTAssertEqual(entries.map(\.name), ["Eggs", "Hershey's bar", "Lay's"], "supplements and other days are left out")
        XCTAssertEqual(entries[1].slot, .lunch)
        XCTAssertEqual(entries[2].slot, .snack, "a slot that was said wins over the time")
        XCTAssertTrue(entries[1].estimated)
        XCTAssertEqual(entries[1].metricIds.count, 2)
        let groups = FoodDay.groups(entries)
        XCTAssertEqual(groups.map(\.slot), [.breakfast, .lunch, .snack])
        XCTAssertEqual(groups[1].total.calories, 220)
        let t = FoodDay.totals(entries: entries, metrics: metrics, day: at(12), calendar: cal)
        XCTAssertEqual(t.calories, 814, "rings count every calorie metric, once")
        XCTAssertEqual(t.proteinG ?? 0, 16.6, accuracy: 0.001)
        XCTAssertEqual(t.carbsG ?? 0, 28.8, accuracy: 0.001)
        XCTAssertEqual(FoodDay.unlabeledCalories(entries: entries, metrics: metrics, day: at(12), calendar: cal), 300)
    }

    func testDayBoundaryFollowsTheCalendarTimeZone() {
        // 11:30 PM in Chicago is the next day in UTC: it belongs to the 31st here.
        let late = at(23, 30)
        let logs = [log("Late snack", late, .object(["meal": .bool(true), "calories": .number(200)]))]
        XCTAssertEqual(FoodDay.entries(logs: logs, metrics: [], day: at(9), calendar: cal).count, 1)
        XCTAssertEqual(FoodDay.entries(logs: logs, metrics: [], day: at(9, day: 30), calendar: cal).count, 0)
    }

    func testOlderMealsPairWithTheirMetricsOnceAndChatNotesWithoutCaloriesAskForAnEstimate() {
        // An older meal: protein and calories metrics written a moment before the note, no meal_id.
        let older = log("Chicken bowl", at(12, 1), .object(["meal": .bool(true)]))
        // What the assistant used to write: a plain note, no numbers.
        let chat1 = log("Hershey's Cookies 'n' Creme bar", at(14, 0))
        let chat2 = log("Bag of BBQ Lay's", at(14, 0))
        let metrics = [metric("calories", 650, at(12)), metric("protein_g", 45, at(12))]
        let entries = FoodDay.entries(logs: [older, chat1, chat2], metrics: metrics, day: at(12), calendar: cal)
        XCTAssertEqual(entries[0].values.calories, 650)
        XCTAssertEqual(entries[0].metricIds.count, 2)
        XCTAssertTrue(entries[1].missingCalories)
        XCTAssertTrue(entries[2].missingCalories)
        XCTAssertEqual(FoodDay.unlabeledCalories(entries: entries, metrics: metrics, day: at(12), calendar: cal), 0, "not counted twice")
    }

    func testAttachEstimateToAnEntryWithoutCalories() {
        let chat = log("Hershey's Cookies 'n' Creme bar", at(14))
        let entry = FoodDay.entries(logs: [chat], metrics: [], day: at(14), calendar: cal)[0]
        let out = FoodEntryEdit.attach(entry, items: [FoodReviewItem(bar())])!
        XCTAssertEqual(out.data["calories"]?.double, 220)
        XCTAssertEqual(out.data["meal"]?.bool, true)
        XCTAssertEqual(out.data["source_name"]?.string, "Hershey's label")
        XCTAssertEqual(out.metrics, [.insert(name: "calories", value: 220, unit: "kcal"), .insert(name: "protein_g", value: 2, unit: "g")])
        XCTAssertNil(FoodEntryEdit.attach(entry, items: []))
    }

    func testEditUpdatesInsertsAndDeletesTheRightMetrics() {
        let id = UUID()
        let l = log("Bar", at(15), .object(["meal": .bool(true), "calories": .number(220), "protein_g": .number(2)]), id: id)
        let kcal = metric("calories", 220, at(15), mealId: id), protein = metric("protein_g", 2, at(15), mealId: id)
        let entry = FoodDay.entries(logs: [l], metrics: [kcal, protein], day: at(15), calendar: cal)[0]
        let edit = FoodEntryEdit.plan(entry, name: "Bar (king size)", values: FoodNutrients(calories: 370, proteinG: nil, carbsG: 47, fatG: 18))
        XCTAssertEqual(edit.note, "Bar (king size)")
        XCTAssertEqual(edit.data["calories"]?.double, 370)
        XCTAssertNil(edit.data["protein_g"])
        XCTAssertEqual(edit.data["edited"]?.bool, true)
        XCTAssertEqual(edit.metrics, [.update(kcal.id, 370), .delete(protein.id)])
        // Unchanged values touch nothing.
        XCTAssertEqual(FoodEntryEdit.plan(entry, name: "Bar", values: entry.values).metrics, [])
    }

    func testAgainCopiesTheEntryWithItsOwnNumbers() {
        let l = log("Bar", at(15), .object(["meal": .bool(true), "calories": .number(220), "protein_g": .number(2), "entry_group": .string("g"), "source": .string("label")]))
        let entry = FoodDay.entries(logs: [l], metrics: [], day: at(15), calendar: cal)[0]
        let p = FoodLogWrite.again(entry)
        XCTAssertNotEqual(p.logId, entry.id)
        XCTAssertEqual(p.data["repeated_from"]?.string, entry.id.uuidString.lowercased())
        XCTAssertNil(p.data["entry_group"])
        XCTAssertEqual(p.data["source"]?.string, "label")
        XCTAssertEqual(p.metrics.map(\.value), [220, 2])
    }

    func testQuickPicksMostOftenThenNewest() {
        var logs: [LogEntry] = []
        for d in [28, 29, 30] { logs.append(log("Protein shake", at(7, day: d), .object(["meal": .bool(true), "calories": .number(120)]))) }
        logs.append(log("Big Mac", at(13, day: 30), .object(["meal": .bool(true), "calories": .number(590)])))
        logs.append(log("Note without numbers", at(13, day: 30)))
        let picks = FoodQuickPicks.picks(logs: logs, metrics: [], now: at(20), calendar: cal)
        XCTAssertEqual(picks.map(\.entry.name), ["Protein shake", "Big Mac"])
        XCTAssertEqual(picks[0].count, 3)
    }

    func testMealSlotByTime() {
        XCTAssertEqual(MealSlot.at(at(7), calendar: cal), .breakfast)
        XCTAssertEqual(MealSlot.at(at(12), calendar: cal), .lunch)
        XCTAssertEqual(MealSlot.at(at(16), calendar: cal), .snack)
        XCTAssertEqual(MealSlot.at(at(19), calendar: cal), .dinner)
        XCTAssertEqual(MealSlot.at(at(23), calendar: cal), .snack)
    }

    func testLineAndFormatting() {
        XCTAssertEqual(FoodNutrients(calories: 1220, proteinG: 2.5, carbsG: 28, fatG: 11).line, "1,220 kcal · P 2.5 · C 28 · F 11")
        XCTAssertEqual(FoodFormat.multiplier(0.5), "0.5×")
        XCTAssertEqual(FoodFormat.multiplier(2), "2×")
    }
}
