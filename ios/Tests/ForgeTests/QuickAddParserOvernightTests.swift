import XCTest
@testable import Forge

/// Quick-capture phrasings fixed overnight: shorthand days, "tonight at 9", "in an hour",
/// weekend / next week, and "sat"/"sun"/"wed" as ordinary words. Now: Wed Dec 23, 2026, 10 AM New York.
final class QuickAddParserOvernightTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private var now: Date { date(2026, 12, 23, 10) }

    private func parse(_ s: String) -> QuickAddDraft? {
        QuickAddParser.parse(s, now: now, calendar: cal, useSystemDetector: false)
    }

    func testTmrFivePm() {
        let d = parse("tmr 5pm call Sam")
        XCTAssertEqual(d?.kind, .reminder)
        XCTAssertEqual(d?.title, "Call Sam")
        XCTAssertEqual(d?.date, date(2026, 12, 24, 17))
        XCTAssertEqual(d?.dateOnly, false)
    }

    func testTomorrowTypos() {
        XCTAssertEqual(parse("tomorow call mom")?.date, date(2026, 12, 24))
        XCTAssertEqual(parse("call mom tommorow")?.date, date(2026, 12, 24))
    }

    func testNextFri() {
        let d = parse("next fri dentist")
        XCTAssertEqual(d?.title, "Dentist")
        XCTAssertEqual(d?.date, date(2026, 12, 25))
        XCTAssertEqual(d?.dateOnly, true)
    }

    func testTonightAtNineIsEvening() {
        let d = parse("tonight at 9 movie")
        XCTAssertEqual(d?.title, "Movie")
        XCTAssertEqual(d?.date, date(2026, 12, 23, 21))
        // An explicit am/pm is kept as typed.
        XCTAssertEqual(parse("tonight 9pm movie")?.date, date(2026, 12, 23, 21))
    }

    func testInAnHour() {
        let d = parse("in an hour stretch")
        XCTAssertEqual(d?.title, "Stretch")
        XCTAssertEqual(d?.date, date(2026, 12, 23, 11))
    }

    func testAmbiguousWeekdayWordsNeedContext() {
        XCTAssertEqual(parse("sat down with Sam about budget")?.kind, .assistant)
        XCTAssertEqual(parse("sat 10am haircut")?.date, date(2026, 12, 26, 10))
        XCTAssertEqual(parse("on sun brunch")?.date, date(2026, 12, 27))
    }

    func testWeekendAndNextWeek() {
        let w = parse("this weekend clean garage")
        XCTAssertEqual(w?.title, "Clean garage")
        XCTAssertEqual(w?.date, date(2026, 12, 26))
        let n = parse("next week plan trip")
        XCTAssertEqual(n?.title, "Plan trip")
        XCTAssertEqual(n?.date, date(2026, 12, 28))
    }
}
