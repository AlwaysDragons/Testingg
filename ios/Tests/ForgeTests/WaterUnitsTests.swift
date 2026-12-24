import XCTest
@testable import Forge

/// Water in fl oz when imperial is on; stored in ml as before (Phase 1 item 9).
final class WaterUnitsTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    func testConversions() {
        XCTAssertEqual(WaterUnits.display(ml: 236.5882365, imperial: true), 8, accuracy: 0.001)
        XCTAssertEqual(WaterUnits.toMl(16, imperial: true), 473.176473, accuracy: 0.001)
        XCTAssertEqual(WaterUnits.toMl(500, imperial: false), 500)
        XCTAssertEqual(WaterUnits.display(ml: WaterUnits.toMl(24, imperial: true), imperial: true), 24, accuracy: 0.0001)
        XCTAssertEqual(WaterUnits.text(ml: 1900, imperial: true), "64 fl oz")
        XCTAssertEqual(WaterUnits.text(ml: 1900, imperial: false), "1900 ml")
        XCTAssertEqual(WaterUnits.quickAmounts(imperial: true), [8, 16, 24])
        XCTAssertEqual(WaterUnits.quickAmounts(imperial: false), [250, 500, 750])
    }

    func testWaterTargetInOunces() {
        let t = Nutrition.Target(metric: "water_ml", label: "Water", unit: "ml", goal: 2500, today: 946.35)
        let oz = t.inDisplayUnits(imperial: true)
        XCTAssertEqual(oz.unit, "fl oz")
        XCTAssertEqual(oz.goal, 85)
        XCTAssertEqual(oz.today, 32)
        XCTAssertEqual(t.inDisplayUnits(imperial: false), t)
        let protein = Nutrition.Target(metric: "protein_g", label: "Protein", unit: "g", goal: 140, today: 80)
        XCTAssertEqual(protein.inDisplayUnits(imperial: true), protein)
    }

    func testNutritionHeroShowsOunces() {
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))!
        let area = Area(id: UUID(), name: "Nutrition", icon: nil, color: nil, kind: "custom",
                        config: .object(["targets": .object(["water_ml": .number(2500)])]),
                        sortOrder: 0, pinned: true, hidden: false, createdAt: now, updatedAt: now)
        let m = Metric(id: UUID(), areaId: area.id, name: "water_ml", value: 473.176473, unit: "ml", recordedAt: now, data: .object([:]), source: "app")
        let d = Summaries.AreaData(area: area, metrics: [m])
        let oz = Summaries.nutritionHero(d, now: now, calendar: cal, imperial: true)
        XCTAssertEqual(oz.value, "16")
        XCTAssertEqual(oz.label, "fl oz water today")
        XCTAssertEqual(oz.secondary, "of 85 fl oz water")
        let ml = Summaries.nutritionHero(d, now: now, calendar: cal, imperial: false)
        XCTAssertEqual(ml.label, "ml water today")
    }

    func testMetricHeroAndChartUnit() {
        let m = Metric(id: UUID(), areaId: UUID(), name: "water_ml", value: 710, unit: "ml", recordedAt: Date(), data: .object([:]), source: "app")
        XCTAssertEqual(Summaries.metricHero("water_ml", [m], imperial: true)?.value, "24 fl oz")
        XCTAssertEqual(Summaries.metricHero("water_ml", [m], imperial: false)?.value, "710 ml")
        let chart = ChartSeries.displayUnit("ml", lbs: true)
        XCTAssertEqual(chart.unit, "fl oz")
        XCTAssertEqual(710 * chart.scale, 24, accuracy: 0.1)
        XCTAssertEqual(ChartSeries.displayUnit("ml", lbs: false).unit, "ml")
    }

    /// Nutrition card on Health / Area: water shows in fl oz once, never converted twice.
    func testNutritionColumnConvertsWaterOnce() {
        let water = Nutrition.Target(metric: "water_ml", label: "Water", unit: "ml", goal: 2500, today: 946.35)
        XCTAssertEqual(NutritionSection.columnText(water, imperial: true).today, "32")
        XCTAssertEqual(NutritionSection.columnText(water, imperial: true).goal, "85 fl oz")
        XCTAssertEqual(NutritionSection.columnText(water, imperial: false).today, "946")
        XCTAssertEqual(NutritionSection.columnText(water, imperial: false).goal, "2500 ml")
        let protein = Nutrition.Target(metric: "protein_g", label: "Protein", unit: "g", goal: 140, today: 80)
        XCTAssertEqual(NutritionSection.columnText(protein, imperial: true).today, "80")
        XCTAssertEqual(NutritionSection.columnText(protein, imperial: true).goal, "140 g")
    }
}
