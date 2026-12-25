import XCTest
@testable import Forge

/// Snoozing a repeating reminder moves one occurrence; the series keeps its days and time (America/Chicago).
final class ReminderRepeatTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private let mwf = SimpleRRule("FREQ=WEEKLY;BYDAY=MO,WE,FR")!

    // Dec 25 2026 is a Friday; Sat 26, Mon 28, Wed 30.

    func testWeighInSittingOnSaturdayReadsAsSnoozedAndGoesBackToMonday() {
        let sat7 = date(2026, 12, 26, 7)
        XCTAssertTrue(ReminderRepeat.isOffPattern(rule: mwf, at: sat7, calendar: cal))
        XCTAssertEqual(ReminderRepeat.snoozeNote(rule: mwf, at: sat7, anchor: nil, now: date(2026, 12, 25, 10), calendar: cal),
                       "Snoozed · next repeat Mon 7 AM")
        XCTAssertEqual(ReminderRepeat.nextAfterDone(rule: mwf, at: sat7, anchor: nil, now: date(2026, 12, 26, 7, 5), calendar: cal),
                       date(2026, 12, 28, 7))
    }

    func testSnoozedTimeOfDayDoesNotDriftTheSeries() {
        let fri7 = date(2026, 12, 25, 7)
        let anchor = ReminderRepeat.anchorForSnooze(rule: mwf, current: fri7, existing: nil, calendar: cal)
        XCTAssertEqual(anchor, fri7)
        let snoozed = date(2026, 12, 26, 9, 13)
        XCTAssertEqual(ReminderRepeat.nextAfterDone(rule: mwf, at: snoozed, anchor: anchor, now: date(2026, 12, 26, 9, 20), calendar: cal),
                       date(2026, 12, 28, 7), "Monday 7 AM, not 9:13")
    }

    func testSnoozingTwiceKeepsTheFirstSlot() {
        let fri7 = date(2026, 12, 25, 7)
        XCTAssertEqual(ReminderRepeat.anchorForSnooze(rule: mwf, current: date(2026, 12, 26, 9, 13), existing: fri7, calendar: cal), fri7)
        // An off-pattern time is never taken as the series slot.
        XCTAssertNil(ReminderRepeat.anchorForSnooze(rule: mwf, current: date(2026, 12, 26, 7), existing: nil, calendar: cal))
        XCTAssertNil(ReminderRepeat.anchorForSnooze(rule: nil, current: fri7, existing: nil, calendar: cal), "not repeating")
    }

    func testSnoozeWithinTheDayNamesTheNextRepeat() {
        let mon7 = date(2026, 12, 28, 7)
        XCTAssertEqual(ReminderRepeat.snoozeNote(rule: mwf, at: date(2026, 12, 28, 9), anchor: mon7, now: date(2026, 12, 28, 8), calendar: cal),
                       "Snoozed · next repeat Wed 7 AM")
    }

    func testOnScheduleHasNoNote() {
        let mon7 = date(2026, 12, 28, 7)
        XCTAssertNil(ReminderRepeat.snoozeNote(rule: mwf, at: mon7, anchor: nil, now: date(2026, 12, 25, 10), calendar: cal))
        XCTAssertNil(ReminderRepeat.snoozeNote(rule: mwf, at: mon7, anchor: mon7, now: date(2026, 12, 25, 10), calendar: cal), "snooze undone")
        XCTAssertNil(ReminderRepeat.snoozeNote(rule: nil, at: mon7, anchor: nil, now: date(2026, 12, 25, 10), calendar: cal))
    }

    func testPlainWeeklySnoozeReturnsToItsWeekday() {
        let weekly = SimpleRRule("FREQ=WEEKLY")!
        let fri7 = date(2026, 12, 25, 7)
        XCTAssertEqual(ReminderRepeat.nextAfterDone(rule: weekly, at: date(2026, 12, 26, 9), anchor: fri7, now: date(2026, 12, 26, 9, 1), calendar: cal),
                       date(2027, 1, 1, 7))
    }

    func testDateOnlyDailyAcrossMidnightStaysDateOnly() {
        let daily = SimpleRRule("FREQ=DAILY")!
        let dec25 = date(2026, 12, 25)   // midnight = date-only
        let next = ReminderRepeat.nextAfterDone(rule: daily, at: date(2026, 12, 25, 23, 30), anchor: dec25, now: date(2026, 12, 25, 23, 45), calendar: cal)
        XCTAssertEqual(next, date(2026, 12, 26))
        XCTAssertTrue(ReminderDates.isDateOnly(next, calendar: cal))
        // Done just after midnight: the next day, not the one that just started.
        let after = ReminderRepeat.nextAfterDone(rule: daily, at: date(2026, 12, 26, 0, 30), anchor: date(2026, 12, 26), now: date(2026, 12, 26, 0, 31), calendar: cal)
        XCTAssertEqual(after, date(2026, 12, 27))
    }

    func testDaylightSavingKeepsWallClockTime() {
        // DST starts Sun Mar 8 2026 in Chicago.
        let monday = SimpleRRule("FREQ=WEEKLY;BYDAY=MO")!
        let next = ReminderRepeat.nextAfterDone(rule: monday, at: date(2026, 3, 3, 9), anchor: date(2026, 3, 2, 7), now: date(2026, 3, 3, 9, 5), calendar: cal)
        XCTAssertEqual(next, date(2026, 3, 9, 7))
        XCTAssertEqual(cal.component(.hour, from: next), 7)
    }

    func testAnchorsArePerReminderAndClear() {
        let defaults = UserDefaults(suiteName: "ReminderRepeatTests")!
        defaults.removePersistentDomain(forName: "ReminderRepeatTests")
        let a = UUID(), b = UUID()
        let t = date(2026, 12, 25, 7)
        ReminderRepeat.setAnchor(t, for: a, defaults: defaults)
        XCTAssertEqual(ReminderRepeat.anchor(a, defaults: defaults), t)
        XCTAssertNil(ReminderRepeat.anchor(b, defaults: defaults))
        ReminderRepeat.setAnchor(nil, for: a, defaults: defaults)
        XCTAssertNil(ReminderRepeat.anchor(a, defaults: defaults))
    }
}
