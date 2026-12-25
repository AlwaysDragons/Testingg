import XCTest
@testable import Forge

/// A saved workout or a new / rescheduled / snoozed reminder rewrites the briefing; the status line never hides a failed refresh.
final class BriefingFreshnessMoreTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func reminder(_ id: UUID, at: Date?, done: Bool = false) -> Reminder {
        Reminder(id: id, itemId: nil, areaId: nil, title: "Tello", notes: nil, remindAt: at, repeatRule: nil,
                 notifyMode: "none", appleReminderId: nil, syncStatus: "synced", completedAt: done ? Date() : nil,
                 sourceModifiedAt: nil, updatedAt: Date())
    }

    private func key(_ reminders: [Reminder], workouts: Int = 0) -> String {
        BriefingFreshness.key(now: date(2026, 12, 25, 9), events: nil, items: [], reminders: reminders, workouts: workouts, calendar: cal)
    }

    func testSavedWorkoutChangesTheKey() {
        XCTAssertNotEqual(key([], workouts: 3), key([], workouts: 4))
        XCTAssertEqual(key([], workouts: 4), key([], workouts: 4))
    }

    func testRescheduledOrAddedReminderChangesTheKey() {
        let id = UUID()
        let a = key([reminder(id, at: date(2026, 12, 26, 9))])
        XCTAssertNotEqual(a, key([reminder(id, at: date(2026, 12, 27, 9))]), "date changed")
        XCTAssertNotEqual(a, key([reminder(id, at: date(2026, 12, 26, 9)), reminder(UUID(), at: nil)]), "added")
        XCTAssertEqual(a, key([reminder(id, at: date(2026, 12, 26, 9))]), "same inputs, same key")
    }

    func testHashIsStableAndOrderIndependent() {
        let r1 = reminder(UUID(), at: date(2026, 12, 26, 9)), r2 = reminder(UUID(), at: nil)
        XCTAssertEqual(BriefingFreshness.openRemindersHash([r1, r2]), BriefingFreshness.openRemindersHash([r2, r1]))
        XCTAssertEqual(BriefingFreshness.openRemindersHash([]), BriefingFreshness.openRemindersHash([reminder(UUID(), at: nil, done: true)]))
    }

    func testAnotherDayStillDetectedWithNewParts() {
        let today = key([])
        let yesterday = BriefingFreshness.key(now: date(2026, 12, 24, 9), events: nil, items: [], reminders: [], calendar: cal)
        XCTAssertTrue(BriefingFreshness.isFromAnotherDay(stored: yesterday, current: today))
    }

    func testStatusLine() {
        let written = date(2026, 12, 25, 9, 12)
        XCTAssertEqual(BriefingService.statusLine(createdAt: written, failedAt: nil, calendar: cal), "Updated 9:12 AM")
        XCTAssertEqual(BriefingService.statusLine(createdAt: written, failedAt: date(2026, 12, 25, 11), calendar: cal),
                       "Updated 9:12 AM · couldn't refresh")
        XCTAssertEqual(BriefingService.statusLine(createdAt: nil, failedAt: date(2026, 12, 25, 11), calendar: cal), "Couldn't refresh")
        XCTAssertNil(BriefingService.statusLine(createdAt: nil, failedAt: nil, calendar: cal))
    }
}
