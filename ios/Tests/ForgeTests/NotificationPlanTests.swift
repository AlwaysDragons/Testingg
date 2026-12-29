import XCTest
@testable import Forge

/// Which reminder alerts get scheduled: iOS's 64-slot limit shared with other features, duplicate rows,
/// quiet hours and past times.
final class NotificationPlanTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))!
    }

    private func reminder(_ title: String, at: Date, mode: String = "app") -> Reminder {
        Reminder(id: UUID(), itemId: nil, areaId: nil, title: title, notes: nil, remindAt: at, repeatRule: nil,
                 notifyMode: mode, appleReminderId: nil, syncStatus: "synced", completedAt: nil,
                 sourceModifiedAt: nil, updatedAt: Date())
    }

    func testBudgetLeavesRoomForOtherFeatures() {
        XCTAssertEqual(NotificationScheduler.reminderBudget(otherPending: 0), 50)
        XCTAssertEqual(NotificationScheduler.reminderBudget(otherPending: 20), 40)
        XCTAssertEqual(NotificationScheduler.reminderBudget(otherPending: 80), 8)
    }

    func testDuplicateRowsAlertOnce() {
        let now = date(23, 10)
        let a = reminder("Call Sam", at: date(23, 15))
        let b = reminder("call sam ", at: date(23, 15))
        let c = reminder("Call Sam", at: date(24, 15))
        let out = NotificationScheduler.alerts(for: [a, b, c], quietStart: nil, quietEnd: nil, now: now, limit: 50, calendar: cal)
        XCTAssertEqual(out.map { $0.0.id }, [a.id, c.id])
    }

    func testSkipsPastSilentAndRespectsLimitAndQuietHours() {
        let now = date(23, 10)
        let past = reminder("Past", at: date(23, 9))
        let silent = reminder("Silent", at: date(23, 12), mode: "none")
        let late = reminder("Late", at: date(23, 23))
        let soon = reminder("Soon", at: date(23, 11))
        let out = NotificationScheduler.alerts(for: [past, silent, late, soon], quietStart: "22:00:00", quietEnd: "07:00:00",
                                               now: now, limit: 50, calendar: cal)
        XCTAssertEqual(out.map { $0.0.title }, ["Soon", "Late"])
        XCTAssertEqual(out.last?.1, date(24, 7))
        XCTAssertEqual(NotificationScheduler.alerts(for: [late, soon], quietStart: nil, quietEnd: nil, now: now, limit: 1, calendar: cal).map { $0.0.title }, ["Soon"])
    }
}
