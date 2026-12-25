import XCTest
@testable import Forge

/// Home's top 3 actions across areas, and the "Tomorrow:" line.
final class TopActionsTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    /// Fri Dec 25 2026 at `h`:`m`; `day` shifts the date.
    private func date(_ h: Int, _ m: Int = 0, day: Int = 25) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }

    private func event(_ id: String, _ title: String, _ start: Date, _ end: Date) -> CalEvent {
        CalEvent(id: id, title: title, start: start, end: end, isAllDay: false, calendarTitle: "Home", colorHex: nil)
    }

    private func shift(_ id: String, _ start: Date, _ end: Date) -> PayShift {
        PayShift(id: id, title: "YMCA", start: start, end: end, jobId: "lifeguard", hours: 3, pay: 44.55)
    }

    private func task(_ title: String, overdue: Bool, due: Date? = nil) -> WidgetTask {
        WidgetTask(source: .reminder(UUID()), title: title, due: due, isOverdue: overdue, area: nil)
    }

    private func lead(_ name: String, hours: Double?, phone: String = "") -> LawnBrosSnapshot.Lead {
        LawnBrosSnapshot.Lead(id: name, name: name, service: "Mowing", area: "Hoover", phone: phone, hoursWaiting: hours, isQuote: false, draft: "")
    }

    private func rank(events: [CalEvent]? = [], shifts: [PayShift] = [], tasks: [WidgetTask] = [], leads: [LawnBrosSnapshot.Lead] = [],
                      workout: TopActions.Workout? = nil, trained: Bool = false, trainingDay: Bool = false, now: Date, hidePay: Bool = false) -> [TopAction] {
        TopActions.rank(events: events, shifts: shifts, tasks: tasks, leads: leads, workout: workout, trainedToday: trained,
                        isTrainingDay: trainingDay, now: now, calendar: cal, hidePay: hidePay)
    }

    func testAtMostThreeAcrossAreasInPriorityOrder() {
        let actions = rank(shifts: [shift("s", date(11), date(14))], tasks: [task("Pay phone", overdue: true), task("Call mom", overdue: false, due: date(17))],
                           leads: [lead("Dana", hours: 30)], workout: .init(title: "Push day", reason: "3 days since"), trainingDay: true, now: date(10))
        XCTAssertEqual(actions.count, 3)
        XCTAssertEqual(actions.map(\.id), ["shift:s", "leads", "overdue"])   // shift in 1h, a lead waiting over a day, then overdue
    }

    func testLeadsShowWithOneButton() {
        let one = rank(leads: [lead("Dana", hours: 3, phone: "(205) 555-0100")], now: date(10))
        XCTAssertEqual(one.first?.title, "Dana")
        XCTAssertEqual(one.first?.button, "Call")
        XCTAssertEqual(one.first?.target, TopAction.Target.call("(205) 555-0100"))
        let many = rank(leads: [lead("Dana", hours: 3), lead("Sam", hours: 1)], now: date(10))
        XCTAssertEqual(many.first?.title, "2 leads waiting")
        XCTAssertEqual(many.first?.button, "Open")
        XCTAssertEqual(many.first?.target, TopAction.Target.lawnBros)
        XCTAssertEqual(rank(leads: [lead("Dana", hours: 30)], now: date(10)).first?.urgency, DSUrgency.urgent)
    }

    func testShiftTomorrowMorningIsListedWithin24Hours() {
        let s = shift("s", date(8, day: 26), date(11, day: 26))
        let actions = rank(shifts: [s], now: date(20))
        XCTAssertEqual(actions.first?.id, "shift:s")
        XCTAssertEqual(actions.first?.score, TopActions.Score.next24h)
        XCTAssertTrue(actions.first?.detail?.hasPrefix("Tomorrow 8 AM") == true)
        XCTAssertTrue(rank(shifts: [shift("s", date(8, day: 27), date(11, day: 27))], now: date(20)).isEmpty, "more than 24h away")
    }

    func testShiftThatIsAlsoAnEventShowsOnce() {
        let s = shift("same", date(11), date(14))
        let actions = rank(events: [event("same", "YMCA", date(11), date(14))], shifts: [s], now: date(10))
        XCTAssertEqual(actions.map(\.id), ["shift:same"])
    }

    func testHappeningNowComesFirstWithProgress() {
        let actions = rank(events: [event("e", "Learn and Play", date(9), date(11))], tasks: [task("Pay phone", overdue: true)], now: date(10))
        XCTAssertEqual(actions.first?.id, "event:e")
        XCTAssertEqual(actions.first?.progress ?? 0, 0.5, accuracy: 0.01)
    }

    func testPayHiddenWhenMoneyLocked() {
        let s = shift("s", date(11), date(14))
        XCTAssertTrue(rank(shifts: [s], now: date(10)).first?.detail?.contains("44.55") == true)
        XCTAssertFalse(rank(shifts: [s], now: date(10), hidePay: true).first?.detail?.contains("44") ?? true)
    }

    func testWorkoutOnlyOnTrainingDayNotTrainedAndNotLateNight() {
        let w = TopActions.Workout(title: "Push day", reason: "")
        XCTAssertEqual(rank(workout: w, trainingDay: true, now: date(10)).first?.button, "Start")
        XCTAssertTrue(rank(workout: w, trainingDay: false, now: date(10)).isEmpty)
        XCTAssertTrue(rank(workout: w, trained: true, trainingDay: true, now: date(10)).isEmpty)
        XCTAssertTrue(rank(workout: w, trainingDay: true, now: date(2)).isEmpty)
    }

    func testOverdueCountsTheRest() {
        let actions = rank(tasks: [task("A", overdue: true), task("B", overdue: true), task("C", overdue: true)], now: date(10))
        XCTAssertEqual(actions.first?.detail, "Overdue · 2 more")
        XCTAssertEqual(actions.first?.urgency, DSUrgency.urgent)
    }

    func testTomorrowLinePicksFirstCommitment() {
        let s = shift("s", date(8, day: 26), date(11, day: 26))
        let e = event("e", "Dentist", date(7, 30, day: 26), date(8, day: 26))
        XCTAssertEqual(TopActions.tomorrowLine(tomorrowEvents: [], shifts: [s], now: date(20), calendar: cal), "Tomorrow: 8:00 AM YMCA shift")
        XCTAssertEqual(TopActions.tomorrowLine(tomorrowEvents: [e], shifts: [s], now: date(20), calendar: cal), "Tomorrow: 7:30 AM Dentist")
        XCTAssertEqual(TopActions.tomorrowLine(tomorrowEvents: [], shifts: [], now: date(20), calendar: cal), "Tomorrow: nothing scheduled")
        XCTAssertNil(TopActions.tomorrowLine(tomorrowEvents: nil, shifts: [], now: date(20), calendar: cal), "no calendar: say nothing")
        // Just before midnight, tomorrow is the next calendar day.
        XCTAssertEqual(TopActions.tomorrowLine(tomorrowEvents: nil, shifts: [s], now: date(23, 59), calendar: cal), "Tomorrow: 8:00 AM YMCA shift")
    }

    func testFactsAreLiveNumbers() {
        XCTAssertEqual(TopActions.facts(workoutsThisWeek: 2, gymTarget: 4, overdue: 1, dueToday: 3), ["Gym 2/4 this week", "1 overdue", "3 due today"])
        XCTAssertEqual(TopActions.facts(workoutsThisWeek: 2, gymTarget: nil, overdue: 0, dueToday: 0), [])
    }
}
