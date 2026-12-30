import XCTest
@testable import Forge

/// Quick add, round 4: repeats ("every Monday", "daily"), priority ("!!", "urgent"), more day phrasings
/// ("day after tomorrow", "next month", "on the 15th", "28 Dec", "eod", "in 30m") and the one-tap times.
/// Now: Wednesday Dec 23, 2026, 10:00 AM in New York.
final class QuickAddParserRound4Tests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private var now: Date { date(2026, 12, 23, 10) }

    private func parse(_ s: String) -> QuickAddDraft? {
        QuickAddParser.parse(s, now: now, calendar: cal, useSystemDetector: false)
    }

    // MARK: Repeats

    func testEveryMondayAtSevenStartsNextMonday() {
        let d = parse("weigh in every monday at 7am")
        XCTAssertEqual(d?.kind, .reminder)
        XCTAssertEqual(d?.title, "Weigh in")
        XCTAssertEqual(d?.repeatRule, "FREQ=WEEKLY;BYDAY=MO")
        XCTAssertEqual(d?.date, date(2026, 12, 28, 7))
        XCTAssertEqual(d?.dateOnly, false)
    }

    func testSeveralWeekdays() {
        let d = parse("gym every mon, wed and fri 6pm")
        XCTAssertEqual(d?.title, "Gym")
        XCTAssertEqual(d?.repeatRule, "FREQ=WEEKLY;BYDAY=MO,WE,FR")
        // Today is Wednesday and 6 PM is still ahead.
        XCTAssertEqual(d?.date, date(2026, 12, 23, 18))
    }

    func testPluralWeekdays() {
        let d = parse("trash out on tuesdays")
        XCTAssertEqual(d?.kind, .reminder)
        XCTAssertEqual(d?.title, "Trash out")
        XCTAssertEqual(d?.repeatRule, "FREQ=WEEKLY;BYDAY=TU")
        XCTAssertEqual(d?.date, date(2026, 12, 29))
        XCTAssertEqual(d?.dateOnly, true)
    }

    func testEveryDayAndInterval() {
        let d = parse("vitamins every day at 8pm")
        XCTAssertEqual(d?.title, "Vitamins")
        XCTAssertEqual(d?.repeatRule, "FREQ=DAILY")
        XCTAssertEqual(d?.date, date(2026, 12, 23, 20))
        XCTAssertEqual(parse("water plants every 3 days 9am")?.repeatRule, "FREQ=DAILY;INTERVAL=3")
        XCTAssertEqual(parse("mow every other week saturday 9am")?.repeatRule, "FREQ=WEEKLY;INTERVAL=2")
        XCTAssertEqual(parse("standup every weekday 9am")?.repeatRule, "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR")
    }

    func testEveryMorningIsDailyAtNine() {
        let d = parse("stretch every morning")
        XCTAssertEqual(d?.title, "Stretch")
        XCTAssertEqual(d?.repeatRule, "FREQ=DAILY")
        XCTAssertEqual(d?.date, date(2026, 12, 24, 9))   // 9 AM already passed today
    }

    func testRepeatWithoutTimeAsks() {
        let d = parse("pay rent monthly")
        XCTAssertEqual(d?.kind, .reminder)
        XCTAssertEqual(d?.title, "Pay rent")
        XCTAssertEqual(d?.repeatRule, "FREQ=MONTHLY")
        XCTAssertNil(d?.date)
    }

    func testRepeatWordThatIsPartOfTheName() {
        // "daily standup" with a time: repeats, keeps the name.
        let d = parse("daily standup 9:30am")
        XCTAssertEqual(d?.title, "Daily standup")
        XCTAssertEqual(d?.repeatRule, "FREQ=DAILY")
        // Without any time it's only a guess: the assistant sorts it.
        XCTAssertEqual(parse("weekly review notes")?.kind, .assistant)
    }

    func testTaskWithRepeat() {
        let d = parse("todo clean the fridge every week friday")
        XCTAssertEqual(d?.kind, .task)
        XCTAssertEqual(d?.title, "Clean the fridge")
        XCTAssertEqual(d?.repeatRule, "FREQ=WEEKLY")
        XCTAssertEqual(d?.date, date(2026, 12, 25))
    }

    func testMonthIsNotMonday() {
        XCTAssertEqual(parse("budget check every month")?.repeatRule, "FREQ=MONTHLY")
    }

    // MARK: Priority

    func testPriorityMarks() {
        let d = parse("todo fix the sink !!!")
        XCTAssertEqual(d?.kind, .task)
        XCTAssertEqual(d?.title, "Fix the sink")
        XCTAssertEqual(d?.priority, 3)
        XCTAssertEqual(parse("todo email coach !!")?.priority, 2)
        XCTAssertEqual(parse("todo p3 tidy desk")?.priority, 1)
    }

    func testUrgentWithoutDayIsATask() {
        let d = parse("urgent call the landlord")
        XCTAssertEqual(d?.kind, .task)
        XCTAssertEqual(d?.title, "Call the landlord")
        XCTAssertEqual(d?.priority, 3)
        XCTAssertNil(d?.date)
    }

    func testExclamationInsideAWordIsNotPriority() {
        let d = parse("call mom! tomorrow 5pm")
        XCTAssertEqual(d?.priority, 0)
        XCTAssertEqual(d?.title, "Call mom!")
    }

    func testPriorityLabel() {
        XCTAssertEqual(QuickAddParser.priorityLabel(3), "High priority")
        XCTAssertEqual(QuickAddParser.priorityLabel(1), "Low priority")
        XCTAssertNil(QuickAddParser.priorityLabel(0))
    }

    // MARK: More days

    func testDayAfterTomorrow() {
        let d = parse("dentist day after tomorrow at 2pm")
        XCTAssertEqual(d?.title, "Dentist")
        XCTAssertEqual(d?.date, date(2026, 12, 25, 14))
    }

    func testDayBeforeMonth() {
        XCTAssertEqual(parse("pay card 28 dec")?.date, date(2026, 12, 28))
        XCTAssertEqual(parse("renew license 3rd of march")?.date, date(2027, 3, 3))
        XCTAssertEqual(parse("renew license 3rd of march")?.title, "Renew license")
    }

    func testNextMonthAndEndOfMonth() {
        XCTAssertEqual(parse("check tires next month")?.date, date(2027, 1, 23))
        XCTAssertEqual(parse("invoice end of the month")?.date, date(2026, 12, 31))
        XCTAssertEqual(parse("invoice end of the month")?.title, "Invoice")
    }

    func testOnTheFifteenth() {
        XCTAssertEqual(parse("pay phone bill on the 15th")?.date, date(2027, 1, 15))
        XCTAssertEqual(parse("pay phone bill on the 15th")?.title, "Pay phone bill")
        XCTAssertEqual(parse("rent on the 31st")?.date, date(2026, 12, 31))
    }

    func testEndOfDay() {
        let d = parse("send report by eod")
        XCTAssertEqual(d?.title, "Send report")
        XCTAssertEqual(d?.date, date(2026, 12, 23, 17))
    }

    func testShortRelativeUnits() {
        XCTAssertEqual(parse("check oven in 30m")?.date, date(2026, 12, 23, 10, 30))
        XCTAssertEqual(parse("move car in 2h")?.date, date(2026, 12, 23, 12))
        XCTAssertEqual(parse("tea in half an hour")?.date, date(2026, 12, 23, 10, 30))
        XCTAssertEqual(parse("dentist checkup in 6 months")?.date, date(2027, 6, 23))
        XCTAssertEqual(parse("dentist checkup in 6 months")?.dateOnly, true)
    }

    func testOldPhrasingsUnchanged() {
        XCTAssertEqual(parse("call in 2 hours")?.date, date(2026, 12, 23, 12))
        XCTAssertEqual(parse("text Sam Friday 5pm")?.repeatRule, nil)
        XCTAssertEqual(parse("spent 12 on lunch")?.kind, .expense)
        XCTAssertEqual(parse("bench 185x5")?.kind, .workout)
    }

    // MARK: One-tap times

    func testQuickTimesMorning() {
        let t = QuickAddParser.quickTimes(now: now, calendar: cal)
        XCTAssertEqual(t.map(\.label), ["In 1 hour", "This evening", "Tomorrow 9 AM", "Monday 9 AM"])
        XCTAssertEqual(t[0].date, date(2026, 12, 23, 11))
        XCTAssertEqual(t[1].date, date(2026, 12, 23, 18))
        XCTAssertEqual(t[3].date, date(2026, 12, 28, 9))
    }

    func testQuickTimesLateAndRounding() {
        let t = QuickAddParser.quickTimes(now: date(2026, 12, 23, 18, 12), calendar: cal)
        XCTAssertEqual(t.map(\.label), ["In 1 hour", "Tonight", "Tomorrow 9 AM", "Monday 9 AM"])
        XCTAssertEqual(t[0].date, date(2026, 12, 23, 19, 15))
        // Sunday: Monday is already tomorrow, so no separate Monday chip.
        let sunday = QuickAddParser.quickTimes(now: date(2026, 12, 27, 22), calendar: cal)
        XCTAssertEqual(sunday.map(\.label), ["In 1 hour", "Tomorrow 9 AM"])
    }

    // MARK: Reminders screen quick add

    private func reminder(_ s: String) -> QuickAddDraft? {
        QuickAddParser.reminderDraft(s, now: now, calendar: cal, useSystemDetector: false)
    }

    func testRemindersLineReadsTimeAndRepeat() {
        let d = reminder("call Sam fri 5pm")
        XCTAssertEqual(d?.title, "Call Sam")
        XCTAssertEqual(d?.date, date(2026, 12, 25, 17))
        let r = reminder("trash out every tuesday 7pm")
        XCTAssertEqual(r?.title, "Trash out")
        XCTAssertEqual(r?.repeatRule, "FREQ=WEEKLY;BYDAY=TU")
        XCTAssertEqual(r?.date, date(2026, 12, 29, 19))
    }

    func testRemindersLineWithoutTimeKeepsTitle() {
        // Always a reminder, even text the Home parser would call an expense or a guess; no date means the default slot.
        let d = reminder("spent too long on email")
        XCTAssertEqual(d?.kind, .reminder)
        XCTAssertEqual(d?.title, "Spent too long on email")
        XCTAssertNil(d?.date)
        let name = reminder("weekly review")
        XCTAssertEqual(name?.title, "Weekly review")
        XCTAssertNil(name?.repeatRule)
        XCTAssertNil(reminder("   "))
    }
}
