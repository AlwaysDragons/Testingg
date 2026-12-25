import XCTest
@testable import Forge

final class LawnBrosQuoteDateTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }
    private let customer = LBQuoteCustomer(name: "Ann Smith", phone: "2055550142", address: "")
    private let lines = [LBQuoteLine(name: "Mowing", price: 50)]

    private func sat10(minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2027, month: 1, day: 9, hour: 10, minute: minute))!
    }

    func testWithoutDateKeepsTheScheduleQuestion() {
        let m = LawnBrosLogic.quoteMessage(customer, lines: lines, calendar: cal)
        XCTAssertTrue(m.contains("Want me to get you on the schedule?"))
        XCTAssertFalse(m.contains("I can come out"))
        XCTAssertEqual(m, LawnBrosLogic.quoteMessage(customer, lines: lines))   // old call sites unchanged
    }

    func testWithDateAndTime() {
        let m = LawnBrosLogic.quoteMessage(customer, lines: lines, date: sat10(), withTime: true, calendar: cal)
        XCTAssertTrue(m.contains("I can come out Sat, Jan 9 at 10 AM."), m)
        XCTAssertFalse(m.contains("Want me to get you on the schedule?"))
        XCTAssertTrue(m.hasPrefix("Hi Ann,"))
    }

    func testWithDateOnlyAndHalfHour() {
        XCTAssertTrue(LawnBrosLogic.quoteMessage(customer, lines: lines, date: sat10(), calendar: cal).contains("I can come out Sat, Jan 9."))
        XCTAssertEqual(LawnBrosLogic.visitText(sat10(minute: 30), withTime: true, calendar: cal), "Sat, Jan 9 at 10:30 AM")
    }

    func testBookingClockAndDefaultVisit() {
        XCTAssertEqual(LBQuoteBuilder.clock(sat10(minute: 30), calendar: cal), "10:30")
        let now = cal.date(from: DateComponents(year: 2027, month: 1, day: 8, hour: 15))!
        XCTAssertEqual(LBQuoteBuilder.defaultVisit(now: now, calendar: cal), sat10())
    }
}
