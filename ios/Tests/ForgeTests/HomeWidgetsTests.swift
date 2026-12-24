import XCTest
@testable import Forge

/// Home widgets: layout v2 + migration, per-instance settings, Smart order, empty states, grid packing and
/// Undo of an in-place check-off. Pure logic, no stores or network.
final class HomeWidgetsTests: XCTestCase {
    private let a1 = UUID(), a2 = UUID()
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Chicago")!; return c }

    private func date(_ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 5, day: 12, hour: h, minute: m))!
    }

    // MARK: Migration

    func testV1LayoutMigratesKeepingOrderSizesAndIds() {
        var old = HomeLayout.Saved()
        old.add(.paycheck)
        old.add(.lawnBros)
        old.add(.today)
        old.add(.reminders)
        old.setWide(.today, true)
        old.order.insert("a:" + a1.uuidString.lowercased(), at: 1)

        let v2 = HomeWidgetLayout.decode(old.encoded)
        XCTAssertNotNil(v2)
        guard let v2 else { return }
        XCTAssertEqual(v2.version, 2)
        XCTAssertEqual(v2.order, old.order, "every token, area slots included, keeps its place")
        XCTAssertEqual(v2.widgets.map(\.id), ["paycheck", "lawn_bros", "today", "reminders"])
        XCTAssertEqual(v2.widget("today")?.kind, .nowNext)
        XCTAssertEqual(v2.widget("today")?.size, .wide)
        XCTAssertEqual(v2.widget("lawn_bros")?.size, .small)
        XCTAssertEqual(v2.widget("reminders")?.kind, .tasks)
        XCTAssertEqual(v2.widget("reminders")?.settings.metric, "reminders")
        // Old tokens still point at the migrated instances.
        XCTAssertTrue(v2.widgets.allSatisfy { v2.order.contains($0.token) })
    }

    func testUnreadableLayoutGivesNil() {
        XCTAssertNil(HomeWidgetLayout.decode(""))
        XCTAssertNil(HomeWidgetLayout.decode("garbage"))
    }

    func testMigratedLayoutGetsMissingDefaultsAfterExistingCards() {
        var old = HomeLayout.Saved()
        old.add(.paycheck)
        let migrated = HomeWidgetLayout.decode(old.encoded)!.addingMissingDefaults()
        XCTAssertEqual(migrated.order.first, "w:paycheck", "existing cards don't move")
        XCTAssertEqual(migrated.widgets.filter { $0.kind == .paycheck }.count, 1, "no duplicate of a kind already there")
        let kinds = Set(migrated.widgets.map(\.kind))
        for d in HomeWidgetLayout.defaultLayout().widgets { XCTAssertTrue(kinds.contains(d.kind)) }
    }

    func testUnknownWidgetKindIsSkippedNotTheWholeLayout() {
        let json = """
        {"version":2,"order":["w:x","w:gym"],"widgets":[{"id":"x","kind":"from_the_future","size":"small"},{"id":"gym","kind":"gym","size":"wide"}],"smart_order":true,"updated_at":100}
        """
        let l = HomeWidgetLayout.decode(json)
        XCTAssertEqual(l?.widgets.map(\.id), ["gym"])
        XCTAssertEqual(l?.smartOrder, true)
        XCTAssertEqual(l?.updatedAt, Date(timeIntervalSince1970: 100))
    }

    // MARK: Instances and settings

    func testInstanceSettingsRoundTrip() {
        var l = HomeWidgetLayout()
        var settings = ForgeWidgetSettings()
        settings.metric = "protein"
        settings.actions = [.water]
        settings.accent = DSArea.health.rawValue
        settings.setOption("period", "next")
        let id = l.add(.nutrition, size: .wide, settings: settings)
        var spec = l.widget(id)!
        spec.pinned = true
        l.update(spec)
        l.updatedAt = Date(timeIntervalSince1970: 1_700_000_000)

        let back = HomeWidgetLayout.decode(l.encoded)
        XCTAssertEqual(back, l)
        XCTAssertEqual(back?.widget(id)?.settings.metric(for: .nutrition), "protein")
        XCTAssertEqual(back?.widget(id)?.settings.shownActions(for: .nutrition), [.water])
        XCTAssertEqual(back?.widget(id)?.settings.option("period"), "next")
        XCTAssertEqual(back?.widget(id)?.pinned, true)
    }

    func testSeveralInstancesOfOneKind() {
        var l = HomeWidgetLayout()
        let first = l.add(.nutrition)
        let second = l.add(.nutrition)
        XCTAssertEqual(first, "nutrition")
        XCTAssertNotEqual(first, second)
        let copy = l.duplicate(first)
        XCTAssertNotNil(copy)
        XCTAssertEqual(l.widgets.filter { $0.kind == .nutrition }.count, 3)
        XCTAssertEqual(l.order.firstIndex(of: "w:" + copy!), (l.order.firstIndex(of: "w:" + first) ?? 0) + 1, "a copy goes right after")
        l.remove(first)
        XCTAssertNil(l.widget(first))
        XCTAssertFalse(l.order.contains("w:" + first))
    }

    func testSizeIsLimitedToWhatTheKindSupports() {
        var l = HomeWidgetLayout()
        let id = l.add(.quickAdd, size: .large)
        XCTAssertTrue(ForgeWidgetKind.quickAdd.sizes.contains(l.widget(id)!.size))
        for kind in ForgeWidgetKind.allCases { XCTAssertTrue(kind.sizes.contains(kind.defaultSize), kind.rawValue) }
    }

    func testMetricFallsBackToTheKindsFirstOption() {
        var s = ForgeWidgetSettings()
        s.metric = "nonsense"
        XCTAssertEqual(s.metric(for: .tasks), ForgeWidgetKind.tasks.metricOptions.first?.id)
    }

    func testEntriesMergeAreasAndWidgets() {
        var l = HomeWidgetLayout()
        let gym = l.add(.gym, atTop: false)
        l.order.insert("a:" + a1.uuidString.lowercased(), at: 0)
        let entries = l.entries(areas: [a1, a2])
        XCTAssertEqual(entries.map(\.id), ["a:" + a1.uuidString.lowercased(), "w:" + gym, "a:" + a2.uuidString.lowercased()])
    }

    // MARK: Smart order

    func testSmartOrderMovesPayUpBeforeAShiftAndKeepsPinnedInPlace() {
        let tasks = ForgeWidgetSpec(id: "tasks", kind: .tasks)
        let gym = ForgeWidgetSpec(id: "gym", kind: .gym, pinned: true)
        let pay = ForgeWidgetSpec(id: "paycheck", kind: .paycheck)
        let lawn = ForgeWidgetSpec(id: "lawn_bros", kind: .lawnBros)
        let entries: [HomeEntry] = [.widget(tasks), .widget(gym), .area(a1), .widget(pay), .widget(lawn)]

        var c = SmartOrder.Context()
        c.minutesToShift = 45
        let out = SmartOrder.apply(entries, c)
        XCTAssertEqual(out[1], .widget(gym), "pinned stays at its index")
        XCTAssertEqual(out[0], .widget(pay), "shift soon: pay first")
        XCTAssertEqual(out.count, entries.count)
        XCTAssertEqual(Set(out.map(\.id)), Set(entries.map(\.id)))

        // Free afternoon with leads waiting: Lawn Bros first; ties keep their order.
        var free = SmartOrder.Context()
        free.leadsWaiting = 2
        let out2 = SmartOrder.apply(entries, free)
        XCTAssertEqual(out2[0], .widget(lawn))
        XCTAssertEqual(out2[1], .widget(gym))
        XCTAssertEqual(out2[2], .widget(tasks))
    }

    func testSmartOrderWithNothingGoingOnKeepsOrder() {
        let entries: [HomeEntry] = [.widget(ForgeWidgetSpec(id: "a", kind: .gym)), .area(a1), .widget(ForgeWidgetSpec(id: "b", kind: .habits))]
        XCTAssertEqual(SmartOrder.apply(entries, SmartOrder.Context()), entries)
    }

    // MARK: Empty states

    func testEmptyChoice() {
        XCTAssertEqual(WidgetEmptyChoice.choose(setup: .allowCalendar, hasContent: true, calmLine: "x"), .setup(.allowCalendar))
        XCTAssertEqual(WidgetEmptyChoice.choose(setup: nil, hasContent: true, calmLine: "x"), .content)
        XCTAssertEqual(WidgetEmptyChoice.choose(setup: nil, hasContent: false, calmLine: "Nothing due"), .shrink("Nothing due"))
        // Empty widgets never take a big slot (no giant 0).
        XCTAssertEqual(WidgetEmptyChoice.shrink("x").renderedSize(.large), .small)
        XCTAssertEqual(WidgetEmptyChoice.setup(.connectHevy).renderedSize(.wide), .small)
        XCTAssertEqual(WidgetEmptyChoice.content.renderedSize(.large), .large)
    }

    func testTasksWithNothingDueHaveNoContent() {
        let s = TasksSnapshot.build(items: [], reminders: [], metric: nil, now: date(10), calendar: cal)
        XCTAssertFalse(s.hasContent)
    }

    func testTasksLeaveOutTomorrowsDateOnlyItem() {
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: date(10)))!
        let mk: (String, Date) -> Item = { title, due in
            Item(id: UUID(), areaId: UUID(), parentId: nil, title: title, status: "not_started", progress: 0, priority: 0,
                 dueDate: due, recurrence: nil, tags: [], data: .object([:]), completedAt: nil, createdAt: Date(), updatedAt: Date())
        }
        let s = TasksSnapshot.build(items: [mk("Tomorrow", tomorrow), mk("Today", cal.startOfDay(for: date(10)))], reminders: [],
                                    metric: "items", now: date(10), calendar: cal)
        XCTAssertEqual(s.rows.map(\.title), ["Today"], "a date-only item due tomorrow (its midnight) isn't due today")
        XCTAssertEqual(s.dueToday, 1)
    }

    func testGymUrgencyNamesTheLongestSkippedSplit() {
        var g = GymSnapshot(focus: .push, reason: "Legs skipped 36 days", daysSince: [.push: 7, .pull: 3, .legs: 36], weekDone: [],
                            todayIndex: 0, thisWeek: 1, target: 4, lastTitle: nil, lastDate: nil, trainedToday: false, swapped: false)
        XCTAssertEqual(g.urgency, .attention)
        XCTAssertEqual(g.urgencyText, "Legs: 36 days")
        g.daysSince = [.push: 2, .pull: 3, .legs: nil]
        XCTAssertEqual(g.urgency, .normal)
        XCTAssertNil(g.urgencyText)
    }

    func testRightNowShiftHidesPayWhenMoneyIsLocked() {
        let shift = PayShift(id: "s1", title: "Lifeguard", start: date(11), end: date(14), jobId: "lifeguard", hours: 3, pay: 44.55)
        let open = RightNowPick.pick(events: [], shifts: [shift], overdue: [], gym: nil, isTrainingDay: false, now: date(10), calendar: cal)
        XCTAssertTrue(open.detail?.contains("44.55") == true)
        let locked = RightNowPick.pick(events: [], shifts: [shift], overdue: [], gym: nil, isTrainingDay: false, now: date(10),
                                       calendar: cal, hidePay: true)
        XCTAssertEqual(locked.target, .shift)
        XCTAssertFalse(locked.detail?.contains("44") ?? true)
    }

    func testNowNextLeavesOutWhatTheRightNowCardShows() {
        let e = CalEvent(id: "e1", title: "Learn and Play", start: date(9), end: date(11), isAllDay: false, calendarTitle: "Work")
        let n = CalEvent(id: "e2", title: "Shift", start: date(15), end: date(19), isAllDay: false, calendarTitle: "Work")
        let full = NowNextSnapshot.build(events: [e, n], now: date(10), calendar: cal)
        XCTAssertEqual(full.current?.id, "e1")
        XCTAssertEqual(full.next?.id, "e2")
        XCTAssertEqual(full.freeMinutes, 4 * 60)
        let covered = NowNextSnapshot.build(events: [e, n], now: date(10), calendar: cal, covered: ["event:e1"])
        XCTAssertNil(covered.current)
        XCTAssertEqual(covered.next?.id, "e2")
    }

    func testNowNextGapStartsWhenTheCurrentEventEndsWhenNothingIsNext() {
        let e = CalEvent(id: "e1", title: "Shift", start: date(9), end: date(11), isAllDay: false, calendarTitle: "Work")
        let s = NowNextSnapshot.build(events: [e], now: date(10), calendar: cal)
        XCTAssertNil(s.next)
        XCTAssertEqual(s.freeFrom, date(11), "a task added to the gap lands after the shift, not in the middle of it")
        XCTAssertEqual(NowNextSnapshot.build(events: [], now: date(10), calendar: cal).freeFrom, date(10))
    }

    // MARK: People

    func testPeopleShowsTheNextBirthdayWithinTwoWeeks() {
        let now = Date()
        let day: (Int) -> String = { LifeCoding.dayString(Calendar.current.date(byAdding: .day, value: $0, to: now)!) }
        let mia = UUID(), sam = UUID()
        let birthdays = [Birthday(id: UUID(), name: "Later", next: day(20), turns: nil),
                         Birthday(id: mia, name: "Mia", next: day(2), turns: 30),
                         Birthday(id: sam, name: "Sam", next: day(5), turns: nil)]
        let people = [Person(id: mia, name: "Mia", birthday: nil, lastContacted: nil, notes: nil, giftIdeas: .array([]),
                             contactEveryDays: nil, phone: "2055550103")]
        let s = PeopleSnapshot.build(friends: [], people: people, birthdays: birthdays, now: now, calendar: .current)
        XCTAssertEqual(s.birthday?.name, "Mia")
        XCTAssertEqual(s.birthday?.daysAway, 2)
        XCTAssertEqual(s.birthday?.phone, "2055550103")
        XCTAssertTrue(s.birthdaySoon)
        XCTAssertTrue(s.hasContent, "a birthday alone is worth showing, even with nobody due")
        XCTAssertTrue(s.birthday?.when(now: now, calendar: .current).hasSuffix("turns 30") ?? false)

        let far = PeopleSnapshot.build(friends: [], people: [], birthdays: [birthdays[0]], now: now, calendar: .current)
        XCTAssertNil(far.birthday, "more than two weeks away stays off Home")
        XCTAssertFalse(far.hasContent)
    }

    func testPeopleBirthdayTodayCounts() {
        let now = Date()
        let s = PeopleSnapshot.build(friends: [], people: [], birthdays: [Birthday(id: UUID(), name: "Ana", next: LifeCoding.dayString(now), turns: nil)],
                                     now: now, calendar: .current)
        XCTAssertEqual(s.birthday?.daysAway, 0)
        XCTAssertTrue(s.birthday?.when(now: now, calendar: .current).hasPrefix("Today") ?? false)
    }

    // MARK: Grid

    func testGridPacksSmallsInPairsAndKeepsOrder() {
        let rows = HomeGrid.rows([.small, .small, .wide, .small, .large, .small, .small, .small])
        XCTAssertEqual(rows.map(\.indexes), [[0, 1], [2], [3], [4], [5, 6], [7]])
        XCTAssertEqual(rows.map(\.size), [.small, .wide, .small, .large, .small, .small])
    }

    func testEmptyWideWidgetsPackAsOneSmallCell() {
        // Tasks (wide) with nothing due and Gym (large) needing Hevy shrink to small cells and pair up.
        let drawn: [ForgeWidgetSize] = [
            WidgetEmptyChoice.shrink("Nothing due today").renderedSize(.wide),
            WidgetEmptyChoice.setup(.connectHevy).renderedSize(.large),
            WidgetEmptyChoice.content.renderedSize(.wide),
            WidgetEmptyChoice.content.renderedSize(.small),
        ]
        XCTAssertEqual(drawn, [.small, .small, .wide, .small])
        let rows = HomeGrid.rows(drawn)
        XCTAssertEqual(rows.map(\.indexes), [[0, 1], [2], [3]], "no half-empty full-width row for an empty widget")
    }

    // MARK: Undo

    @MainActor
    func testUndoOfCheckOffRunsTheRestoreAndClears() async {
        let undo = WidgetUndo()
        var restored = false
        var done: Set<String> = ["item:1"]
        undo.show("Checked off") {
            done.remove("item:1")
            restored = true
        }
        XCTAssertEqual(undo.pending?.message, "Checked off")
        await undo.undo()
        XCTAssertTrue(restored)
        XCTAssertTrue(done.isEmpty)
        XCTAssertNil(undo.pending)
    }

    @MainActor
    func testNewerActionReplacesTheOlderUndo() async {
        let undo = WidgetUndo()
        var first = false, second = false
        undo.show("One") { first = true }
        undo.show("Two") { second = true }
        await undo.undo()
        XCTAssertFalse(first)
        XCTAssertTrue(second)
    }

    @MainActor
    func testUndoExpires() async throws {
        let undo = WidgetUndo()
        undo.window = 50_000_000
        undo.show("Done") {}
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(undo.pending)
    }

    // MARK: Layout store

    @MainActor
    func testLayoutStoreUndoAndCloudAdoption() {
        let defaults = UserDefaults(suiteName: "HomeWidgetsTests-\(UUID().uuidString)")!
        let store = HomeLayoutStore(defaults: defaults)
        XCTAssertEqual(store.layout.widgets.map(\.kind), HomeWidgetLayout.defaultLayout().widgets.map(\.kind), "fresh phone: defaults")
        store.edit { $0.remove("gym") }
        XCTAssertNil(store.layout.widget("gym"))
        XCTAssertTrue(store.canUndo)
        store.undo()
        XCTAssertNotNil(store.layout.widget("gym"))
        // Persisted on the phone.
        XCTAssertEqual(HomeWidgetLayout.decode(defaults.string(forKey: HomeLayoutStore.defaultsKey) ?? "")?.widgets, store.layout.widgets)
    }
}
