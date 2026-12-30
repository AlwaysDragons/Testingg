import XCTest
@testable import Forge

/// Round 8: the date line under Home's greeting.
final class HomeDateLineTests: XCTestCase {
    func testUSDate() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let d = cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12))!
        XCTAssertEqual(HomeDateLine.text(d, calendar: cal, locale: Locale(identifier: "en_US")), "Wednesday, December 30")
    }
}
