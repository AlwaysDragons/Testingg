import XCTest
@testable import Forge

/// Apple Reminders two-way sync of repeat rules: imported repeats are adopted, in-app repeat edits
/// are pushed, and Apple repeats the app can't express are never touched.
final class ReminderMergeRepeatTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(_ rule: String?, status: String = "synced") -> Reminder {
        Reminder(id: UUID(), itemId: nil, areaId: nil, title: "Weigh in", notes: nil, remindAt: t0, repeatRule: rule,
                 notifyMode: "app", appleReminderId: "A1", syncStatus: status, completedAt: nil,
                 sourceModifiedAt: t0, updatedAt: t0)
    }

    private func apple(_ rule: String?, hasRecurrence: Bool? = nil) -> AppleReminder {
        AppleReminder(id: "A1", listId: "L", title: "Weigh in", notes: nil, due: t0, isCompleted: false, completedAt: nil,
                      lastModified: t0, hasAlarm: false, repeatRule: rule, hasRecurrence: hasRecurrence ?? (rule != nil))
    }

    func testSameRepeatIsNoOp() {
        XCTAssertEqual(ReminderMerge.plan(rows: [row("FREQ=DAILY")], apple: [apple("FREQ=DAILY")]), [])
    }

    func testAppleRepeatAdoptedForSyncedRow() {
        let r = row(nil)
        let ek = apple("FREQ=WEEKLY;BYDAY=MO,WE,FR")
        XCTAssertEqual(ReminderMerge.plan(rows: [r], apple: [ek]), [.updateRow(r.id, from: ek)])
    }

    func testInAppRepeatEditIsPushed() {
        let r = row("FREQ=DAILY", status: "pending_push")
        XCTAssertEqual(ReminderMerge.plan(rows: [r], apple: [apple(nil)]), [.updateApple(r, appleId: "A1")])
    }

    @MainActor func testUnexpressibleAppleRepeatIsLeftAlone() {
        XCTAssertFalse(ReminderMerge.repeatDiffers(row(nil), apple(nil, hasRecurrence: true)))
        XCTAssertEqual(ReminderMerge.plan(rows: [row(nil)], apple: [apple(nil, hasRecurrence: true)]), [])
        XCTAssertNil(ReminderSync.fields(from: apple(nil, hasRecurrence: true))["repeat_rule"])
    }

    func testEquivalentRuleSpellingsMatch() {
        XCTAssertFalse(ReminderMerge.repeatDiffers(row("RRULE:FREQ=WEEKLY;BYDAY=FR,MO"), apple("FREQ=WEEKLY;BYDAY=MO,FR")))
    }
}

/// Repeat stepping for long-overdue reminders.
final class SimpleRRuleJumpTests: XCTestCase {
    func testLongOverdueDailyLandsOnNextOccurrenceAfterNow() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let start = cal.date(from: DateComponents(year: 2005, month: 3, day: 1, hour: 7))!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 10))!
        let next = SimpleRRule(freq: .daily).next(after: start, now: now, calendar: cal)
        XCTAssertEqual(next, cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 7)))
        let monthly = SimpleRRule(freq: .monthly).next(after: cal.date(from: DateComponents(year: 2026, month: 1, day: 31, hour: 9))!, now: now, calendar: cal)
        XCTAssertEqual(monthly, cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 9)))
    }
}
