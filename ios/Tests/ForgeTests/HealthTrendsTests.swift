import XCTest
@testable import Forge

/// "This week vs last" on the Health page: windows, the 3-reading minimum, direction and text.
final class HealthTrendsTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }

    /// Noon on Dec 20, 2026 (Chicago).
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))! }

    private func daysAgo(_ n: Int) -> Date { cal.date(byAdding: .day, value: -n, to: cal.startOfDay(for: now))! }

    private func series(_ values: [Int: Double]) -> [DailyMetric] {
        values.map { DailyMetric(date: daysAgo($0.key), value: $0.value) }
    }

    private func kind(_ metric: String) -> HealthTrends.Kind { HealthTrends.kinds.first { $0.metric == metric }! }

    func testWeekOverWeekAverages() {
        // This week: today and 6 days back. Last week: 7...13 days back.
        let s = series([0: 8, 3: 7, 6: 7.5, 7: 6, 10: 6.5, 13: 7, 14: 1])
        let t = HealthTrends.weekOverWeek(s, kind: kind("sleep_hours"), now: now, calendar: cal)
        XCTAssertEqual(t?.thisWeek ?? 0, 7.5, accuracy: 0.001)
        XCTAssertEqual(t?.lastWeek ?? 0, 6.5, accuracy: 0.001)
        XCTAssertEqual(t?.daysThis, 3)
        XCTAssertEqual(t?.daysLast, 3)
        XCTAssertEqual(t?.isBetter, true)
        XCTAssertEqual(t.map { HealthTrends.changeText($0, lbs: false) }, "+1.0 h")
    }

    func testNeedsThreeReadingsEachWeek() {
        let s = series([0: 8, 3: 7, 7: 6, 10: 6.5, 13: 7])
        XCTAssertNil(HealthTrends.weekOverWeek(s, kind: kind("sleep_hours"), now: now, calendar: cal))
    }

    func testStepsLeaveOutToday() {
        // Today's half day (2,000) must not drag the week down: the window is yesterday back 7 days.
        let s = series([0: 2_000, 1: 10_000, 4: 10_000, 7: 10_000, 8: 8_000, 11: 8_000, 14: 8_000])
        let t = HealthTrends.weekOverWeek(s, kind: kind("steps"), now: now, calendar: cal)
        XCTAssertEqual(t?.thisWeek ?? 0, 10_000, accuracy: 0.001)
        XCTAssertEqual(t?.lastWeek ?? 0, 8_000, accuracy: 0.001)
        XCTAssertEqual(t?.isBetter, true)
    }

    func testRestingHeartRateLowerIsBetter() {
        let s = series([0: 55, 1: 55, 2: 55, 8: 60, 9: 60, 10: 60])
        let t = HealthTrends.weekOverWeek(s, kind: kind("resting_hr"), now: now, calendar: cal)
        XCTAssertEqual(t?.isBetter, true)
        XCTAssertEqual(t.map { HealthTrends.changeText($0, lbs: false) }, "-5 bpm")
    }

    func testSteadyAndBodyweightNeverGreen() {
        let flat = series([0: 7, 1: 7, 2: 7, 8: 7.03, 9: 7.03, 10: 7.03])
        let t = HealthTrends.weekOverWeek(flat, kind: kind("sleep_hours"), now: now, calendar: cal)
        XCTAssertEqual(t?.isSteady, true)
        XCTAssertEqual(t?.isBetter, false)
        XCTAssertEqual(t.map { HealthTrends.changeText($0, lbs: false) }, "Steady")

        let w = series([0: 80, 1: 80, 2: 80, 8: 82, 9: 82, 10: 82])
        let bw = HealthTrends.weekOverWeek(w, kind: kind("bodyweight"), now: now, calendar: cal)
        XCTAssertEqual(bw?.isBetter, false)
        XCTAssertEqual(bw.map { HealthTrends.changeText($0, lbs: false) }, "-2.0 kg")
        XCTAssertEqual(bw.map { HealthTrends.changeText($0, lbs: true) }, "-4.4 lb")
    }

    func testAllSkipsSignalsWithoutData() {
        var h = HealthData()
        h.hrv = series([0: 50, 1: 52, 2: 54, 8: 45, 9: 45, 10: 45])
        let all = HealthTrends.all(h, now: now, calendar: cal)
        XCTAssertEqual(all.map(\.kind.metric), ["hrv"])
        XCTAssertEqual(all.first.map { HealthTrends.changeText($0, lbs: false) }, "+7 ms")
    }

    func testTrendRangePoints() {
        let s = series([0: 1, 13: 2, 14: 3, 40: 4, 70: 5])
        XCTAssertEqual(HealthTrendRange.twoWeeks.points(s, now: now, calendar: cal).map(\.value), [2, 1])
        XCTAssertEqual(HealthTrendRange.twoMonths.points(s, now: now, calendar: cal).map(\.value), [4, 3, 2, 1])
    }
}
