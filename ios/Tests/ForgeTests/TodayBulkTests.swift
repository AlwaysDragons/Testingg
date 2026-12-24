import XCTest
@testable import Forge

/// Today's Overdue menu: move every overdue to-do at once (Phase 4 "Today").
final class TodayBulkTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func item(_ title: String, due: Date?) -> Item {
        Item(id: UUID(), areaId: UUID(), parentId: nil, title: title, status: "not_started", progress: 0, priority: 0,
             dueDate: due, recurrence: nil, tags: [], data: .object([:]), completedAt: nil, createdAt: Date(), updatedAt: Date())
    }

    func testDoAllTodayKeepsDateOnlyAndFutureTimes() {
        let now = date(2026, 12, 24, 10, 0)
        let dateOnly = item("Flyers", due: date(2026, 11, 18))
        let timed = item("Call", due: date(2026, 12, 20, 15, 30))
        let moves = TodayLayout.bulkDue([dateOnly, timed], .today, now: now, calendar: cal)
        XCTAssertEqual(moves.count, 2)
        XCTAssertEqual(moves[0].due, date(2026, 12, 24))            // still date-only, today
        XCTAssertEqual(moves[1].due, date(2026, 12, 24, 15, 30))    // same time of day, still ahead today
    }

    func testTomorrowAndDropDate() {
        let now = date(2026, 12, 24, 10, 0)
        let a = item("A", due: date(2026, 12, 1))
        XCTAssertEqual(TodayLayout.bulkDue([a], .tomorrow, now: now, calendar: cal).first?.due, date(2026, 12, 25))
        let dropped = TodayLayout.bulkDue([a], .clearDate, now: now, calendar: cal)
        XCTAssertEqual(dropped.count, 1)
        XCTAssertNil(dropped.first?.due ?? nil)
    }

    func testItemsWithoutDueDateAreSkipped() {
        XCTAssertTrue(TodayLayout.bulkDue([item("No date", due: nil)], .today).isEmpty)
    }
}
