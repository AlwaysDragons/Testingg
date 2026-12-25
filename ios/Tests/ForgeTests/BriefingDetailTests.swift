import XCTest
@testable import Forge

final class BriefingDetailTests: XCTestCase {
    func testParsesLabelsMarkersAndTimes() {
        let rows = BriefingDetailRow.parse("- Calendar: Learn and Play 8-11 AM.\n- Overdue: 7 reminders\n- Free 11:00-23:00\n\n- a\n- b")
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows[0].label, "Calendar"); XCTAssertEqual(rows[0].text, "Learn and Play 8-11 AM"); XCTAssertEqual(rows[0].symbol, "calendar")
        XCTAssertEqual(rows[1].symbol, "exclamationmark.circle")
        XCTAssertNil(rows[2].label, "a time's colon is not a label")
        XCTAssertEqual(rows[2].text, "Free 11:00-23:00")
        XCTAssertTrue(BriefingDetailRow.parse(nil).isEmpty)
    }

    func testBriefingFromTheMorningIsOutdatedInTheEvening() {
        let cal = Calendar.current
        let day = cal.startOfDay(for: Date())
        let morning = day.addingTimeInterval(7 * 3600)
        let evening = day.addingTimeInterval(19 * 3600)
        let event = CalEvent(id: "1", title: "Learn and Play", start: day.addingTimeInterval(8 * 3600), end: day.addingTimeInterval(11 * 3600),
                             isAllDay: false, calendarTitle: "Work", colorHex: nil)
        XCTAssertTrue(BriefingFreshness.isOutdated(createdAt: morning, now: evening, events: nil))
        XCTAssertTrue(BriefingFreshness.isOutdated(createdAt: morning, now: day.addingTimeInterval(11.5 * 3600), events: [event]), "event ended since")
        XCTAssertFalse(BriefingFreshness.isOutdated(createdAt: morning, now: day.addingTimeInterval(7.5 * 3600), events: [event]))
        XCTAssertTrue(BriefingFreshness.isOutdated(createdAt: nil, now: evening, events: nil))
    }
}
