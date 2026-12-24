import XCTest
@testable import Forge

/// The on-device quick-add parser behind Home's "+". Fixed calendar, time zone and "now"
/// (Wednesday Dec 23, 2026, 10:00 AM in New York); Foundation's detector is off so results don't
/// depend on the machine's clock.
final class QuickAddParserTests: XCTestCase {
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

    // MARK: Reminders

    func testWeekdayAndTime() {
        let d = parse("text Sam Friday 5pm")
        XCTAssertEqual(d?.kind, .reminder)
        XCTAssertEqual(d?.title, "Text Sam")
        XCTAssertEqual(d?.date, date(2026, 12, 25, 17))
        XCTAssertEqual(d?.dateOnly, false)
    }

    func testDayWithoutTimeIsDateOnlyMidnight() {
        let d = parse("call mom tomorrow")
        XCTAssertEqual(d?.kind, .reminder)
        XCTAssertEqual(d?.title, "Call mom")
        XCTAssertEqual(d?.dateOnly, true)
        XCTAssertEqual(d?.date, ReminderDates.dateOnly(date(2026, 12, 24, 15), calendar: cal))
        XCTAssertTrue(ReminderDates.isDateOnly(d!.date!, calendar: cal))
    }

    func testRemindMeWithoutTimeAsksForOne() {
        let d = parse("remind me to pay rent")
        XCTAssertEqual(d?.kind, .reminder)
        XCTAssertEqual(d?.title, "Pay rent")
        XCTAssertNil(d?.date)
    }

    func testBareHourReadsAsAfternoon() {
        let d = parse("dentist at 3")
        XCTAssertEqual(d?.title, "Dentist")
        XCTAssertEqual(d?.date, date(2026, 12, 23, 15))
    }

    func testPassedTimeWithoutDayMeansTomorrow() {
        XCTAssertEqual(parse("gym at 9")?.date, date(2026, 12, 24, 9))
        XCTAssertEqual(parse("standup 8:30am")?.date, date(2026, 12, 24, 8, 30))
    }

    func testMonthDay() {
        let d = parse("pay bill Dec 28")
        XCTAssertEqual(d?.title, "Pay bill")
        XCTAssertEqual(d?.date, date(2026, 12, 28))
        XCTAssertEqual(d?.dateOnly, true)
        // Already past this year: next year's.
        XCTAssertEqual(parse("renew passport jan 5")?.date, date(2027, 1, 5))
    }

    func testRelativeAndTonight() {
        let inTwo = parse("call in 2 hours")
        XCTAssertEqual(inTwo?.title, "Call")
        XCTAssertEqual(inTwo?.date, date(2026, 12, 23, 12))
        let tonight = parse("tonight dinner with Ana")
        XCTAssertEqual(tonight?.title, "Dinner with Ana")
        XCTAssertEqual(tonight?.date, date(2026, 12, 23, 20))
    }

    func testSameWeekdayMeansNextWeek() {
        XCTAssertEqual(parse("Wednesday standup")?.date, date(2026, 12, 30))
    }

    func testWhenLabelIsTwelveHour() {
        XCTAssertEqual(QuickAddParser.whenLabel(date(2026, 12, 25, 17), dateOnly: false, calendar: cal), "Friday, Dec 25 at 5 PM")
        XCTAssertEqual(QuickAddParser.whenLabel(date(2026, 12, 25, 17, 30), dateOnly: false, calendar: cal), "Friday, Dec 25 at 5:30 PM")
        XCTAssertEqual(QuickAddParser.whenLabel(date(2026, 12, 24), dateOnly: true, calendar: cal), "Thursday, Dec 24")
    }

    // MARK: Expenses

    func testSpentOnLunch() {
        let d = parse("spent 12 on lunch")
        XCTAssertEqual(d?.kind, .expense)
        XCTAssertEqual(d?.amount, 12)
        XCTAssertEqual(d?.title, "Lunch")
        XCTAssertEqual(d?.category, "food")
    }

    func testOtherExpenseForms() {
        let gas = parse("paid $40.50 for gas")
        XCTAssertEqual(gas?.amount, 40.5)
        XCTAssertEqual(gas?.category, "transport")
        XCTAssertEqual(parse("lunch $12")?.amount, 12)
        let bare = parse("spent 8")
        XCTAssertEqual(bare?.kind, .expense)
        XCTAssertEqual(bare?.title, "Expense")
        XCTAssertEqual(bare?.category, "other")
    }

    // MARK: Measurements

    func testMeasurement() {
        let d = parse("waist 32 in")
        XCTAssertEqual(d?.kind, .measurement)
        XCTAssertEqual(d?.measurementType, "waist")
        XCTAssertEqual(d?.amount, 32)
        XCTAssertEqual(d?.unit, "in")
        XCTAssertEqual(parse("Waist 81 cm")?.unit, "cm")
    }

