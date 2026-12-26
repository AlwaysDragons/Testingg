import XCTest
@testable import Forge

final class FormatterCacheTests: XCTestCase {
    private func calendar(_ tz: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: tz)!
        return c
    }

    func testSameFormatIsReused() {
        let c = calendar("America/Chicago")
        XCTAssertTrue(FormatterCache.posix("h a", calendar: c) === FormatterCache.posix("h a", calendar: c))
    }

    func testTimeZoneIsPartOfTheKey() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 08:00 UTC
        let utc = FormatterCache.posix("h:mm a", calendar: calendar("UTC")).string(from: date)
        let chicago = FormatterCache.posix("h:mm a", calendar: calendar("America/Chicago")).string(from: date)
        XCTAssertEqual(utc, "8:00 AM")
        XCTAssertEqual(chicago, "2:00 AM")
    }

    func testReminderClockStillReadsTheSame() {
        let c = calendar("UTC")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ReminderDates.clock(date, calendar: c), "8 AM")
        XCTAssertEqual(ReminderDates.clock(date.addingTimeInterval(30 * 60), calendar: c), "8:30 AM")
    }
}
