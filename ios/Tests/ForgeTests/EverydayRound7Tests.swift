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

    // MARK: Birthday reminder → person

    private func person(_ name: String, phone: String? = nil) -> Person {
        Person(id: UUID(), name: name, birthday: "1998-03-03", lastContacted: nil, notes: nil,
               giftIdeas: .array([.string("Vinyl")]), contactEveryDays: nil, phone: phone)
    }

    func testBirthdayReminderTitle() {
        XCTAssertEqual(BirthdayReminder.personName(fromTitle: "Jake Miller's birthday tomorrow"), "Jake Miller")
        XCTAssertEqual(BirthdayReminder.personName(fromTitle: "Jake’s birthday tomorrow"), "Jake")
        XCTAssertEqual(BirthdayReminder.personName(fromTitle: "  Ana's Birthday "), "Ana")
        XCTAssertNil(BirthdayReminder.personName(fromTitle: "Buy Jake's birthday gift"))
        XCTAssertNil(BirthdayReminder.personName(fromTitle: "'s birthday tomorrow"))
        XCTAssertNil(BirthdayReminder.personName(fromTitle: "Call mom"))
    }

    func testBirthdayReminderFindsPerson() {
        let jake = person("Jáke  Miller", phone: "205-555-0101")
        let people = [person("Sam"), jake]
        XCTAssertEqual(BirthdayReminder.person(for: "jake miller's birthday tomorrow", in: people)?.id, jake.id)
        XCTAssertNil(BirthdayReminder.person(for: "Pat's birthday tomorrow", in: people))
        XCTAssertNotNil(BirthdayLabels.messageURL(phone: jake.phone, name: jake.name))
    }

    // MARK: Concerts: Yes → Add to Calendar offer

    func testConcertCalendarOffer() {
        let c = Concert(artist: "Hozier", venue: "Legacy Arena", showDate: "2027-02-10")
        XCTAssertTrue(ConcertCalendarOffer.shouldOffer(c, today: "2026-12-30"))
        XCTAssertTrue(ConcertCalendarOffer.shouldOffer(c, today: "2027-02-10"))   // tonight's show
        XCTAssertFalse(ConcertCalendarOffer.shouldOffer(c, today: "2027-02-11"))  // past
        var yes = c; yes.decision = .yes
        XCTAssertFalse(ConcertCalendarOffer.shouldOffer(yes, today: "2026-12-30"))   // was already a yes
        var bad = c; bad.showDate = ""
        XCTAssertFalse(ConcertCalendarOffer.shouldOffer(bad, today: "2026-12-30"))
    }

    // MARK: Weekly review suggestions

    func testWeeklyPlanAlreadyAdded() {
        let area = UUID(), other = UUID()
        func item(_ t: String, _ a: UUID, done: Bool = false) -> Item {
            Item(id: UUID(), areaId: a, parentId: nil, title: t, status: done ? "done" : "not_started", progress: 0, priority: 0,
                 dueDate: nil, recurrence: nil, tags: [], data: .emptyObject, completedAt: nil, createdAt: Date(), updatedAt: Date())
        }
        let items = [item("Plan meals ", area), item("Call bank", area, done: true), item("Stretch", other)]
        XCTAssertTrue(WeeklyPlan.alreadyAdded(title: "plan meals", areaId: area, items: items))
        XCTAssertFalse(WeeklyPlan.alreadyAdded(title: "Call bank", areaId: area, items: items))   // done: suggest again
        XCTAssertFalse(WeeklyPlan.alreadyAdded(title: "Stretch", areaId: area, items: items))     // other area
        XCTAssertTrue(WeeklyPlan.alreadyAdded(title: "Stretch", areaId: nil, items: items))
        XCTAssertFalse(WeeklyPlan.alreadyAdded(title: "  ", areaId: nil, items: items))
    }
}