    func testMeasurementUnitsNeverInvented() {
        let w = parse("weight 181.4")
        XCTAssertEqual(w?.measurementType, "weight")
        XCTAssertEqual(w?.amount, 181.4)
        XCTAssertNil(w?.unit)   // the sheet uses the user's unit setting
        let bf = parse("body fat 18")
        XCTAssertEqual(bf?.measurementType, "body_fat")
        XCTAssertEqual(bf?.unit, "%")
    }

    // MARK: Workout sets

    func testWorkoutSet() {
        let d = parse("bench 185x5")
        XCTAssertEqual(d?.kind, .workout)
        XCTAssertEqual(d?.title, "Bench 185 × 5")
        XCTAssertEqual(d?.amount, 185)
        XCTAssertEqual(d?.reps, 5)
        XCTAssertNil(d?.unit)
        let s = parse("squat 100 kg x 5 x 3")
        XCTAssertEqual(s?.title, "Squat 100 kg × 5 × 3")
        XCTAssertEqual(s?.unit, "kg")
        XCTAssertEqual(s?.sets, 3)
    }

    // MARK: Tasks, notes, assistant

    func testPlainTextGoesToAssistant() {
        let d = parse("buy milk")
        XCTAssertEqual(d?.kind, .assistant)
        XCTAssertEqual(d?.sure, false)
        XCTAssertEqual(d?.title, "Buy milk")
    }

    func testPrefixes() {
        XCTAssertEqual(parse("todo buy milk")?.kind, .task)
        XCTAssertEqual(parse("todo buy milk")?.title, "Buy milk")
        XCTAssertEqual(parse("note: felt great after the run")?.kind, .note)
        XCTAssertEqual(parse("note: felt great after the run")?.title, "Felt great after the run")
        XCTAssertNil(parse("   "))
    }

    func testTaskWithDueDay() {
        let d = parse("todo call Sam friday")
        XCTAssertEqual(d?.kind, .task)
        XCTAssertEqual(d?.title, "Call Sam")
        XCTAssertEqual(d?.date, date(2026, 12, 25))
        XCTAssertEqual(d?.dateOnly, true)
    }

    func testTimeInsideTitleKeepsTheRest() {
        let d = parse("buy flowers at market 5pm")
        XCTAssertEqual(d?.kind, .reminder)
        XCTAssertEqual(d?.title, "Buy flowers at market")
        XCTAssertEqual(d?.date, date(2026, 12, 23, 17))
    }

    // MARK: Areas

    func testSuggestedArea() {
        let bros = QuickAddParser.AreaRef(id: UUID(), name: "Lawn Bros", kind: "custom")
        let gym = QuickAddParser.AreaRef(id: UUID(), name: "Gym", kind: "gym")
        let tasks = QuickAddParser.AreaRef(id: UUID(), name: "To-dos", kind: "tasks")
        let areas = [bros, gym, tasks]
        XCTAssertEqual(QuickAddParser.suggestedArea(for: parse("Bros: mow Smith yard tomorrow")!, areas: areas), bros.id)
        XCTAssertEqual(QuickAddParser.suggestedArea(for: parse("bench 185x5")!, areas: areas), gym.id)
        var task = parse("buy milk")!
        task.kind = .task
        XCTAssertEqual(QuickAddParser.suggestedArea(for: task, areas: areas), tasks.id)
        XCTAssertNil(QuickAddParser.suggestedArea(for: parse("call mom tomorrow")!, areas: areas))
    }

    func testCaptureArea() {
        let bros = QuickAddParser.AreaRef(id: UUID(), name: "Lawn Bros", kind: "custom")
        let gym = QuickAddParser.AreaRef(id: UUID(), name: "Gym", kind: "gym")
        let money = QuickAddParser.AreaRef(id: UUID(), name: "Money", kind: "finance")
        let tasks = QuickAddParser.AreaRef(id: UUID(), name: "To-dos", kind: "tasks")
        let areas = [bros, gym, money, tasks]
        XCTAssertEqual(QuickAddParser.captureArea(for: "Bros: quote the Smith hedge", areas: areas), bros.id)
        XCTAssertEqual(QuickAddParser.captureArea(for: "new gym shoes", areas: areas), gym.id)
        XCTAssertEqual(QuickAddParser.captureArea(for: "bench 185x5", areas: areas), gym.id)
        XCTAssertEqual(QuickAddParser.captureArea(for: "spent 12 on lunch", areas: areas), money.id)
        // No guess for plain text: no fallback to the first area.
        XCTAssertNil(QuickAddParser.captureArea(for: "that idea from the podcast", areas: areas))
        XCTAssertNil(QuickAddParser.captureArea(for: "bench 185x5", areas: [bros, tasks]))
    }
}
