import XCTest
@testable import Forge

/// YMCA pay: only ended shifts are earned; a shift under way is "in progress"; future ones are scheduled (Phase 1 items 2–3).
final class PayStateTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func event(_ title: String, _ start: Date, hours: Double) -> PayEvent {
        PayEvent(id: title + "\(start.timeIntervalSince1970)", title: title, start: start, end: start.addingTimeInterval(hours * 3600),
                 isAllDay: false, calendarId: "work")
    }

    /// Dec 16–31: one shift done, one 8–11 AM shift under way at 10:09, three still ahead.
    private func december() -> PaycheckEstimate {
        let s = PaySettings()
        let events = [
            event("Lifeguard", date(2026, 12, 17, 8), hours: 3),
            event("Lifeguard", date(2026, 12, 24, 8), hours: 3),
            event("Learn and Play", date(2026, 12, 26, 8), hours: 4),
            event("Lifeguard", date(2026, 12, 28, 12), hours: 4),
            event("Child Watch", date(2026, 12, 30, 9), hours: 2),
        ]
        let shifts = PaycheckLogic.shifts(events, settings: s)
        return PaycheckLogic.estimate(PayPeriod(year: 2026, month: 12, firstHalf: false), shifts: shifts, settings: s, calendar: cal)
    }

    func testShiftStates() {
        let shift = PayShift(id: "1", title: "Lifeguard", start: date(2026, 12, 24, 8), end: date(2026, 12, 24, 11), jobId: "lifeguard", hours: 3, pay: 44.55)
        XCTAssertEqual(PaycheckLogic.state(of: shift, at: date(2026, 12, 24, 7, 59)), .scheduled)
        XCTAssertEqual(PaycheckLogic.state(of: shift, at: date(2026, 12, 24, 8)), .inProgress)
        XCTAssertEqual(PaycheckLogic.state(of: shift, at: date(2026, 12, 24, 10, 9)), .inProgress)
        XCTAssertEqual(PaycheckLogic.state(of: shift, at: date(2026, 12, 24, 11)), .earned)
    }

    func testSplitCountsOnlyEndedShiftsAsEarned() {
        let e = december()
        let split = PaycheckLogic.split(e, at: date(2026, 12, 24, 10, 9))
        XCTAssertEqual(split.earnedShifts, 1)
        XCTAssertEqual(split.inProgressShifts, 1)
        XCTAssertEqual(split.scheduledShifts, 3)
        XCTAssertEqual(split.earned, 3 * 14.85, accuracy: 0.0001)
        XCTAssertEqual(split.inProgress, 3 * 14.85, accuracy: 0.0001)
        XCTAssertEqual(split.scheduled, 4 * 11.85 + 4 * 14.85 + 2 * 11.85, accuracy: 0.0001)
        XCTAssertEqual(split.projected, e.gross, accuracy: 0.0001)
        XCTAssertEqual(split.earned + split.inProgress + split.scheduled, split.projected, accuracy: 0.0001)
        XCTAssertFalse(split.isFinal)
        XCTAssertEqual(split.remainingShifts, 4)
        XCTAssertEqual(PaycheckLogic.statusLine(split), "1 worked · 1 in progress · 3 scheduled")
        XCTAssertEqual(PaycheckLogic.earnedVsProjected(split),
                       "\(PaycheckLogic.money(split.earned)) earned · \(PaycheckLogic.money(split.projected)) projected")
    }

    func testAfterTheLastShiftEverythingIsEarned() {
        let e = december()
        let split = PaycheckLogic.split(e, at: date(2026, 12, 31, 12))
        XCTAssertTrue(split.isFinal)
        XCTAssertEqual(split.earned, e.gross, accuracy: 0.0001)
        XCTAssertNil(PaycheckLogic.earnedVsProjected(split))
        XCTAssertEqual(PaycheckLogic.statusLine(split), "5 worked")
    }

    func testEmptyPeriod() {
        let split = PaycheckLogic.split([], at: date(2026, 12, 24))
        XCTAssertTrue(split.isFinal)
        XCTAssertEqual(split.projected, 0)
        XCTAssertEqual(PaycheckLogic.statusLine(split), "No shifts")
    }

    func testHomeCardLabelsAProjection() {
        var i = HomeWidget.Inputs()
        i.now = date(2026, 12, 24, 10, 9)
        i.paycheck = december()
        let h = HomeWidget.paycheck.card(i).hero
        XCTAssertTrue(h.label.hasPrefix("projected for "))
        XCTAssertTrue(h.secondary?.contains("earned") ?? false)
    }

    func testWidgetSnapshotEarnedAtDrawTime() {
        let e = december()
        let p = WidgetSnapshot.Paycheck(date: e.payday, gross: e.gross, hours: e.hours, shifts: e.shifts.count,
                                        shiftList: e.shifts.map { WidgetSnapshot.Paycheck.ShiftPay(start: $0.start, end: $0.end, pay: $0.pay) })
        XCTAssertEqual(p.earned(at: date(2026, 12, 24, 10, 9)) ?? -1, 3 * 14.85, accuracy: 0.0001)
        XCTAssertEqual(p.remaining(at: date(2026, 12, 24, 10, 9)), 4)
        XCTAssertEqual(p.earned(at: date(2026, 12, 24, 11)) ?? -1, 6 * 14.85, accuracy: 0.0001)
        XCTAssertEqual(p.remaining(at: date(2027, 1, 1)), 0)
        // Snapshots from older builds have no shift list: no made-up split.
        XCTAssertNil(WidgetSnapshot.Paycheck(date: e.payday, gross: 1, hours: 1, shifts: 1).earned(at: Date()))
    }
}
