import XCTest
@testable import Forge

/// YMCA paycheck estimator: pay periods, paydays, keyword matching and rate math (pure logic).
final class PaycheckTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func ymd(_ d: Date) -> [Int] {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return [c.year!, c.month!, c.day!]
    }

    private func event(_ title: String, _ start: Date, hours: Double, allDay: Bool = false, calendarId: String = "work") -> PayEvent {
        PayEvent(id: title + "\(start.timeIntervalSince1970)", title: title, start: start, end: start.addingTimeInterval(hours * 3600),
                 isAllDay: allDay, calendarId: calendarId)
    }

    // MARK: Periods and paydays

    func testFirstHalfOfJanuaryIsPaidJanuary31() {
        for day in [1, 8, 15] {
            let p = PayPeriod(containing: date(2027, 1, day, 12), calendar: cal)
            XCTAssertTrue(p.firstHalf)
            XCTAssertEqual(ymd(p.payday(calendar: cal)), [2027, 1, 31])
        }
    }

    func testSecondHalfOfJanuaryIsPaidFebruary15() {
        for day in [16, 24, 31] {
            let p = PayPeriod(containing: date(2027, 1, day, 12), calendar: cal)
            XCTAssertFalse(p.firstHalf)
            XCTAssertEqual(ymd(p.payday(calendar: cal)), [2027, 2, 15])
        }
    }

    func testSecondHalfOfFebruaryIsPaidMarch15() {
        let p = PayPeriod(containing: date(2027, 2, 28, 12), calendar: cal)
        XCTAssertEqual(ymd(p.lastDay(calendar: cal)), [2027, 2, 28])
        XCTAssertEqual(ymd(p.payday(calendar: cal)), [2027, 3, 15])
        // First half of February is paid on its last day.
        XCTAssertEqual(ymd(PayPeriod(containing: date(2027, 2, 3), calendar: cal).payday(calendar: cal)), [2027, 2, 28])
    }

    func testLeapYearFebruary() {
        let first = PayPeriod(containing: date(2028, 2, 10), calendar: cal)
        XCTAssertEqual(ymd(first.payday(calendar: cal)), [2028, 2, 29])
        let second = PayPeriod(containing: date(2028, 2, 29, 18), calendar: cal)
        XCTAssertFalse(second.firstHalf)
        XCTAssertEqual(ymd(second.lastDay(calendar: cal)), [2028, 2, 29])
        XCTAssertEqual(ymd(second.payday(calendar: cal)), [2028, 3, 15])
    }

    func testDecemberSecondHalfIsPaidJanuary15NextYear() {
        let p = PayPeriod(containing: date(2026, 12, 20), calendar: cal)
        XCTAssertEqual(ymd(p.payday(calendar: cal)), [2027, 1, 15])
        XCTAssertEqual(p.next, PayPeriod(year: 2027, month: 1, firstHalf: true))
        XCTAssertEqual(p.next.previous, p)
    }

    func testPeriodBoundaries() {
        let p = PayPeriod(year: 2027, month: 4, firstHalf: false)
        XCTAssertEqual(ymd(p.start(calendar: cal)), [2027, 4, 16])
        XCTAssertEqual(ymd(p.end(calendar: cal)), [2027, 5, 1])
        XCTAssertEqual(p.label(calendar: cal).hasSuffix("16–30"), true)
    }

    func testNextPaidPeriod() {
        // Dec 24: Dec 1–15 is paid Dec 31.
        XCTAssertEqual(PaycheckLogic.nextPaidPeriod(now: date(2026, 12, 24, 9), calendar: cal), PayPeriod(year: 2026, month: 12, firstHalf: true))
        // On payday itself, that paycheck is still "next".
        XCTAssertEqual(PaycheckLogic.nextPaidPeriod(now: date(2026, 12, 31, 20), calendar: cal), PayPeriod(year: 2026, month: 12, firstHalf: true))
        // Jan 1: Dec 16–31 is paid Jan 15.
        XCTAssertEqual(PaycheckLogic.nextPaidPeriod(now: date(2027, 1, 1, 8), calendar: cal), PayPeriod(year: 2026, month: 12, firstHalf: false))
    }

    func testEarlyFridayForWeekendPaydays() {
        // Jan 31 2027 is a Sunday → Friday Jan 29. Feb 15 2027 is a Monday → nil.
        XCTAssertEqual(PaycheckLogic.earlyFriday(for: date(2027, 1, 31), calendar: cal).map(ymd), [2027, 1, 29])
        XCTAssertNil(PaycheckLogic.earlyFriday(for: date(2027, 2, 15), calendar: cal))
        // Saturday May 15 2027 → Friday May 14.
        XCTAssertEqual(PaycheckLogic.earlyFriday(for: date(2027, 5, 15), calendar: cal).map(ymd), [2027, 5, 14])
    }

    // MARK: Matching

    func testKeywordMatching() {
        let jobs = PaySettings().jobs
        XCTAssertEqual(PaycheckLogic.job(forTitle: "Lifeguard - Main Pool", jobs: jobs)?.id, "lifeguard")
        XCTAssertEqual(PaycheckLogic.job(forTitle: "GUARD", jobs: jobs)?.id, "lifeguard")
        XCTAssertEqual(PaycheckLogic.job(forTitle: "Child Watch", jobs: jobs)?.id, "learnplay")
        XCTAssertEqual(PaycheckLogic.job(forTitle: "ChildWatch AM", jobs: jobs)?.id, "learnplay")
        XCTAssertEqual(PaycheckLogic.job(forTitle: "Learn & Play", jobs: jobs)?.id, "learnplay")
        XCTAssertNil(PaycheckLogic.job(forTitle: "Dentist", jobs: jobs))
        // Longest keyword wins: "child watch" (11) beats "pool" (4).
        XCTAssertEqual(PaycheckLogic.job(forTitle: "Child watch at pool", jobs: jobs)?.id, "learnplay")
    }

    func testAllDayIgnoredAndCalendarLimit() {
        var s = PaySettings()
        XCTAssertNil(PaycheckLogic.job(for: event("Lifeguard", date(2027, 1, 5), hours: 24, allDay: true), settings: s))
        s.calendarId = "ymca"
        XCTAssertNil(PaycheckLogic.job(for: event("Lifeguard", date(2027, 1, 5, 9), hours: 4, calendarId: "home"), settings: s))
        XCTAssertEqual(PaycheckLogic.job(for: event("Lifeguard", date(2027, 1, 5, 9), hours: 4, calendarId: "ymca"), settings: s)?.id, "lifeguard")
        // Unmatched title in the chosen calendar: ignored, unless a fallback job is set.
        XCTAssertNil(PaycheckLogic.job(for: event("Shift", date(2027, 1, 5, 9), hours: 4, calendarId: "ymca"), settings: s))
        s.fallbackJobId = "learnplay"
        XCTAssertEqual(PaycheckLogic.job(for: event("Shift", date(2027, 1, 5, 9), hours: 4, calendarId: "ymca"), settings: s)?.id, "learnplay")
    }

    // MARK: Hours and pay

    func testRateMath() {
        let s = PaySettings()
        let shifts = PaycheckLogic.shifts([
            event("Lifeguard", date(2027, 1, 4, 6), hours: 4),
            event("Child Watch", date(2027, 1, 5, 9), hours: 3.5),
            event("Dentist", date(2027, 1, 6, 9), hours: 1)
        ], settings: s)
        XCTAssertEqual(shifts.count, 2)
        XCTAssertEqual(shifts[0].pay, 59.40, accuracy: 0.0001)
        XCTAssertEqual(shifts[1].pay, 41.475, accuracy: 0.0001)
        let e = PaycheckLogic.estimate(PayPeriod(year: 2027, month: 1, firstHalf: true), shifts: shifts, settings: s, calendar: cal)
        XCTAssertEqual(e.gross, 100.875, accuracy: 0.0001)
        XCTAssertEqual(e.hours, 7.5, accuracy: 0.0001)
        XCTAssertEqual(e.hoursByJob["lifeguard"] ?? 0, 4, accuracy: 0.0001)
        XCTAssertEqual(e.hoursByJob["learnplay"] ?? 0, 3.5, accuracy: 0.0001)
        XCTAssertNil(e.takeHome, "no take-home without a user-entered %")
        XCTAssertEqual(ymd(e.payday), [2027, 1, 31])
    }

    func testTakeHomeOnlyWhenEntered() {
        var s = PaySettings()
        s.takeHomePercent = 80
        let shifts = PaycheckLogic.shifts([event("Lifeguard", date(2027, 1, 4, 6), hours: 4)], settings: s)
        let e = PaycheckLogic.estimate(PayPeriod(year: 2027, month: 1, firstHalf: true), shifts: shifts, settings: s, calendar: cal)
        XCTAssertEqual(e.takeHome ?? 0, 47.52, accuracy: 0.0001)
    }

    func testUnpaidBreak() {
        XCTAssertEqual(PaycheckLogic.hours(start: date(2027, 1, 4, 9), end: date(2027, 1, 4, 13), breakMinutes: 30), 3.5, accuracy: 0.0001)
        XCTAssertEqual(PaycheckLogic.hours(start: date(2027, 1, 4, 9), end: date(2027, 1, 4, 9, 20), breakMinutes: 30), 0)
    }

    func testOvernightShiftCountsInPeriodItStarted() {
        let s = PaySettings()
        // Jan 15 10 PM → Jan 16 6 AM: 8 hours, all in Jan 1–15 (paid Jan 31).
        let shifts = PaycheckLogic.shifts([event("Lifeguard overnight", date(2027, 1, 15, 22), hours: 8)], settings: s)
        let first = PaycheckLogic.estimate(PayPeriod(year: 2027, month: 1, firstHalf: true), shifts: shifts, settings: s, calendar: cal)
        let second = PaycheckLogic.estimate(PayPeriod(year: 2027, month: 1, firstHalf: false), shifts: shifts, settings: s, calendar: cal)
        XCTAssertEqual(first.hours, 8, accuracy: 0.0001)
        XCTAssertEqual(first.gross, 118.80, accuracy: 0.0001)
        XCTAssertEqual(second.shifts.count, 0)
    }

    // MARK: Settings

    func testSettingsRoundTripAndOldJSON() {
        var s = PaySettings()
        s.breakMinutes = 15
        s.takeHomePercent = 85
        XCTAssertEqual(PaySettings.decode(s.encoded), s)
        // Missing keys fall back to defaults; garbage gives defaults.
        let old = PaySettings.decode(#"{"breakMinutes":10}"#)
        XCTAssertEqual(old.breakMinutes, 10)
        XCTAssertEqual(old.jobs, PaySettings().jobs)
        XCTAssertEqual(PaySettings.decode("not json"), PaySettings())
        XCTAssertEqual(PaySettings().jobs.map(\.rate), [14.85, 11.85])
    }

    func testText() {
        XCTAssertEqual(PaycheckLogic.hoursText(4), "4 hrs")
        XCTAssertEqual(PaycheckLogic.hoursText(7.5), "7.5 hrs")
        XCTAssertEqual(PaycheckLogic.hoursText(1), "1 hr")
        XCTAssertEqual(PaycheckLogic.summary(shifts: 1, hours: 4), "1 shift · 4 hrs")
    }
}
