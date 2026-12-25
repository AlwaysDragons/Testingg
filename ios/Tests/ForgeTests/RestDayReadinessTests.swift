import XCTest
@testable import Forge

/// Rest-day readiness: score from HRV, resting HR, sleep, training load and an optional check-in.
final class RestDayReadinessTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)   // fixed "today"
    private func daysAgo(_ n: Int) -> Date { cal.date(byAdding: .day, value: -n, to: now)! }

    func testNoBodyDataAndNoCheckInGivesNoScore() {
        var i = RestDayReadiness.Inputs()
        i.setsLast48h = 0   // training load alone isn't readiness
        XCTAssertNil(RestDayReadiness.score(i))
    }

    func testAllNormalIsTrainHard() {
        var i = RestDayReadiness.Inputs()
        i.hrvToday = 60; i.hrvBaseline = 60
        i.restingHrToday = 55; i.restingHrBaseline = 55
        i.sleepHours = 8
        i.setsLast48h = 0
        let r = RestDayReadiness.score(i)!
        // HRV 70, RHR 70, sleep 100, load 100 → (21 + 10.5 + 25 + 15) / 0.85 = 84.1
        XCTAssertEqual(r.score, 84)
        XCTAssertEqual(r.verdict, .trainHard)
        XCTAssertEqual(r.topReasons.first?.name, "Sleep")
    }

    func testLowHrvAndShortSleepIsRestDay() {
        var i = RestDayReadiness.Inputs()
        i.hrvToday = 45; i.hrvBaseline = 60      // -25% → 20
        i.sleepHours = 5.5                         // 2 h short → 50
        let r = RestDayReadiness.score(i)!
        // (20 × .30 + 50 × .25) / .55 = 33.6
        XCTAssertEqual(r.score, 34)
        XCTAssertEqual(r.verdict, .rest)
        XCTAssertEqual(r.topReasons.map(\.name), ["HRV", "Sleep"])
        XCTAssertEqual(r.topReasons.first?.reason, "HRV 25% below your normal")
        XCTAssertEqual(r.contextLine, "Readiness: 34 Rest day (HRV low, sleep short)")
    }

    func testTrainLightBand() {
        var i = RestDayReadiness.Inputs()
        i.sleepHours = 6.5   // 1 h short → 75
        i.setsLast48h = 40   // 100 - 30 × 2 = 40
        i.musclesLast48h = ["Quads", "Hamstrings"]
        let r = RestDayReadiness.score(i)!
        // (75 × .25 + 40 × .15) / .40 = 61.9
        XCTAssertEqual(r.score, 62)
        XCTAssertEqual(r.verdict, .trainLight)
        XCTAssertEqual(r.topReasons.first?.reason, "40 sets in the last 48 h (quads, hamstrings)")
    }

    func testConsecutiveDaysPullLoadDown() {
        var i = RestDayReadiness.Inputs()
        i.sleepHours = 8
        i.setsLast48h = 10
        i.consecutiveTrainingDays = 5   // 100 - 3 × 20 = 40
        let r = RestDayReadiness.score(i)!
        let load = r.factors.first { $0.name == "Training load" }!
        XCTAssertEqual(load.score, 40)
        XCTAssertEqual(load.reason, "5 training days in a row")
    }

    func testCheckInAloneScores() {
        var i = RestDayReadiness.Inputs()
        i.soreness = 5   // 0
        i.energy = 1     // 0
        let r = RestDayReadiness.score(i)!
        XCTAssertEqual(r.score, 0)
        XCTAssertEqual(r.verdict, .rest)
    }

    func testVerdictBands() {
        XCTAssertEqual(RestDayReadiness.Verdict.from(score: 70), .trainHard)
        XCTAssertEqual(RestDayReadiness.Verdict.from(score: 69), .trainLight)
        XCTAssertEqual(RestDayReadiness.Verdict.from(score: 45), .trainLight)
        XCTAssertEqual(RestDayReadiness.Verdict.from(score: 44), .rest)
    }

    func testStaleAndThinBaselineAreNamedMissing() {
        var missing: [String] = []
        // Latest HRV 5 days ago: stale.
        XCTAssertNil(RestDayReadiness.signal([DailyMetric(date: daysAgo(5), value: 50)], name: "HRV", now: now, calendar: cal, missing: &missing))
        // Fresh, but only 2 other days for the baseline.
        let thin = [0, 1, 2].map { DailyMetric(date: daysAgo($0), value: 50) }
        XCTAssertNil(RestDayReadiness.signal(thin, name: "Resting HR", now: now, calendar: cal, missing: &missing))
        XCTAssertNil(RestDayReadiness.signal([], name: "HRV", now: now, calendar: cal, missing: &missing))
        XCTAssertEqual(missing.count, 3)
        XCTAssertTrue(missing[1].contains("2 of 5"))
    }

    func testBaselineExcludesLatest() {
        var missing: [String] = []
        let series = [DailyMetric(date: daysAgo(0), value: 40)] + (1...6).map { DailyMetric(date: daysAgo($0), value: 60) }
        let s = RestDayReadiness.signal(series, name: "HRV", now: now, calendar: cal, missing: &missing)
        XCTAssertEqual(s?.0, 40)
        XCTAssertEqual(s?.1, 60)
        XCTAssertTrue(missing.isEmpty)
    }

    func testConsecutiveDays() {
        XCTAssertEqual(RestDayReadiness.consecutiveDays([daysAgo(0), daysAgo(1), daysAgo(2), daysAgo(4)], now: now, calendar: cal), 3)
        // Not trained today: count from yesterday.
        XCTAssertEqual(RestDayReadiness.consecutiveDays([daysAgo(1), daysAgo(2)], now: now, calendar: cal), 2)
        XCTAssertEqual(RestDayReadiness.consecutiveDays([daysAgo(3)], now: now, calendar: cal), 0)
    }

    func testCheckInStoredPerDay() {
        let d = UserDefaults(suiteName: "RestDayReadinessTests")!
        d.removePersistentDomain(forName: "RestDayReadinessTests")
        RestDayReadiness.saveCheckIn(.init(soreness: 4, energy: 2), on: now, calendar: cal, defaults: d)
        XCTAssertEqual(RestDayReadiness.loadCheckIn(on: now, calendar: cal, defaults: d), .init(soreness: 4, energy: 2))
        XCTAssertNil(RestDayReadiness.loadCheckIn(on: daysAgo(1), calendar: cal, defaults: d))
        RestDayReadiness.saveCheckIn(nil, on: now, calendar: cal, defaults: d)
        XCTAssertNil(RestDayReadiness.loadCheckIn(on: now, calendar: cal, defaults: d))
    }
}
