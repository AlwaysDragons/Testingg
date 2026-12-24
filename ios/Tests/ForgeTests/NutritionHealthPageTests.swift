import XCTest
@testable import Forge

/// Nutrition page (goal progress, goal edits, recent meals + repeat, water units) and Health page logic.
final class NutritionHealthPageTests: XCTestCase {
    private let area = UUID()
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func log(_ note: String?, at: Date, data: JSONValue) -> LogEntry {
        LogEntry(id: UUID(), areaId: area, itemId: nil, note: note, data: data, loggedAt: at)
    }

    private func metric(_ name: String, _ value: Double, at: Date) -> Metric {
        Metric(id: UUID(), areaId: area, name: name, value: value, unit: nil, recordedAt: at, data: .emptyObject, source: "manual")
    }

    // MARK: Goal progress

    func testGoalProgressMath() {
        let half = NutritionGoals.progress(today: 1250, goal: 2500)
        XCTAssertEqual(half.fraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(half.remaining, 1250)
        XCTAssertEqual(half.percent, 50)
        XCTAssertFalse(half.isMet)

        let over = NutritionGoals.progress(today: 3000, goal: 2400)
        XCTAssertEqual(over.fraction, 1)            // ring stays full
        XCTAssertEqual(over.remaining, 0)
        XCTAssertEqual(over.percent, 125)           // but the percent shows the overshoot
        XCTAssertTrue(over.isMet)

        let exact = NutritionGoals.progress(today: 140, goal: 140)
        XCTAssertTrue(exact.isMet)

        let noGoal = NutritionGoals.progress(today: 500, goal: 0)
        XCTAssertEqual(noGoal.fraction, 0)
        XCTAssertNil(noGoal.remaining)
        XCTAssertNil(noGoal.percent)
        XCTAssertFalse(noGoal.isMet)

        XCTAssertEqual(NutritionGoals.progress(today: -10, goal: 100).fraction, 0)
        XCTAssertEqual(NutritionGoals.progress(today: 10, goal: .infinity).fraction, 0)
    }

    func testParseGoal() {
        XCTAssertEqual(NutritionGoals.parseGoal(" 150 ", metric: "protein_g"), 150)
        XCTAssertEqual(NutritionGoals.parseGoal("2,5", metric: "water_ml"), 2.5)
        XCTAssertNil(NutritionGoals.parseGoal("0", metric: "calories"))
        XCTAssertNil(NutritionGoals.parseGoal("-5", metric: "calories"))
        XCTAssertNil(NutritionGoals.parseGoal("abc", metric: "calories"))
        XCTAssertNil(NutritionGoals.parseGoal("nan", metric: "calories"))
        XCTAssertNil(NutritionGoals.parseGoal("25000", metric: "protein_g"))   // over the limit
    }

    func testGoalEditsKeepOtherConfig() {
        let config = JSONValue.object([
            "targets": .object(["water_ml": .number(2500), "protein_g": .number(140), "calories": .number(2400)]),
            "supplements": .array([.string("Creatine")]),
        ])
        let new = NutritionGoals.config(config, setting: ["protein_g": 180, "calories": 0])   // 0 is ignored
        XCTAssertEqual(new["targets"]?["protein_g"]?.double, 180)
        XCTAssertEqual(new["targets"]?["water_ml"]?.double, 2500)
        XCTAssertEqual(new["targets"]?["calories"]?.double, 2400)
        XCTAssertEqual(new["supplements"]?.array.first?.string, "Creatine")
        // And the existing targets reader picks the new goal up.
        let targets = Nutrition.targets(config: new, metrics: [])
        XCTAssertEqual(targets.first { $0.metric == "protein_g" }?.goal, 180)
    }

    // MARK: Recent meals + repeat

    func testRecentMealsNewestFirstDedupedWithOwnValues() {
        let logs = [
            log("Chicken bowl", at: t0, data: RecentMeals.logData(protein: 40, calories: 650)),
            log("chicken bowl ", at: t0.addingTimeInterval(3600), data: RecentMeals.logData(protein: 45, calories: 700)),
            log("Oats", at: t0.addingTimeInterval(1800), data: RecentMeals.logData(protein: nil, calories: 350)),
            log("Creatine", at: t0.addingTimeInterval(60), data: .object(["supplement": .string("Creatine")])),   // not a meal
            log("   ", at: t0.addingTimeInterval(90), data: RecentMeals.logData(protein: 10, calories: nil)),       // no name
        ]
        let meals = RecentMeals.recent(logs: logs, metrics: [])
        XCTAssertEqual(meals.map(\.note), ["chicken bowl", "Oats"])
        XCTAssertEqual(meals[0].proteinG, 45)
        XCTAssertEqual(meals[0].calories, 700)
        XCTAssertNil(meals[1].proteinG)
        XCTAssertEqual(meals[1].detail, "350 kcal")
        XCTAssertEqual(RecentMeals.recent(logs: logs, metrics: [], limit: 1).count, 1)
    }

    func testOlderMealPairsWithMetricsLoggedWithIt() {
        // The old sheet saved protein, then calories, then the note (no numbers on the log).
        let meal = log("Burrito", at: t0, data: .object(["meal": .bool(true)]))
        let metrics = [
            metric("protein_g", 35, at: t0.addingTimeInterval(-3)),
            metric("calories", 900, at: t0.addingTimeInterval(-1)),
            metric("protein_g", 99, at: t0.addingTimeInterval(-3600)),    // an earlier meal: too far away
            metric("calories", 500, at: t0.addingTimeInterval(600)),      // a later one
        ]
        let m = RecentMeals.recent(logs: [meal], metrics: metrics)[0]
        XCTAssertEqual(m.proteinG, 35)
        XCTAssertEqual(m.calories, 900)

        // Nothing logged nearby: no number is made up.
        let lone = RecentMeals.recent(logs: [meal], metrics: [metric("protein_g", 99, at: t0.addingTimeInterval(-3600))])[0]
        XCTAssertNil(lone.proteinG)
        XCTAssertNil(lone.calories)
        XCTAssertNil(lone.detail)
    }

    func testRepeatMealWritesOnlyWhatItHad() {
        let full = RecentMeals.Meal(id: UUID(), note: "Chicken bowl", proteinG: 40, calories: 650, loggedAt: t0)
        let plan = RecentMeals.repeatEntries(full)
        XCTAssertEqual(plan.metrics, [RecentMeals.Entry(name: "protein_g", value: 40, unit: "g"),
                                      RecentMeals.Entry(name: "calories", value: 650, unit: "kcal")])
        XCTAssertEqual(plan.note, "Chicken bowl")
        XCTAssertEqual(plan.data["meal"]?.bool, true)
        XCTAssertEqual(plan.data["protein_g"]?.double, 40)
        XCTAssertEqual(plan.data["calories"]?.double, 650)
        XCTAssertEqual(plan.data["repeated_from"]?.string, full.id.uuidString.lowercased())

        let noteOnly = RecentMeals.Meal(id: UUID(), note: "Salad", proteinG: nil, calories: nil, loggedAt: t0)
        let p2 = RecentMeals.repeatEntries(noteOnly)
        XCTAssertTrue(p2.metrics.isEmpty)
        XCTAssertNil(p2.data["protein_g"])
        XCTAssertNil(p2.data["calories"])

        // A repeated meal is itself a recent meal with the same numbers (repeat again works).
        let relogged = log(p2.note, at: t0.addingTimeInterval(60), data: plan.data)
        let again = RecentMeals.recent(logs: [relogged], metrics: [])[0]
        XCTAssertEqual(again.proteinG, 40)
        XCTAssertEqual(again.calories, 650)
    }

    // MARK: Water units

    func testWaterAmounts() {
        XCTAssertEqual(WaterAmount.text(ml: 750, imperial: false), "750 ml")
        XCTAssertEqual(WaterAmount.text(ml: 2500, imperial: true), "85 fl oz")
        XCTAssertEqual(WaterAmount.number(ml: 236.6, imperial: true), "8")
        XCTAssertEqual(WaterAmount.quickAmounts(imperial: false).map { $0.ml }, [250, 500, 750])
        XCTAssertEqual(WaterAmount.quickAmounts(imperial: true).map { $0.ml }, [237, 473, 710])
        XCTAssertEqual(WaterAmount.quickAmounts(imperial: true).first?.label, "+8 fl oz")
        XCTAssertEqual(WaterAmount.goalMl(64, imperial: true), 1893)
        XCTAssertEqual(WaterAmount.goalMl(2000, imperial: false), 2000)
    }

    /// WaterAmount is an alias over WaterUnits: every screen shows the same number for the same water.
    func testWaterAmountMatchesWaterUnits() {
        for ml in [0.0, 150, 236.6, 999, 1900, 2500, 4321] {
            for imperial in [true, false] {
                XCTAssertEqual(WaterAmount.text(ml: ml, imperial: imperial), WaterUnits.text(ml: ml, imperial: imperial))
                XCTAssertEqual(WaterAmount.number(ml: ml, imperial: imperial), WaterUnits.number(ml: ml, imperial: imperial))
            }
        }
        XCTAssertEqual(WaterAmount.mlPerFlOz, WaterUnits.mlPerFlOz)
        XCTAssertEqual(WaterAmount.quickAmounts(imperial: true).map(\.label), ["+8 fl oz", "+16 fl oz", "+24 fl oz"])
        XCTAssertEqual(WaterAmount.quickAmounts(imperial: false).map(\.label), ["+250 ml", "+500 ml", "+750 ml"])
    }

    // MARK: Health page

    func testStepsWeekKeepsMissingDaysEmpty() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))!
        func day(_ back: Int) -> Date { cal.date(byAdding: .day, value: -back, to: cal.startOfDay(for: now))!.addingTimeInterval(3600) }
        let steps = [DailyMetric(date: day(0), value: 4000), DailyMetric(date: day(2), value: 8000), DailyMetric(date: day(9), value: 20000)]
        let week = HealthPage.stepsWeek(steps, now: now, calendar: cal)
        XCTAssertEqual(week.days.count, 7)
        XCTAssertEqual(week.today, 4000)
        XCTAssertNil(week.days[5].steps)              // yesterday: no reading, not 0
        XCTAssertEqual(week.average, 6000)            // only days with readings
        XCTAssertTrue(week.hasData)
        XCTAssertFalse(HealthPage.stepsWeek([], now: now, calendar: cal).hasData)
        XCTAssertNil(HealthPage.stepsWeek([], now: now, calendar: cal).average)
    }

    func testFixAppleHealthGroupsMissingSignals() {
        let old = t0
        let signals = [
            HealthStatus.Signal(metric: "steps", name: "Steps", latestDate: t0, latestValue: 5000, isFresh: true),
            HealthStatus.Signal(metric: "hrv", name: "HRV", latestDate: old, latestValue: 40, isFresh: false),
            HealthStatus.Signal(metric: "sleep_hours", name: "Sleep", latestDate: nil, latestValue: nil, isFresh: false),
        ]
        XCTAssertEqual(HealthPage.fresh(signals).map(\.metric), ["steps"])
        XCTAssertEqual(HealthPage.missing(signals).map(\.metric), ["hrv", "sleep_hours"])
        XCTAssertEqual(HealthPage.lastSeen(signals[2]), "Never received")
        XCTAssertTrue(HealthPage.lastSeen(signals[1]).hasPrefix("Last seen "))
        XCTAssertEqual(HealthPage.missingTitle(HealthPage.missing(signals)), "2 signals have no recent data")
        XCTAssertEqual(HealthPage.missingTitle([signals[1]]), "HRV has no recent data")
    }
}
