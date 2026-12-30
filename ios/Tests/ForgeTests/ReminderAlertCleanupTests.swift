import XCTest
@testable import Forge

/// Banners left in Notification Center for reminders that were done, deleted or snoozed are cleared.
final class ReminderAlertCleanupTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))!
    }

    private func reminder(at: Date?, done: Bool = false, status: String = "synced", mode: String = "app") -> Reminder {
        Reminder(id: UUID(), itemId: nil, areaId: nil, title: "R", notes: nil, remindAt: at, repeatRule: nil,
                 notifyMode: mode, appleReminderId: nil, syncStatus: status, completedAt: done ? Date() : nil,
                 sourceModifiedAt: nil, updatedAt: Date())
    }

    private func id(_ r: Reminder) -> String { ReminderAlertCleanup.prefix + r.id.uuidString }

    func testDoneDeletedSnoozedAreStale() {
        let now = date(23, 10)
        let fired = reminder(at: date(23, 9))
        let done = reminder(at: date(23, 9), done: true)
        let deleting = reminder(at: date(23, 9), status: "pending_delete")
        let snoozed = reminder(at: date(23, 11))
        let silenced = reminder(at: date(23, 9), mode: "none")
        let unknown = ReminderAlertCleanup.prefix + UUID().uuidString
        let ids = [fired, done, deleting, snoozed, silenced].map(id) + [unknown, "checkin.morning"]
        let stale = ReminderAlertCleanup.staleDelivered(ids, reminders: [fired, done, deleting, snoozed, silenced], now: now, calendar: cal)
        XCTAssertEqual(Set(stale), Set([done, deleting, snoozed, silenced].map(id)))
    }

    func testDateOnlyTodayAlreadyAlertedStays() {
        // A date-only reminder for today alerted at 9 AM; at 10 AM its banner still applies.
        let r = reminder(at: cal.startOfDay(for: date(23, 12)))
        XCTAssertTrue(ReminderAlertCleanup.staleDelivered([id(r)], reminders: [r], now: date(23, 10), calendar: cal).isEmpty)
        // Before 9 AM it hasn't alerted yet, so a banner from an earlier date is stale.
        XCTAssertEqual(ReminderAlertCleanup.staleDelivered([id(r)], reminders: [r], now: date(23, 8), calendar: cal), [id(r)])
    }
}
