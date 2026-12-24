import XCTest
@testable import Forge

/// The briefing is rewritten when an event starts or ends, something is completed, or the time of day changes (Phase 1 item 5).
final class BriefingFreshnessTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func event(_ start: Date, _ end: Date) -> CalEvent {
        CalEvent(id: "E@\(Int(start.timeIntervalSince1970))", title: "Learn and Play", start: start, end: end,
                 isAllDay: false, calendarTitle: "Work", colorHex: nil)
    }

    private func item(completed: Date?) -> Item {
        Item(id: UUID(), areaId: UUID(), parentId: nil, title: "Task", status: completed == nil ? "not_started" : "done", progress: 0,
             priority: 0, dueDate: nil, recurrence: nil, tags: [], data: .object([:]), completedAt: completed, createdAt: Date(), updatedAt: Date())
    }

    func testEventStartAndEndChangeTheKey() {
        let shift = event(date(2026, 12, 24, 8), date(2026, 12, 24, 11))
        let k = { (now: Date) in BriefingFreshness.key(now: now, events: [shift], items: [], reminders: [], calendar: self.cal) }
        XCTAssertEqual(k(date(2026, 12, 24, 7, 0)), k(date(2026, 12, 24, 7, 30)))
        XCTAssertNotEqual(k(date(2026, 12, 24, 7, 59)), k(date(2026, 12, 24, 8, 1)))     // started
        XCTAssertEqual(k(date(2026, 12, 24, 9)), k(date(2026, 12, 24, 10, 8)))
        XCTAssertNotEqual(k(date(2026, 12, 24, 10, 59)), k(date(2026, 12, 24, 11, 1)))   // ended
    }

    func testTimeOfDayChangesTheKey() {
        let k = { (now: Date) in BriefingFreshness.key(now: now, events: nil, items: [], reminders: [], calendar: self.cal) }
        XCTAssertNotEqual(k(date(2026, 12, 24, 11, 59)), k(date(2026, 12, 24, 12, 0)))
        XCTAssertNotEqual(k(date(2026, 12, 24, 16, 59)), k(date(2026, 12, 24, 17, 0)))
        XCTAssertEqual(k(date(2026, 12, 24, 13)), k(date(2026, 12, 24, 16)))
    }

    func testCompletingSomethingChangesTheKey() {
        let now = date(2026, 12, 24, 10)
        let before = BriefingFreshness.key(now: now, events: [], items: [item(completed: nil)], reminders: [], calendar: cal)
        let after = BriefingFreshness.key(now: now, events: [], items: [item(completed: date(2026, 12, 24, 9, 55))], reminders: [], calendar: cal)
        XCTAssertNotEqual(before, after)
        // Something finished yesterday doesn't count today.
        let old = BriefingFreshness.key(now: now, events: [], items: [item(completed: date(2026, 12, 23, 18))], reminders: [], calendar: cal)
        XCTAssertEqual(before, old)
    }

    func testStaleAndCooldownRules() {
        XCTAssertFalse(BriefingFreshness.isStale(stored: nil, current: "a"))
        XCTAssertFalse(BriefingFreshness.isStale(stored: "a", current: "a"))
        XCTAssertTrue(BriefingFreshness.isStale(stored: "a", current: "b"))
        XCTAssertTrue(BriefingFreshness.isFromAnotherDay(stored: "2026-12-23|t1|e0.0|d0.0", current: "2026-12-24|t1|e0.0|d0.0"))
        XCTAssertFalse(BriefingFreshness.isFromAnotherDay(stored: "2026-12-24|t1|e0.0|d0.0", current: "2026-12-24|t2|e0.0|d0.0"))
        let now = date(2026, 12, 24, 10)
        XCTAssertTrue(BriefingFreshness.cooledDown(last: nil, now: now))
        XCTAssertFalse(BriefingFreshness.cooledDown(last: now.addingTimeInterval(-60), now: now))
        XCTAssertTrue(BriefingFreshness.cooledDown(last: now.addingTimeInterval(-6 * 60), now: now))
    }
}
