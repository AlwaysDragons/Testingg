import XCTest
@testable import Forge

final class LiftStalenessTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func day(_ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: 18))! }

    func testOverTwoWeeksCollapses() {
        XCTAssertEqual(LiftStaleness.choice(title: "Bench Press", latest: day(11), now: day(25), calendar: cal), .content, "14 days: still shown")
        XCTAssertEqual(LiftStaleness.choice(title: "Bench Press", latest: day(10), now: day(25), calendar: cal),
                       .shrink("Bench Press: last set 15 days ago · Gym → Progress"))
    }
}
