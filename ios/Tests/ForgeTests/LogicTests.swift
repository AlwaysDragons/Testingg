import XCTest
@testable import Forge

/// Pure-logic tests for the fix pass ("Done means" in the spec). No network, no HealthKit.
final class LogicTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func reminder(_ title: String, at: Date?, done: Bool = false) -> Reminder {
        Reminder(id: UUID(), itemId: nil, areaId: nil, title: title, notes: nil, remindAt: at, repeatRule: nil,
                 notifyMode: "none", appleReminderId: nil, syncStatus: "synced", completedAt: done ? Date() : nil,
                 sourceModifiedAt: nil, updatedAt: Date())
    }

    // MARK: Greeting by time of day

    func testGreetingLateNight() {
        XCTAssertTrue(Summaries.isLateNight(now: date(2026, 12, 24, 2), calendar: cal))
        XCTAssertFalse(Summaries.isLateNight(now: date(2026, 12, 24, 9), calendar: cal))
        XCTAssertNotEqual(Summaries.greeting(now: date(2026, 12, 24, 2), calendar: cal),
                          Summaries.greeting(now: date(2026, 12, 24, 9), calendar: cal))
    }

    func testGreetingMorningAfternoonEvening() {
        let m = Summaries.greeting(now: date(2026, 12, 24, 8), calendar: cal)
        let a = Summaries.greeting(now: date(2026, 12, 24, 14), calendar: cal)
        let e = Summaries.greeting(now: date(2026, 12, 24, 20), calendar: cal)
        XCTAssertTrue(m.lowercased().contains("morning"))
        XCTAssertTrue(a.lowercased().contains("afternoon"))
        XCTAssertTrue(e.lowercased().contains("evening"))
    }

    // MARK: Date-only and overdue

    func testDateOnlyNotOverdueUntilDayEnds() {
        let midnight = date(2026, 12, 24)               // date-only (no time)
        XCTAssertTrue(ReminderDates.isDateOnly(midnight, calendar: cal))
        XCTAssertFalse(ReminderDates.isOverdue(midnight, now: date(2026, 12, 24, 22), calendar: cal))
        XCTAssertTrue(ReminderDates.isOverdue(midnight, now: date(2026, 12, 25, 1), calendar: cal))
    }

    func testTimedOverdueAfterItsTime() {
        let at = date(2026, 12, 24, 15)
        XCTAssertFalse(ReminderDates.isDateOnly(at, calendar: cal))
        XCTAssertFalse(ReminderDates.isOverdue(at, now: date(2026, 12, 24, 14), calendar: cal))
        XCTAssertTrue(ReminderDates.isOverdue(at, now: date(2026, 12, 24, 16), calendar: cal))
    }

    func testDateOnlyLabelHasNoMidnightTime() {
        let label = ReminderDates.label(date(2026, 12, 24), now: date(2026, 12, 24, 10), calendar: cal)
        XCTAssertFalse(label.contains("12:00"))
    }

    func testClockIsTwelveHour() {
        let s = ReminderDates.clock(date(2026, 12, 24, 23), calendar: cal)
        XCTAssertFalse(s.contains("23"))
        XCTAssertTrue(s.contains("11"))
    }

    // MARK: Shared reminder count (assistant sees what Home shows)

    func testReminderContextCountsAllOverdue() {
        let now = date(2026, 12, 24, 12)
        let rs = (1...20).map { reminder("R\($0)", at: date(2026, 12, 20, 9)) } + [reminder("Done", at: date(2026, 12, 20, 9), done: true)]
        let line = ReminderContext.line(rs, now: now, calendar: cal) ?? ""
        XCTAssertTrue(line.contains("20 overdue"), line)
        XCTAssertTrue(line.contains("of 20"), line)                       // says it's showing a subset
        XCTAssertFalse(line.contains("Done"), line)
        let today = Summaries.today(items: [], reminders: rs, logs: [], now: now, calendar: cal)
        XCTAssertEqual(today.remindersOverdue, 20)
        XCTAssertEqual(today.allOverdue, 20)          // Home's overdue number matches the assistant's
        XCTAssertEqual(today.remindersAhead, 0)
    }

    func testReminderContextWhenEmpty() {
        XCTAssertEqual(ReminderContext.line([], now: date(2026, 12, 24, 12), calendar: cal), "Dashboard reminders: none overdue or due today")
    }

    // MARK: Readiness with missing or old data

    func testReadinessNilWithOnlyOldSignals() {
        var h = HealthData()
        h.hrv = [DailyMetric(date: date(2026, 10, 29), value: 50)]
        h.restingHr = [DailyMetric(date: date(2026, 10, 27), value: 55)]
        let r = ReadinessGate.evaluate(health: h, analysis: Analysis(), now: date(2026, 12, 24, 9), calendar: cal)
        XCTAssertNil(r.readiness)
        XCTAssertEqual(Set(r.missing), ["HRV", "Resting HR", "Sleep"])
    }

    func testReadinessNilWithNoData() {
        let r = ReadinessGate.evaluate(health: HealthData(), analysis: Analysis(), now: date(2026, 12, 24, 9), calendar: cal)
        XCTAssertNil(r.readiness)
    }

    // MARK: Gym target (one value everywhere)

    func testGymTargetPrefersStoredThenTrainingDays() {
        XCTAssertEqual(GymTarget.effective(config: .object(["weekly_target": .int(4)]), trainingDays: [2, 4]).value, 4)
        XCTAssertEqual(GymTarget.effective(config: .object([:]), trainingDays: [2, 4, 6]).value, 3)
        XCTAssertEqual(GymTarget.effective(config: .object([:]), trainingDays: []).value, 3)
    }

    // MARK: Unit formatting

    func testMetricNames() {
        XCTAssertEqual(MetricNames.name("hrv"), "HRV")
        XCTAssertEqual(MetricNames.name("resting_hr"), "Resting heart rate")
    }

    // MARK: Home cards

    func testNutritionHeroShowsTodayAgainstTarget() {
        let now = date(2026, 12, 24, 12)
        let area = Area(id: UUID(), name: "Nutrition", icon: nil, color: nil, kind: "custom",
                        config: .object(["targets": .object(["protein_g": .number(140)])]),
                        sortOrder: 0, pinned: true, hidden: false, createdAt: now, updatedAt: now)
        let m = Metric(id: UUID(), areaId: area.id, name: "protein_g", value: 80, unit: "g", recordedAt: now, data: .object([:]), source: "app")
        let h = Summaries.hero(Summaries.AreaData(area: area, metrics: [m]), now: now, calendar: cal)
        XCTAssertEqual(h.value, "80")
        XCTAssertEqual(h.secondary, "of 140 g protein")
        XCTAssertFalse(h.isEmpty)
    }

    func testEmptyAreaHeroIsEmpty() {
        let area = Area(id: UUID(), name: "School", icon: nil, color: nil, kind: "custom", config: .object([:]),
                        sortOrder: 0, pinned: true, hidden: false, createdAt: Date(), updatedAt: Date())
        XCTAssertTrue(Summaries.hero(Summaries.AreaData(area: area)).isEmpty)
    }
}
