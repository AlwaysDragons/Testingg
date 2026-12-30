import XCTest
@testable import Forge

/// Round 8 everyday: Today's progress header, Heads up, streaks, journal dates, inbox File all.
final class EverydayRound8Tests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        // Device time zone: document dates are read with LifeCoding.parse, which uses it (as in EverydayRound6Tests).
        c.timeZone = .current
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi))!
    }

    private func item(due: Date?, done: Date? = nil, habit: Bool = false) -> Item {
        Item(id: UUID(), areaId: UUID(), parentId: nil, title: "t", status: done == nil ? "not_started" : "done", progress: 0, priority: 0,
             dueDate: due, recurrence: habit ? "daily" : nil, tags: [], data: .null, completedAt: done, createdAt: Date(), updatedAt: Date())
    }

    private func reminder(at: Date?, done: Date? = nil) -> Reminder {
        Reminder(id: UUID(), itemId: nil, areaId: nil, title: "r", notes: nil, remindAt: at, repeatRule: nil, notifyMode: "app",
                 appleReminderId: nil, syncStatus: "synced", completedAt: done, sourceModifiedAt: nil, updatedAt: Date())
    }

    // MARK: Streaks

    func testStreakCountsBackFromToday() {
        let now = day(2026, 12, 30, 9)
        XCTAssertEqual(DayStreak.count(["2026-12-30", "2026-12-29", "2026-12-28", "2026-12-26"], now: now, calendar: cal), 3)
    }

    func testStreakNotBrokenUntilTodayEnds() {
        let now = day(2026, 12, 30, 9)
        XCTAssertEqual(DayStreak.count(["2026-12-29", "2026-12-28"], now: now, calendar: cal), 2)
        XCTAssertEqual(DayStreak.count(["2026-12-28"], now: now, calendar: cal), 0)
        XCTAssertEqual(DayStreak.count([String](), now: now, calendar: cal), 0)
        // Duplicates (morning + evening the same day) count once.
        XCTAssertEqual(DayStreak.count(["2026-12-30", "2026-12-30", "2026-12-29"], now: now, calendar: cal), 2)
    }

    func testStreakAcrossMonthAndYear() {
        let now = day(2027, 1, 1, 8)
        XCTAssertEqual(DayStreak.count(["2027-01-01", "2026-12-31", "2026-12-30"], now: now, calendar: cal), 3)
        XCTAssertNil(DayStreak.label(1))
        XCTAssertEqual(DayStreak.label(4), "4 days in a row")
    }

    // MARK: Today progress

    func testProgressCountsTodayAndOverdueOnly() {
        let now = day(2026, 12, 30, 14)
        let items = [
            item(due: day(2026, 12, 30)),                              // open, today
            item(due: day(2026, 12, 28)),                              // open, overdue
            item(due: day(2026, 12, 31)),                              // tomorrow: not counted
            item(due: day(2026, 12, 30), done: day(2026, 12, 30, 10)), // done today
            item(due: nil, done: day(2026, 12, 29, 10)),               // done yesterday: not counted
            item(due: day(2026, 12, 30), habit: true),                 // habits: not counted
            item(due: nil),                                            // no date: not counted
        ]
        let reminders = [
            reminder(at: day(2026, 12, 30, 18)),                       // later today
            reminder(at: day(2027, 1, 2, 9)),                          // later: not counted
            reminder(at: day(2026, 12, 29, 9), done: day(2026, 12, 30, 8)),
            reminder(at: nil),                                         // no time: not counted
        ]
        let p = TodayProgress.compute(items: items, reminders: reminders, now: now, calendar: cal)
        XCTAssertEqual(p.done, 2)
        XCTAssertEqual(p.open, 3)
        XCTAssertEqual(p.total, 5)
        XCTAssertEqual(p.fraction, 0.4, accuracy: 0.0001)
        XCTAssertEqual(p.line, "3 left · 2 done")
        XCTAssertEqual(p.accessibility, "2 of 5 done today, 3 left")
    }

    func testProgressLines() {
        XCTAssertEqual(TodayProgress(done: 0, open: 0).line, "Nothing due today")
        XCTAssertEqual(TodayProgress(done: 0, open: 0).fraction, 0)
        XCTAssertEqual(TodayProgress(done: 3, open: 0).line, "All done for today · 3 finished")
        XCTAssertEqual(TodayProgress(done: 1, open: 0).line, "All done for today · 1 finished")
        XCTAssertEqual(TodayProgress(done: 0, open: 2).line, "2 to do today")
        XCTAssertEqual(TodayProgress(done: 3, open: 0).accessibility, "3 of 3 done today, all done")
    }

    func testGreetingAndDate() {
        XCTAssertEqual(TodayProgress.greeting(now: day(2026, 12, 30, 7), calendar: cal), "Good morning")
        XCTAssertEqual(TodayProgress.greeting(now: day(2026, 12, 30, 13), calendar: cal), "Good afternoon")
        XCTAssertEqual(TodayProgress.greeting(now: day(2026, 12, 30, 19), calendar: cal), "Good evening")
        XCTAssertEqual(TodayProgress.greeting(now: day(2026, 12, 30, 2), calendar: cal), "Up late")
        XCTAssertEqual(TodayProgress.dateLine(now: day(2026, 12, 30, 7), calendar: cal), "Wednesday, Dec 30")
    }

    // MARK: Heads up

    func testHeadsUpPicksSoonThingsInOrder() {
        let now = day(2026, 12, 30, 10)
        let jake = UUID(), sam = UUID()
        let birthdays = [
            Birthday(id: jake, name: "Jake", next: "2026-12-31", turns: 30),
            Birthday(id: sam, name: "Sam", next: "2027-01-10", turns: nil),     // too far
            Birthday(id: jake, name: "Jake", next: "2026-12-31", turns: 30),    // duplicate row
        ]
        let docs = [
            LifeDocument(id: UUID(), title: "Passport", category: nil, notes: nil, locationNote: nil, expiresAt: "2027-01-05", filePath: nil),
            LifeDocument(id: UUID(), title: "License", category: nil, notes: nil, locationNote: nil, expiresAt: "2026-12-27", filePath: nil),
            LifeDocument(id: UUID(), title: "Old card", category: nil, notes: nil, locationNote: nil, expiresAt: "2025-01-01", filePath: nil),
            LifeDocument(id: UUID(), title: "Lease", category: nil, notes: nil, locationNote: nil, expiresAt: "2027-06-01", filePath: nil),
        ]
        let concerts = [
            Concert(artist: "Band A", venue: "Iron City", showDate: "2026-12-30", showTime: "20:00:00", decision: .yes),
            Concert(artist: "Band B", venue: "Saturn", showDate: "2026-12-31", decision: .pending),   // not a Yes
            Concert(artist: "Band C", venue: "", showDate: "2027-01-02", decision: .yes),
        ]
        let rows = HeadsUp.build(birthdays: birthdays, documents: docs, concerts: concerts, now: now, calendar: cal)
        XCTAssertEqual(rows.map(\.title), ["License", "Band A", "Jake's birthday", "Band C", "Passport"])
        XCTAssertEqual(rows[0].detail, "Expired 3 days ago")
        XCTAssertTrue(rows[0].urgent)
        XCTAssertEqual(rows[1].detail, "Tonight · 8 PM · Iron City")
        XCTAssertEqual(rows[2].detail, "Tomorrow · turns 30")
        XCTAssertEqual(rows[3].detail, "Sat, Jan 2")
        XCTAssertEqual(rows[4].detail, "Expires Jan 5")
        XCTAssertFalse(rows[4].urgent)
    }

    func testHeadsUpCapsRows() {
        let now = day(2026, 12, 30, 10)
        let docs = (0..<8).map { i in
            LifeDocument(id: UUID(), title: "Doc \(i)", category: nil, notes: nil, locationNote: nil, expiresAt: "2027-01-0\(i + 1)", filePath: nil)
        }
        XCTAssertEqual(HeadsUp.build(birthdays: [], documents: docs, concerts: [], now: now, calendar: cal).count, HeadsUp.maxRows)
        XCTAssertTrue(HeadsUp.build(birthdays: [], documents: [], concerts: [], now: now, calendar: cal).isEmpty)
    }

    // MARK: Journal

    func testJournalDateLabels() {
        let now = day(2026, 12, 30, 21)
        XCTAssertEqual(JournalDates.label("2026-12-30", now: now, calendar: cal), "Today")
        XCTAssertEqual(JournalDates.label("2026-12-29", now: now, calendar: cal), "Yesterday")
        XCTAssertEqual(JournalDates.label("2026-12-28", now: now, calendar: cal), "Monday")
        XCTAssertEqual(JournalDates.label("2026-12-20", now: now, calendar: cal), "Sun, Dec 20")
        XCTAssertEqual(JournalDates.label("2025-12-20", now: now, calendar: cal), "Dec 20, 2025")
        XCTAssertEqual(JournalDates.label("garbage", now: now, calendar: cal), "garbage")
    }

    func testWordCount() {
        XCTAssertEqual(JournalDates.wordCount("Gym, then work.\nCalled mom — good talk."), 7)
        XCTAssertEqual(JournalDates.wordLabel("one"), "1 word")
        XCTAssertNil(JournalDates.wordLabel("  \n — "))
        XCTAssertEqual(JournalDates.wordLabel("a b c"), "3 words")
    }

    // MARK: Inbox

    func testInboxFileAllOnlyTakesSuggested() {
        let plan = InboxBulk.plan([1, 2, 3, 4]) { $0 % 2 == 0 ? "Gym" : nil }
        XCTAssertEqual(plan.map(\.id), [2, 4])
        XCTAssertEqual(plan.map(\.area), ["Gym", "Gym"])
        XCTAssertEqual(InboxBulk.title(1), "File 1 with its suggestion")
        XCTAssertEqual(InboxBulk.title(3), "File 3 with suggestions")
    }

    // MARK: Upcoming by day

    func testUpcomingGroupsByDay() {
        let now = day(2026, 12, 30, 10)   // Wednesday
        let a = reminder(at: day(2026, 12, 31, 9))
        let b = reminder(at: day(2027, 1, 1, 8))
        let c = reminder(at: day(2027, 1, 20, 8))
        let d = reminder(at: nil)
        let e = reminder(at: day(2026, 12, 31, 18))
        let groups = UpcomingGroups.group([d, c, a, b, e], now: now, calendar: cal)
        XCTAssertEqual(groups.map(\.title), ["Tomorrow", "Friday · Jan 1", "Later", "No date"])
        XCTAssertEqual(groups[0].reminders.map(\.id), [a.id, e.id])
        XCTAssertEqual(groups[2].reminders.map(\.id), [c.id])
        XCTAssertTrue(UpcomingGroups.group([], now: now, calendar: cal).isEmpty)
    }

    // MARK: Check-in "Last time"

    func testCheckinLastTime() {
        let now = day(2026, 12, 30, 8)
        let rows: [(type: String, date: String, mood: Int?, energy: Int?)] = [
            ("morning", "2026-12-30", 5, 5),   // today: not "last time"
            ("morning", "2026-12-29", 4, 2),
            ("evening", "2026-12-29", 1, 1),   // other type
            ("morning", "2026-12-20", 3, 3),
            ("morning", "2026-12-28", nil, nil),
        ]
        let line = CheckinLastTime.line(type: "morning", checkins: rows, before: "2026-12-30", now: now, calendar: cal)
        XCTAssertEqual(line, "Last morning · Yesterday · " + CheckinWords.summary(mood: 4, energy: 2)!)
        XCTAssertNil(CheckinLastTime.line(type: "morning", checkins: [], before: "2026-12-30", now: now, calendar: cal))
    }
}
