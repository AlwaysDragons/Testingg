import XCTest
@testable import Forge

/// Round 7 everyday journeys: voice/quick-add reminder → alert, morning check-in alerts, bare evening times.
final class EverydayRound7Tests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi))!
    }

    private func parse(_ s: String, now: Date) -> QuickAddDraft? {
        QuickAddParser.parse(s, now: now, calendar: cal, useSystemDetector: false)
    }

    // MARK: Bare "at 9" in the afternoon

    func testBareMorningHourSaidInAfternoonMeansTonight() {
        let now = day(2026, 12, 30, 14)
        XCTAssertEqual(parse("call mom at 9", now: now)?.date, day(2026, 12, 30, 21))
        XCTAssertEqual(parse("gym at 8:30", now: now)?.date, day(2026, 12, 30, 20, 30))
        XCTAssertEqual(parse("remind me to take meds at 10", now: now)?.date, day(2026, 12, 30, 22))
    }

    func testBareHourKeepsMorningRulesOtherwise() {
        // Morning: a passed "at 9" is still tomorrow morning (existing rule).
        XCTAssertEqual(parse("gym at 9", now: day(2026, 12, 30, 10))?.date, day(2026, 12, 31, 9))
        // Spelled-out am stays am.
        XCTAssertEqual(parse("gym at 9am", now: day(2026, 12, 30, 14))?.date, day(2026, 12, 31, 9))
        // Evening already passed too: tomorrow morning.
        XCTAssertEqual(parse("gym at 9", now: day(2026, 12, 30, 22))?.date, day(2026, 12, 31, 9))
        // An explicit day keeps the morning reading.
        XCTAssertEqual(parse("dentist tomorrow at 9", now: day(2026, 12, 30, 14))?.date, day(2026, 12, 31, 9))
        // Leading zero reads as a 24-hour time.
        XCTAssertEqual(parse("standup 09:00", now: day(2026, 12, 30, 14))?.date, day(2026, 12, 31, 9))
        // "this morning" is a part of day, not a bare hour.
        XCTAssertNotEqual(parse("call Sam this morning", now: day(2026, 12, 30, 14))?.date, day(2026, 12, 30, 21))
    }

    // MARK: Alert note under a saved reminder

    func testAlertNote() {
        let now = day(2026, 12, 30, 14)
        let at = day(2026, 12, 30, 17)
        func note(_ at: Date, mode: String = "app", enabled: Bool = true, permission: ReminderAlertNote.Permission = .allowed,
                  quiet: (String, String)? = nil) -> String? {
            ReminderAlertNote.note(at: at, mode: mode, notificationsEnabled: enabled, permission: permission,
                                   quietStart: quiet?.0, quietEnd: quiet?.1, now: now, calendar: cal)
        }
        XCTAssertNil(note(at))
        XCTAssertNil(note(at, mode: "reminders_app"))
        XCTAssertEqual(note(at, mode: "none"), "No alert: this reminder is silent.")
        XCTAssertEqual(note(at, enabled: false), "Notifications are off. Turn them on in Settings → Reminders.")
        XCTAssertEqual(note(at, permission: .denied), "Notifications are off for Forge in iOS Settings, so this won't alert.")
        XCTAssertEqual(note(day(2026, 12, 30, 13)), "That time has passed, so it won't alert.")
        XCTAssertEqual(note(day(2026, 12, 30, 23), quiet: ("22:00:00", "07:00:00")), "Alert at Tomorrow 7 AM, after quiet hours.")
        XCTAssertEqual(note(day(2026, 12, 31)), "Alert at 9 AM that day.")
    }

    // MARK: Check-in alerts

    func testCheckinFireDatesSkipDoneAndPast() {
        let morning = 8 * 60
        let early = day(2026, 12, 30, 6)
        XCTAssertEqual(CheckinAlertPlan.fireDates(minutes: morning, doneToday: false, now: early, days: 3, calendar: cal),
                       [day(2026, 12, 30, 8), day(2026, 12, 31, 8), day(2027, 1, 1, 8)])
        XCTAssertEqual(CheckinAlertPlan.fireDates(minutes: morning, doneToday: true, now: early, days: 3, calendar: cal),
                       [day(2026, 12, 31, 8), day(2027, 1, 1, 8)])
        // Past today's time: starts tomorrow.
        XCTAssertEqual(CheckinAlertPlan.fireDates(minutes: morning, doneToday: false, now: day(2026, 12, 30, 9), days: 2, calendar: cal),
                       [day(2026, 12, 31, 8)])
        XCTAssertEqual(CheckinAlertPlan.fireDates(minutes: morning, doneToday: false, now: early, days: 0, calendar: cal), [])
    }

    func testCheckinIdsRoundTrip() {
        let id = CheckinAlertPlan.id(type: "morning", at: day(2026, 12, 30, 8), calendar: cal)
        XCTAssertEqual(id, "checkin.morning.2026-12-30")
        XCTAssertTrue(id.hasPrefix("checkin."))   // the tap handler's prefix
        XCTAssertEqual(CheckinAlertPlan.type(fromNotificationId: id), "morning")
        XCTAssertEqual(CheckinAlertPlan.type(fromNotificationId: "checkin.evening"), "evening")   // old repeating id
        XCTAssertNil(CheckinAlertPlan.type(fromNotificationId: "checkin.other"))
        XCTAssertNil(CheckinAlertPlan.type(fromNotificationId: "review.weekly"))
    }
}
