import XCTest
@testable import Forge

/// Home's customizable cards: what each area card shows, widget cards and their order. Never invented numbers.
final class HomeCardsTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))! }   // a Thursday

    private func area(_ kind: String, name: String = "Area", config: JSONValue = .emptyObject) -> Area {
        Area(id: UUID(), name: name, icon: nil, color: nil, kind: kind, config: config,
             sortOrder: 0, pinned: true, hidden: false, createdAt: now, updatedAt: now)
    }

    private func item(_ a: Area, _ title: String, due: Date? = nil, done: Bool = false, recurrence: String? = nil) -> Item {
        Item(id: UUID(), areaId: a.id, parentId: nil, title: title, status: done ? "done" : "not_started", progress: 0, priority: 0,
             dueDate: due, recurrence: recurrence, tags: [], data: .emptyObject, completedAt: done ? now : nil, createdAt: now, updatedAt: now)
    }

    private func log(_ a: Area, item: Item? = nil, at: Date, data: JSONValue = .emptyObject) -> LogEntry {
        LogEntry(id: UUID(), areaId: a.id, itemId: item?.id, note: nil, data: data, loggedAt: at)
    }

    private func metric(_ a: Area, _ name: String, _ v: Double, at: Date, unit: String? = nil) -> Metric {
        Metric(id: UUID(), areaId: a.id, name: name, value: v, unit: unit, recordedAt: at, data: .emptyObject, source: "app")
    }

    private func days(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: now)! }

    // MARK: Stored choice

    func testChoiceRoundTripsAndKeepsOtherConfig() {
        let config: JSONValue = .object(["locked": .bool(true)])
        let c = HomeCards.Choice(show: .metric, metric: "sleep_hours", size: .wide)
        let stored = HomeCards.config(config, with: c)
        XCTAssertEqual(stored["locked"]?.bool, true)
        XCTAssertEqual(HomeCards.choice(stored), c)
        // No card key, or junk, reads as Automatic / Small.
        XCTAssertEqual(HomeCards.choice(.emptyObject), HomeCards.Choice())
        XCTAssertEqual(HomeCards.choice(.object(["card": .object(["show": .string("nope"), "size": .int(3)])])), HomeCards.Choice())
        // A metric name is only kept with the metric choice.
        XCTAssertNil(HomeCards.choice(HomeCards.config(config, with: .init(show: .open, metric: "x"))).metric)
    }

    // MARK: Automatic

    func testAutoHabitsShowsDoneTodayAndStreak() {
        let a = area("habits", name: "meep")
        let read = item(a, "Read", recurrence: "FREQ=DAILY")
        let run = item(a, "Run", recurrence: "FREQ=DAILY")
        let d = Summaries.AreaData(area: a, items: [read, run], logs: [log(a, item: read, at: now)])
        var card = HomeCards.content(d, choice: .init(), now: now, calendar: cal)
        XCTAssertEqual(card.hero.value, "1/2")
        XCTAssertEqual(card.hero.secondary, "1 left today")
        XCTAssertEqual(card.spark.count, 14)
        XCTAssertEqual(card.spark.last, 1)
        let streak = HabitStreak(itemId: read.id, title: "Read", current: 6, longest: 9, doneToday: true, last7: 6, areaId: a.id, unit: nil)
        card = HomeCards.content(d, choice: .init(), streaks: [streak], now: now, calendar: cal)
        XCTAssertEqual(card.hero.secondary, "1 left today · 6-day streak")
    }

    func testAutoHabitsWithoutRecurringItemsFallsBackToOpenItems() {
        let a = area("habits")
        let d = Summaries.AreaData(area: a, items: [item(a, "Floss")])
        XCTAssertEqual(HomeCards.content(d, choice: .init(), now: now, calendar: cal).hero.value, "1")
    }

    func testAutoDevShowsOpenAndNextDueTitle() {
        let a = area("dev", name: "a")
        let d = Summaries.AreaData(area: a, items: [item(a, "Ship build", due: days(1)), item(a, "Fix login"), item(a, "Old", done: true)])
        let hero = HomeCards.content(d, choice: .init(), now: now, calendar: cal).hero
        XCTAssertEqual(hero.value, "2")
        XCTAssertEqual(hero.secondary, "Next: Ship build, tomorrow")
        // Everything done: a real zero with a calm line, never folded away as empty.
        let done = Summaries.AreaData(area: a, items: [item(a, "Old", done: true)])
        let h2 = HomeCards.content(done, choice: .init(), now: now, calendar: cal).hero
        XCTAssertEqual(h2.value, "0")
        XCTAssertEqual(h2.secondary, "All clear")
        XCTAssertFalse(h2.isEmpty)
    }

    func testAutoCustomPrefersLatestMetricThenLogs() {
        let a = area("custom")
        let withMetric = Summaries.AreaData(area: a, items: [item(a, "Task")],
                                            metrics: [metric(a, "sleep_hours", 7, at: days(-1), unit: "h"), metric(a, "sleep_hours", 7.5, at: now, unit: "h")])
        let card = HomeCards.content(withMetric, choice: .init(), now: now, calendar: cal)
        XCTAssertEqual(card.hero.value, "7.5h")
        XCTAssertEqual(card.spark, [7, 7.5])
        let withLogs = Summaries.AreaData(area: a, logs: [log(a, at: days(-1)), log(a, at: days(-10))])
        let h = HomeCards.content(withLogs, choice: .init(), now: now, calendar: cal).hero
        XCTAssertEqual(h.value, "1")
        XCTAssertEqual(h.label, "logs this week")
        XCTAssertEqual(h.secondary, "Last log yesterday")
    }

    func testAutoWithNothingStaysEmptySoHomeFoldsIt() {
        let a = area("custom")
        XCTAssertTrue(HomeCards.content(.init(area: a), choice: .init(), now: now, calendar: cal).hero.isEmpty)
    }

    func testAutoKeepsFixedHeroesForGymAndNutrition() {
        let gym = area("gym", config: .object(["weekly_target": .int(4)]))
        let g = HomeCards.content(.init(area: gym, workoutsThisWeek: 2, weeklyTarget: 4), choice: .init(), now: now, calendar: cal).hero
        XCTAssertEqual(g, Summaries.hero(.init(area: gym, workoutsThisWeek: 2, weeklyTarget: 4), now: now, calendar: cal))
    }

    // MARK: Explicit choices

    func testExplicitChoicesWithNoDataNeverInventNumbers() {
        let a = area("custom")
        let empty = Summaries.AreaData(area: a)
        for show in HomeCards.Show.allCases where show != .auto {
            let hero = HomeCards.content(empty, choice: .init(show: show), now: now, calendar: cal).hero
            XCTAssertTrue(["–", "0"].contains(hero.value), "\(show): \(hero.value)")
            XCTAssertFalse(hero.isEmpty, "\(show) is chosen, so it shows rather than folding")
        }
        XCTAssertEqual(HomeCards.content(empty, choice: .init(show: .metric, metric: "weight"), now: now, calendar: cal).hero.secondary, "No entries yet")
        XCTAssertEqual(HomeCards.content(empty, choice: .init(show: .nextDue), now: now, calendar: cal).hero.secondary, "Nothing scheduled")
    }

    func testOverdueAndNextDue() {
        let a = area("tasks")
        let late = item(a, "Taxes", due: days(-2))
        let d = Summaries.AreaData(area: a, items: [late, item(a, "Later", due: days(3))])
        let o = HomeCards.content(d, choice: .init(show: .overdue), now: now, calendar: cal).hero
        XCTAssertEqual(o.value, "1")
        XCTAssertEqual(o.secondary, "Taxes")
        XCTAssertEqual(o.status, .overdue)
        let n = HomeCards.content(d, choice: .init(show: .nextDue), now: now, calendar: cal).hero
        XCTAssertEqual(n.value, "Overdue")
        XCTAssertEqual(n.secondary, "Taxes")
        let soon = Summaries.AreaData(area: a, items: [item(a, "Call", due: now.addingTimeInterval(3600))])
        XCTAssertEqual(HomeCards.content(soon, choice: .init(show: .nextDue), now: now, calendar: cal).hero.value, "Today")
    }

    func testChosenMetricAndRevenue() {
        let a = area("custom")
        let d = Summaries.AreaData(area: a, items: [], metrics: [metric(a, "weight", 180, at: days(-2), unit: "lb"), metric(a, "steps", 9000, at: now)])
        let w = HomeCards.content(d, choice: .init(show: .metric, metric: "weight"), now: now, calendar: cal).hero
        XCTAssertEqual(w.value, "180lb")
        XCTAssertEqual(HomeCards.metricNames(d.metrics), ["steps", "weight"])
        var job = item(a, "Mow", done: true)
        job.data = .object(["price": .int(40)])
        let r = HomeCards.content(.init(area: a, items: [job]), choice: .init(show: .revenue), now: now, calendar: cal).hero
        XCTAssertEqual(r.value, "40")
    }

    // MARK: Widget cards

    func testLawnBrosWidget() {
        XCTAssertEqual(HomeWidget.lawnBros.card(.init()).hero.secondary, "Sign in")
        var i = HomeWidget.Inputs()
        i.lawnBrosSignedIn = true
        i.lawnBrosJobsToday = 3
        i.lawnBrosLeads = 1
        let h = HomeWidget.lawnBros.card(i).hero
        XCTAssertEqual(h.value, "3")
        XCTAssertEqual(h.label, "jobs today")
        XCTAssertEqual(h.secondary, "1 lead waiting")
    }

    func testWidgetsEmptyStatesAreCalm() {
        let i = HomeWidget.Inputs(now: now)
        XCTAssertEqual(HomeWidget.money.card(i).hero.value, "–")
        XCTAssertEqual(HomeWidget.people.card(i).hero.value, "–")
        XCTAssertEqual(HomeWidget.habits.card(i).hero.secondary, "No habits yet")
        XCTAssertEqual(HomeWidget.inbox.card(i).hero.secondary, "Inbox clear")
        XCTAssertEqual(HomeWidget.reminders.card(i).hero.secondary, "Nothing due")
        XCTAssertEqual(HomeWidget.focus.card(i).hero.value, "0m")
        XCTAssertNil(HomeWidget.today.card(i, calendar: cal).hero.secondary, "no calendar data: no event line")
    }

    func testTodayAndRemindersWidgets() {
        var i = HomeWidget.Inputs(now: now)
        i.today = Summaries.Today(dueToday: 2, overdue: 0, remindersDue: 3, remindersOverdue: 1, habitsLeft: 0)
        i.events = [CalEvent(id: "e", title: "Dentist", start: now.addingTimeInterval(4 * 3600), end: now.addingTimeInterval(5 * 3600),
                             isAllDay: false, calendarTitle: "Home", colorHex: nil)]
        let t = HomeWidget.today.card(i, calendar: cal).hero
        XCTAssertEqual(t.value, "4")   // 2 to-dos + 2 reminders still ahead
        XCTAssertEqual(t.secondary, "Dentist at 4 PM")
        let r = HomeWidget.reminders.card(i).hero
        XCTAssertEqual(r.value, "1")
        XCTAssertEqual(r.status, .overdue)
        XCTAssertEqual(r.secondary, "2 more today")
    }

    func testFocusMinutesCountsOnlyTodaysEndedFocusLogs() {
        let a = area("custom")
        let logs = [log(a, at: now, data: .object(["focus": .bool(true), "minutes": .int(25)])),
                    log(a, at: now, data: .object(["focus": .string("true"), "minutes": .int(50)])),
                    log(a, at: days(-1), data: .object(["focus": .bool(true), "minutes": .int(30)])),
                    log(a, at: now, data: .object(["minutes": .int(99)]))]
        XCTAssertEqual(HomeWidget.focusMinutes(logs, now: now, calendar: cal), 75)
        XCTAssertEqual(HomeCards.minutes(75), "1h 15m")
        XCTAssertEqual(HomeCards.minutes(120), "2h")
    }

    // MARK: Order and grid

    func testMergeKeepsWidgetSlotsAndAreaOrder() {
        let a1 = UUID(), a2 = UUID(), a3 = UUID()
        let order = ["w:lawn_bros", "a:x", "w:inbox", "a:y"]
        let merged = HomeLayout.merge(order: order, areas: [a1, a2, a3], widgets: [.inbox, .lawnBros, .money])
        XCTAssertEqual(merged, [.widget(.lawnBros), .area(a1), .widget(.inbox), .area(a2), .area(a3), .widget(.money)])
        // A removed widget's slot is skipped.
        XCTAssertEqual(HomeLayout.merge(order: order, areas: [a1], widgets: []), [.area(a1)])
    }

    func testSavedAddRemoveAndRoundTrip() {
        var s = HomeLayout.Saved()
        s.add(.lawnBros)
        s.add(.lawnBros)
        s.add(.today)
        s.setWide(.today, true)
        XCTAssertEqual(s.widgets, [.lawnBros, .today])
        XCTAssertEqual(s.order.first, "w:today")
        XCTAssertEqual(HomeLayout.Saved.decode(s.encoded), s)
        s.remove(.today)
        XCTAssertEqual(s.wide, [])
        XCTAssertEqual(s.order, ["w:lawn_bros"])
        XCTAssertEqual(HomeLayout.Saved.decode("garbage"), HomeLayout.Saved())
    }

    func testRowsPairSmallCardsAndGiveWideCardsARow() {
        XCTAssertEqual(HomeLayout.rows(wide: [false, false, true, false]), [[0, 1], [2], [3]])
        XCTAssertEqual(HomeLayout.rows(wide: [false, true, false, false, false]), [[0], [1], [2, 3], [4]])
        XCTAssertEqual(HomeLayout.rows(wide: []), [])
    }

    func testPaycheckCardNeverInventsPay() {
        XCTAssertEqual(HomeWidget.paycheck.card(.init()).hero.value, "–")
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31))!
        var i = HomeWidget.Inputs()
        i.paycheck = PaycheckEstimate(period: PaycheckLogic.nextPaidPeriod(now: day), payday: day, shifts: [], gross: 100.875, hours: 7.5, hoursByJob: [:], takeHome: nil)
        let h = HomeWidget.paycheck.card(i).hero
        XCTAssertEqual(h.value, PaycheckLogic.money(100.875))
        XCTAssertEqual(h.secondary, "No shifts found yet")
    }
}
