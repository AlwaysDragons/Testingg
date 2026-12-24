import XCTest
@testable import Forge

/// Home rows open the exact thing (event ids), and similar reminder/event suggestions (spec items 14 and 27).
final class LinkingTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func reminder(_ title: String, at: Date?) -> Reminder {
        Reminder(id: UUID(), itemId: nil, areaId: nil, title: title, notes: nil, remindAt: at, repeatRule: nil,
                 notifyMode: "none", appleReminderId: nil, syncStatus: "synced", completedAt: nil,
                 sourceModifiedAt: nil, updatedAt: Date())
    }

    private func event(_ title: String, _ start: Date, _ end: Date, allDay: Bool = false) -> CalEvent {
        CalEvent(id: "E1:ABC@\(Int(start.timeIntervalSince1970))", title: title, start: start, end: end,
                 isAllDay: allDay, calendarTitle: "Home", colorHex: nil)
    }

    // MARK: Event ids

    func testCalEventRefSplitsIdentifierAndStart() {
        let ref = CalEventRef("A1B2:C3@1700000000")
        XCTAssertEqual(ref?.identifier, "A1B2:C3")
        XCTAssertEqual(ref?.start, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(CalEventRef("plain-id")?.identifier, "plain-id")
        XCTAssertNil(CalEventRef("plain-id")?.start)
        XCTAssertNil(CalEventRef(""))
        XCTAssertNil(CalEventRef("@1700000000"))
    }

    func testCalendarLineOpensTheNextEvent() {
        let now = date(2026, 12, 24, 9)
        let e = event("Dentist", date(2026, 12, 24, 10), date(2026, 12, 24, 11))
        let line = Overview.calendarLine([e], now: now, calendar: cal)
        XCTAssertEqual(line.target, .event(e.id))
    }

    func testCalendarLineWithNothingLeftOpensToday() {
        let now = date(2026, 12, 24, 20)
        let e = event("Dentist", date(2026, 12, 24, 10), date(2026, 12, 24, 11))
        XCTAssertEqual(Overview.calendarLine([e], now: now, calendar: cal).target, .calendar)
    }

    // MARK: Similar entries

    func testSimilarTitles() {
        XCTAssertTrue(SimilarEntries.isSimilar("Bros: holiday pressure washing push", "Holiday pressure washing push"))
        XCTAssertTrue(SimilarEntries.isSimilar("Dentist", "Dentist appointment"))
        XCTAssertFalse(SimilarEntries.isSimilar("Dentist", "Gym"))
        XCTAssertFalse(SimilarEntries.isSimilar("Call Sam about the day", "Day at the beach"))   // filler words don't count
        XCTAssertFalse(SimilarEntries.isSimilar("", "Dentist"))
    }

    func testMatchNeedsTheSameDay() {
        let push = event("Holiday pressure washing push", date(2026, 12, 24), date(2026, 12, 25), allDay: true)
        let same = reminder("Bros: holiday pressure washing push", at: date(2026, 12, 24, 9))
        let other = reminder("Bros: holiday pressure washing push", at: date(2026, 12, 26, 9))
        XCTAssertEqual(SimilarEntries.match(same, events: [push], calendar: cal)?.id, push.id)
        XCTAssertNil(SimilarEntries.match(other, events: [push], calendar: cal))
        XCTAssertNil(SimilarEntries.match(reminder("Bros: holiday pressure washing push", at: nil), events: [push], calendar: cal))
    }

    func testLinksAndDismissalsAreRemembered() {
        let defaults = UserDefaults(suiteName: "LinkingTests")!
        defaults.removePersistentDomain(forName: "LinkingTests")
        let id = UUID()
        XCTAssertNil(ReminderEventLinks.link(for: id, defaults: defaults))
        ReminderEventLinks.save(.init(eventId: "E1@1", title: "Push"), for: id, defaults: defaults)
        XCTAssertEqual(ReminderEventLinks.link(for: id, defaults: defaults)?.title, "Push")
        ReminderEventLinks.unlink(id, defaults: defaults)
        XCTAssertNil(ReminderEventLinks.link(for: id, defaults: defaults))
        XCTAssertFalse(ReminderEventLinks.isDismissed("E1@1", for: id, defaults: defaults))
        ReminderEventLinks.dismiss("E1@1", for: id, defaults: defaults)
        XCTAssertTrue(ReminderEventLinks.isDismissed("E1@1", for: id, defaults: defaults))
        XCTAssertFalse(ReminderEventLinks.isDismissed("E2@1", for: id, defaults: defaults))
        defaults.removePersistentDomain(forName: "LinkingTests")
    }

    // MARK: Gym today

    private func workout(_ title: String, _ start: Date) -> HevyWorkout {
        HevyWorkout(id: title + "\(start.timeIntervalSince1970)", title: title, description: nil, startTime: start,
                    endTime: start.addingTimeInterval(3600), updatedAt: nil, exercises: [])
    }

    func testLastSessionOfTodaysSplit() {
        let now = date(2026, 12, 24, 9)
        let pushOld = workout("Push A", date(2026, 12, 10, 18))
        let pushNew = workout("Push B", date(2026, 12, 17, 18))
        let pull = workout("Pull", date(2026, 12, 20, 18))
        let pushToday = workout("Push C", date(2026, 12, 24, 7))   // today's own session isn't "last time"
        let category: (HevyWorkout) -> TrainingCategory = { $0.title.hasPrefix("Push") ? .push : .pull }
        let last = GymToday.lastSession(of: .push, in: [pushOld, pull, pushNew, pushToday], category: category, now: now, calendar: cal)
        XCTAssertEqual(last?.title, "Push B")
        XCTAssertNil(GymToday.lastSession(of: .legs, in: [pushOld, pull], category: category, now: now, calendar: cal))
    }
}
