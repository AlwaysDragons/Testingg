import XCTest
@testable import Forge

final class GymHealthRound8Tests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }
    private func day(_ d: Int, hour: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: hour))!
    }

    // MARK: Plates

    func testPlatesPoundsExact() {
        let p = PlateLoad.plan(total: 225, lbs: true)!
        XCTAssertEqual(p.perSide, [45, 45])
        XCTAssertEqual(p.shortBy, 0)
        XCTAssertEqual(PlateLoad.line(total: 225, lbs: true), "Per side: 45 · 45")
        XCTAssertEqual(PlateLoad.line(total: 185, lbs: true), "Per side: 45 · 25")
        XCTAssertEqual(PlateLoad.line(total: 140, lbs: true), "Per side: 45 · 2.5")
    }

    func testPlatesKilos() {
        XCTAssertEqual(PlateLoad.plan(total: 100, lbs: false)?.perSide, [25, 15])
        XCTAssertEqual(PlateLoad.line(total: 62.5, lbs: false), "Per side: 20 · 1.25")
    }

    func testPlatesBarAndBelow() {
        XCTAssertEqual(PlateLoad.line(total: 45, lbs: true), "Just the bar (45 lb)")
        XCTAssertNil(PlateLoad.line(total: 30, lbs: true))
        XCTAssertNil(PlateLoad.line(total: .nan, lbs: true))
        XCTAssertNil(PlateLoad.line(total: 0, lbs: false))
    }

    func testPlatesShortIsSaid() {
        // 136 lb: 45.5 per side → 45, 0.5 left each side → 1 lb short in total.
        XCTAssertEqual(PlateLoad.line(total: 136, lbs: true), "Per side: 45 (1 lb short)")
    }

    func testPlatesSpoken() {
        XCTAssertEqual(PlateLoad.spoken(total: 185, lbs: true), "Load 45 and 25 pounds on each side")
        XCTAssertEqual(PlateLoad.spoken(total: 20, lbs: false), "Just the bar, 20 kilograms")
    }

    func testBarbellTitles() {
        XCTAssertTrue(PlateLoad.isBarbell("Bench Press (Barbell)"))
        XCTAssertFalse(PlateLoad.isBarbell("Bench Press (Dumbbell)"))
    }

    // MARK: Nutrition left

    func testNutritionLeft() {
        let f: (Double) -> String = { "\(Int($0)) g" }
        XCTAssertEqual(NutritionLeft.line(metric: "protein_g", today: 78, goal: 140, format: f), "62 g to go")
        XCTAssertEqual(NutritionLeft.line(metric: "protein_g", today: 160, goal: 140, format: f), "Goal met")
        let k: (Double) -> String = { "\(Int($0)) kcal" }
        XCTAssertEqual(NutritionLeft.line(metric: "calories", today: 2580, goal: 2400, format: k), "180 kcal over")
        XCTAssertEqual(NutritionLeft.line(metric: "calories", today: 2400, goal: 2400, format: k), "Goal met")
        XCTAssertNil(NutritionLeft.line(metric: "calories", today: 100, goal: 0, format: k))
    }

    // MARK: Habit week

    func testHabitWeekDays() {
        let id = UUID(), other = UUID(), area = UUID()
        let logs = [
            LogEntry(id: UUID(), areaId: area, itemId: id, note: nil, data: .null, loggedAt: day(29, hour: 23)),
            LogEntry(id: UUID(), areaId: area, itemId: id, note: nil, data: .null, loggedAt: day(24, hour: 8)),
            LogEntry(id: UUID(), areaId: area, itemId: other, note: nil, data: .null, loggedAt: day(28)),
            LogEntry(id: UUID(), areaId: area, itemId: id, note: nil, data: .null, loggedAt: day(20)),   // too old
        ]
        let days = HabitWeek.days(itemId: id, logs: logs, now: day(30), calendar: cal)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days.map(\.done), [true, false, false, false, false, true, false])
        XCTAssertEqual(HabitWeek.spoken(days), "2 of the last 7 days")
        // A tap still saving counts for today.
        XCTAssertEqual(HabitWeek.days(itemId: id, logs: logs, now: day(30), calendar: cal, doneToday: true).last?.done, true)
    }

    func testHabitWeekDailyOnly() {
        XCTAssertTrue(HabitWeek.isDaily(recurrence: nil))
        XCTAssertTrue(HabitWeek.isDaily(recurrence: "FREQ=DAILY"))
        XCTAssertFalse(HabitWeek.isDaily(recurrence: "FREQ=WEEKLY;BYDAY=MO"))
        XCTAssertFalse(HabitWeek.isDaily(recurrence: "freq=monthly"))
    }

    // MARK: Measurements

    func testMeasurementSinceFirst() {
        let s: [(value: Double, unit: String, date: Date)] = [(32, "in", day(28)), (33, "in", day(14)), (34.5, "in", day(3))]
        XCTAssertEqual(MeasurementProgress.sinceFirst(s)?.hasPrefix("−2.5 in since you started"), true)
        XCTAssertNil(MeasurementProgress.sinceFirst(Array(s.prefix(2))))
        // Units convert (first in cm).
        let mixed: [(value: Double, unit: String, date: Date)] = [(32, "in", day(28)), (33, "in", day(14)), (81.28, "cm", day(3))]
        XCTAssertEqual(MeasurementProgress.sinceFirst(mixed)?.hasPrefix("No change"), true)
        // Units that don't convert: nothing said.
        let bad: [(value: Double, unit: String, date: Date)] = [(20, "%", day(28)), (21, "%", day(14)), (150, "lb", day(3))]
        XCTAssertNil(MeasurementProgress.sinceFirst(bad))
    }

    // MARK: Sleep week

    func testSleepWeek() {
        let sleep = [DailyMetric(date: day(30, hour: 0), value: 7.6), DailyMetric(date: day(29, hour: 0), value: 6.0),
                     DailyMetric(date: day(27, hour: 0), value: 8.0), DailyMetric(date: day(26, hour: 0), value: 30)]
        let n = SleepWeek.nights(sleep, now: day(30), calendar: cal)
        XCTAssertEqual(n.count, 7)
        XCTAssertNil(n[2].hours)   // Dec 26: 30 h is not a real night
        XCTAssertEqual(n.compactMap(\.hours), [8.0, 6.0, 7.6])
        XCTAssertEqual(SleepWeek.average(n)!, 7.2, accuracy: 0.001)
        XCTAssertEqual(SleepWeek.metNeed(n, need: 7.5), 2)
        XCTAssertNil(SleepWeek.average(SleepWeek.nights([sleep[0]], now: day(30), calendar: cal)))
        XCTAssertEqual(SleepWeek.hm(7.2), "7h 12m")
        XCTAssertEqual(SleepWeek.hm(8), "8h")
    }
}
