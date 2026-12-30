import XCTest
@testable import Forge

/// Round 5 everyday: one-tap event moves, timeline status labels, Today's day summary, snooze choices,
/// birthday labels, check-in words, concert calendar drafts and filter counts.
final class EverydayRound5Tests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func event(_ title: String, _ start: Date, _ end: Date, allDay: Bool = false) -> CalEvent {
        CalEvent(id: title, title: title, start: start, end: end, isAllDay: allDay, calendarTitle: "Work", colorHex: nil)
    }

    private func reminder(_ title: String, at: Date) -> Reminder {
        Reminder(id: UUID(), itemId: nil, areaId: nil, title: title, notes: nil, remindAt: at, repeatRule: nil,
                 notifyMode: "app", appleReminderId: nil, syncStatus: "synced", completedAt: nil,
                 sourceModifiedAt: nil, updatedAt: Date())
    }

    // MARK: Event moves

    func testShiftKeepsLength() {
        let s = date(2026, 12, 30, 14), e = date(2026, 12, 30, 15, 30)
        let m = EventShift.shifted(start: s, end: e, .later15, calendar: cal)
        XCTAssertEqual(m.start, date(2026, 12, 30, 14, 15))
        XCTAssertEqual(m.end, date(2026, 12, 30, 15, 45))
        let h = EventShift.shifted(start: s, end: e, .later60, calendar: cal)
        XCTAssertEqual(h.start, date(2026, 12, 30, 15))
        XCTAssertEqual(EventShift.shifted(start: s, end: e, .later30, calendar: cal).end, date(2026, 12, 30, 16))
    }

    func testTomorrowKeepsClockTimeAcrossDST() {
        // Clocks fall back on Nov 1, 2026: +24 h would land at 8 AM.
        let s = date(2026, 10, 31, 9), e = date(2026, 10, 31, 10)
        let m = EventShift.shifted(start: s, end: e, .tomorrow, calendar: cal)
        XCTAssertEqual(m.start, date(2026, 11, 1, 9))
        XCTAssertEqual(m.end.timeIntervalSince(m.start), 3600)
    }

    func testAvailableShifts() {
        let now = date(2026, 12, 30, 10)
        XCTAssertEqual(EventShift.available(isAllDay: true, writable: true, start: now.addingTimeInterval(3600), now: now), [])
        XCTAssertEqual(EventShift.available(isAllDay: false, writable: false, start: now.addingTimeInterval(3600), now: now), [])
        XCTAssertEqual(EventShift.available(isAllDay: false, writable: true, start: now.addingTimeInterval(-60), now: now), [.tomorrow])
        XCTAssertEqual(EventShift.available(isAllDay: false, writable: true, start: now.addingTimeInterval(3600), now: now), EventShift.allCases)
    }

    // MARK: Timeline status

    func testTimelineStatus() {
        let now = date(2026, 12, 30, 10)
        XCTAssertEqual(TimelineStatus.label(start: now.addingTimeInterval(25 * 60), end: nil, now: now), "In 25 min")
        XCTAssertEqual(TimelineStatus.label(start: now.addingTimeInterval(65 * 60), end: nil, now: now), "In 1 h 5 min")
        XCTAssertEqual(TimelineStatus.label(start: now.addingTimeInterval(30), end: nil, now: now), "Starting now")
        XCTAssertNil(TimelineStatus.label(start: now.addingTimeInterval(3 * 3600), end: nil, now: now))
        XCTAssertNil(TimelineStatus.label(start: now.addingTimeInterval(90 * 60), end: nil, now: now, horizonMinutes: 60))
        XCTAssertEqual(TimelineStatus.label(start: now.addingTimeInterval(-600), end: now.addingTimeInterval(90 * 60), now: now), "1 h 30 min left")
        XCTAssertNil(TimelineStatus.label(start: now.addingTimeInterval(-600), end: now.addingTimeInterval(-60), now: now))
        XCTAssertEqual(TimelineStatus.duration(3600), "1 h")
        XCTAssertEqual(TimelineStatus.duration(10), "1 min")
    }

    func testDaySummary() {
        let now = date(2026, 12, 30, 10)
        XCTAssertNil(DaySummary.text(TodayLayout.Day()))
        let ev = TimelineEntry(kind: .event(event("Class", now, now.addingTimeInterval(3600))), time: now, end: now.addingTimeInterval(3600))
        let r1 = TimelineEntry(kind: .reminder(reminder("Call", at: now.addingTimeInterval(7200))), time: now.addingTimeInterval(7200), end: nil)
        let r2 = TimelineEntry(kind: .reminder(reminder("Pay", at: now.addingTimeInterval(9000))), time: now.addingTimeInterval(9000), end: nil)
        var day = TodayLayout.Day()
        day.nowNext = [ev]
        day.later = [.free(start: now, end: now.addingTimeInterval(3600)), .entry(r1), .entry(r2)]
        XCTAssertEqual(DaySummary.text(day), "1 event · 2 reminders left today")
    }

    // MARK: Snooze

    func testSnoozeMorningWeekday() {
        let now = date(2026, 12, 30, 10)   // Wednesday
        let c = SnoozeChoices.choices(at: nil, now: now, calendar: cal)
        XCTAssertEqual(c.map(\.kind), [.hour, .laterToday, .evening, .tomorrow, .weekend, .nextWeek])
        XCTAssertEqual(c[0].date, date(2026, 12, 30, 11))
        XCTAssertEqual(c[1].date, date(2026, 12, 30, 13))
        XCTAssertEqual(c[2].date, date(2026, 12, 30, 18))
        XCTAssertEqual(c[3].date, date(2026, 12, 31, 10))
        XCTAssertEqual(c[4].date, date(2027, 1, 2, 9))
        XCTAssertEqual(c[5].date, date(2027, 1, 6, 10))
        XCTAssertEqual(c[3].detail(now: now, calendar: cal), "Tomorrow 10 AM")
    }

    func testSnoozeAfternoonSkipsDuplicateEvening() {
        let c = SnoozeChoices.choices(at: nil, now: date(2026, 12, 30, 15), calendar: cal)
        XCTAssertEqual(c.map(\.kind), [.hour, .laterToday, .tomorrow, .weekend, .nextWeek])
    }

    func testSnoozeFridayNight() {
        let now = date(2027, 1, 1, 21, 30)   // Friday
        let c = SnoozeChoices.choices(at: nil, now: now, calendar: cal)
        XCTAssertEqual(c.map(\.kind), [.hour, .tomorrow, .nextWeek])
        XCTAssertEqual(c[0].date, date(2027, 1, 1, 22, 30))
    }

    func testSnoozeDateOnlyStaysDateOnly() {
        let c = SnoozeChoices.choices(at: date(2026, 12, 28), now: date(2026, 12, 30, 10), calendar: cal)
        XCTAssertEqual(c.first { $0.kind == .tomorrow }?.date, date(2026, 12, 31))
        XCTAssertEqual(c.first { $0.kind == .nextWeek }?.date, date(2027, 1, 6))
    }

    // MARK: Birthdays

    func testBirthdayWhen() {
        let now = date(2026, 12, 30, 10)
        XCTAssertEqual(BirthdayLabels.when("2026-12-30", now: now, calendar: cal), "Today")
        XCTAssertEqual(BirthdayLabels.when("2026-12-31", now: now, calendar: cal), "Tomorrow")
        XCTAssertEqual(BirthdayLabels.when("2027-01-03", now: now, calendar: cal), "In 4 days")
        XCTAssertEqual(BirthdayLabels.when("2027-01-09", now: now, calendar: cal), "Sat, Jan 9")
        XCTAssertEqual(BirthdayLabels.when("nope", now: now, calendar: cal), "nope")
        XCTAssertEqual(BirthdayLabels.subtitle(next: "2026-12-31", turns: 30, now: now, calendar: cal), "Tomorrow · turns 30")
        XCTAssertEqual(BirthdayLabels.subtitle(next: "2026-12-31", turns: nil, now: now, calendar: cal), "Tomorrow")
        XCTAssertTrue(BirthdayLabels.isSoon("2026-12-31", now: now, calendar: cal))
        XCTAssertFalse(BirthdayLabels.isSoon("2027-01-03", now: now, calendar: cal))
    }

    func testBirthdayAccessibility() {
        let now = date(2026, 12, 30, 10)
        XCTAssertEqual(BirthdayLabels.accessibility(name: "Jake", next: "2026-12-31", turns: 30, now: now, calendar: cal),
                       "Jake's birthday is tomorrow, turning 30")
        XCTAssertEqual(BirthdayLabels.accessibility(name: "Jake", next: "2027-01-03", turns: nil, now: now, calendar: cal),
                       "Jake's birthday is in 4 days")
        XCTAssertEqual(BirthdayLabels.accessibility(name: "Jake", next: "2027-01-09", turns: nil, now: now, calendar: cal),
                       "Jake's birthday is on Sat, Jan 9")
    }

    func testBirthdayMessageURL() {
        XCTAssertEqual(BirthdayLabels.messageURL(phone: "(205) 555-0100", name: "Jake Miller")?.absoluteString,
                       "sms:2055550100&body=Happy%20birthday,%20Jake.")
        XCTAssertNil(BirthdayLabels.messageURL(phone: nil, name: "Jake"))
        XCTAssertNil(BirthdayLabels.messageURL(phone: "12", name: "Jake"))
        // An ampersand in a name can't break out of the body.
        let url = BirthdayLabels.messageURL(phone: "+12055550100", name: "A&B")?.absoluteString ?? ""
        XCTAssertTrue(url.hasPrefix("sms:+12055550100&body="))
        XCTAssertFalse(url.dropFirst("sms:+12055550100&body=".count).contains("&"))
    }

    func testBirthdayText() {
        XCTAssertEqual(BirthdayLabels.birthdayText("1998-03-03", calendar: cal), "March 3, 1998")
        XCTAssertEqual(BirthdayLabels.birthdayText("1900-03-03", calendar: cal), "March 3")
        XCTAssertNil(BirthdayLabels.birthdayText(nil, calendar: cal))
        XCTAssertNil(BirthdayLabels.birthdayText("x", calendar: cal))
    }

    // MARK: Check-ins

    func testCheckinWords() {
        XCTAssertEqual(CheckinWords.summary(mood: 4, energy: 3), "Mood good · energy steady")
        XCTAssertEqual(CheckinWords.summary(mood: nil, energy: 5), "Energy energized")
        XCTAssertEqual(CheckinWords.summary(mood: 1, energy: nil), "Mood very low")
        XCTAssertNil(CheckinWords.summary(mood: nil, energy: nil))
        XCTAssertNil(CheckinWords.summary(mood: 9, energy: 0))
    }

    // MARK: Concerts

    func testConcertDraftTimed() {
        let c = Concert(artist: "Hozier", venue: "Oak Mountain Amphitheatre", showDate: "2027-01-09", showTime: "19:30:00",
                        genre: "Indie", whyFit: "You like Noah Kahan")
        let d = ConcertCalendarDraft.make(c, calendar: cal)
        XCTAssertEqual(d?.title, "Hozier")
        XCTAssertEqual(d?.start, date(2027, 1, 9, 19, 30))
        XCTAssertEqual(d?.end, date(2027, 1, 9, 22, 30))
        XCTAssertEqual(d?.isAllDay, false)
        XCTAssertEqual(d?.location, "Oak Mountain Amphitheatre, Birmingham, AL")
        XCTAssertEqual(d?.notes, "Indie\nYou like Noah Kahan")
    }

    func testConcertDraftAllDayAndBadDate() {
        let c = Concert(artist: "X", venue: "Iron City", city: nil, showDate: "2027-01-09")
        let d = ConcertCalendarDraft.make(c, calendar: cal)
        XCTAssertEqual(d?.isAllDay, true)
        XCTAssertEqual(d?.start, date(2027, 1, 9))
        XCTAssertEqual(d?.end, date(2027, 1, 10))
        XCTAssertEqual(d?.location, "Iron City")
        XCTAssertNil(d?.notes ?? nil)
        XCTAssertNil(ConcertCalendarDraft.make(Concert(artist: "X", venue: "Y", showDate: "soon"), calendar: cal))
        // A broken time falls back to all day rather than midnight.
        XCTAssertEqual(ConcertCalendarDraft.make(Concert(artist: "X", venue: "Y", showDate: "2027-01-09", showTime: "25:00:00"), calendar: cal)?.isAllDay, true)
    }

    func testConcertFilterSegments() {
        XCTAssertEqual(ConcertFilter.pending.segmentTitle(count: 3), "Pending 3")
        XCTAssertEqual(ConcertFilter.pending.segmentTitle(count: 0), "Pending")
        XCTAssertEqual(ConcertFilter.yes.segmentTitle(count: 150), "Yes 99+")
        XCTAssertEqual(ConcertFilter.past.segmentTitle(count: 5), "Past")
        XCTAssertEqual(ConcertFilter.yes.segmentAccessibility(count: 1), "Yes, 1 show")
        XCTAssertEqual(ConcertFilter.no.segmentAccessibility(count: 0), "No, 0 shows")
    }
}
