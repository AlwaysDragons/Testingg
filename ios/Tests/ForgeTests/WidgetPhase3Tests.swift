import XCTest
@testable import Forge

/// Phase 3 widgets: the shared pending-action queue (dedupe, drain order, optimistic snapshot updates),
/// decoding snapshots written by older builds, shift pay so far, and forge:// routes.
final class PendingActionQueueTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func action(_ id: String, _ kind: WidgetAction.Kind, target: String? = nil, at offset: TimeInterval = 0,
                        amount: Double? = nil, until: Date? = nil) -> WidgetAction {
        WidgetAction(id: id, kind: kind, target: target, amount: amount, until: until, createdAt: t0.addingTimeInterval(offset))
    }

    func testSameIdIsQueuedOnce() {
        var q = PendingActionList()
        XCTAssertTrue(q.enqueue(action("a", .addWater, amount: 250)))
        XCTAssertFalse(q.enqueue(action("a", .addWater, amount: 250)))
        XCTAssertEqual(q.pending.count, 1)
    }

    func testAppliedIdIsNeverQueuedAgain() {
        var q = PendingActionList()
        q.enqueue(action("a", .completeTask, target: "t1"))
        q.markApplied("a", at: t0)
        XCTAssertTrue(q.pending.isEmpty)
        XCTAssertFalse(q.enqueue(action("a", .completeTask, target: "t1")))
    }

    func testSecondCompletionOfSameTargetIsIgnored() {
        var q = PendingActionList()
        XCTAssertTrue(q.enqueue(action("a", .completeTask, target: "t1")))
        XCTAssertFalse(q.enqueue(action("b", .completeTask, target: "t1", at: 5)))
        XCTAssertTrue(q.enqueue(action("c", .completeTask, target: "t2", at: 6)))
        XCTAssertEqual(q.pending.map(\.id), ["a", "c"])
    }

    func testWaterTapsWithDifferentIdsAllCount() {
        var q = PendingActionList()
        q.enqueue(action("w1", .addWater, amount: 250))
        q.enqueue(action("w2", .addWater, at: 1, amount: 250))
        XCTAssertEqual(q.pending.count, 2)
    }

    func testNewerSnoozeReplacesOlder() {
        var q = PendingActionList()
        q.enqueue(action("s1", .snoozeReminder, target: "r", until: t0.addingTimeInterval(3600)))
        q.enqueue(action("w", .addWater, at: 1, amount: 250))
        q.enqueue(action("s2", .snoozeReminder, target: "r", at: 2, until: t0.addingTimeInterval(7200)))
        XCTAssertEqual(q.pending.map(\.id), ["w", "s2"])
    }

    func testCompletingDropsQueuedSnooze() {
        var q = PendingActionList()
        q.enqueue(action("s1", .snoozeReminder, target: "r", until: t0.addingTimeInterval(3600)))
        q.enqueue(action("c1", .completeReminder, target: "r", at: 1))
        XCTAssertEqual(q.pending.map(\.id), ["c1"])
    }

    func testDrainOrderIsOldestFirstStable() {
        var q = PendingActionList()
        q.enqueue(action("late", .addWater, at: 10, amount: 1))
        q.enqueue(action("early", .addWater, at: 0, amount: 1))
        q.enqueue(action("tieA", .addWater, at: 5, amount: 1))
        q.enqueue(action("tieB", .addWater, at: 5, amount: 1))
        XCTAssertEqual(q.drainOrder(now: t0.addingTimeInterval(20)).map(\.id), ["early", "tieA", "tieB", "late"])
    }

    func testExpiredActionsAreNotDrained() {
        var q = PendingActionList()
        q.enqueue(action("old", .addWater, amount: 1))
        q.enqueue(action("new", .addWater, at: PendingActionList.maxAge, amount: 1))
        let now = t0.addingTimeInterval(PendingActionList.maxAge + 60)
        XCTAssertEqual(q.drainOrder(now: now).map(\.id), ["new"])
        q.prune(now: now)
        XCTAssertEqual(q.pending.map(\.id), ["new"])
    }

    func testFailuresRetryThenGiveUp() {
        var q = PendingActionList()
        q.enqueue(action("a", .addWater, amount: 1))
        for _ in 0..<(PendingActionList.maxAttempts - 1) { q.markFailed("a", at: t0) }
        XCTAssertEqual(q.pending.first?.attempts, PendingActionList.maxAttempts - 1)
        q.markFailed("a", at: t0)
        XCTAssertTrue(q.pending.isEmpty)
        XCTAssertNotNil(q.applied["a"])
    }

    func testLedgerIsPruned() {
        var q = PendingActionList()
        q.markApplied("old", at: t0)
        q.markApplied("new", at: t0.addingTimeInterval(PendingActionList.ledgerAge + 10))
        XCTAssertNil(q.applied["old"])
        XCTAssertNotNil(q.applied["new"])
    }

    func testQueueRoundTripsThroughJSON() throws {
        var q = PendingActionList()
        q.enqueue(action("a", .snoozeReminder, target: "r", until: t0))
        q.markApplied("x", at: t0)
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        XCTAssertEqual(try d.decode(PendingActionList.self, from: e.encode(q)), q)
    }

    // MARK: Optimistic snapshot updates

    private func snapshot() -> WidgetSnapshot {
        var s = WidgetSnapshot(updated: t0, line: "x", dueToday: 1, overdue: 1, remindersDue: 1, habitsLeft: 1, areas: [],
                               habits: [.init(id: "H1", title: "Read", doneToday: false)], readiness: nil)
        s.tasks = [.init(id: "t1", kind: .item, title: "Late", due: t0.addingTimeInterval(-86_400), isOverdue: true),
                   .init(id: "t2", kind: .item, title: "Today", due: t0, isOverdue: false),
                   .init(id: "r1", kind: .reminder, title: "Call", due: t0, isOverdue: false)]
        s.nutrition = .init(day: Calendar.current.startOfDay(for: t0), waterMl: 500, waterGoalMl: 2000)
        return s
    }

    func testCompletingUpdatesCountsAndList() {
        var q = PendingActionList()
        q.enqueue(action("a", .completeTask, target: "T1"))   // ids compare case-insensitively
        q.enqueue(action("b", .completeTask, target: "t2", at: 1))
        q.enqueue(action("c", .completeReminder, target: "r1", at: 2))
        let s = q.overlay(snapshot(), now: t0)
        XCTAssertEqual(s.openTasks.count, 0)
        XCTAssertEqual(s.overdue, 0)
        XCTAssertEqual(s.dueToday, 0)
        XCTAssertEqual(s.remindersDue, 0)
    }

    func testOverlayIsIdempotentForCompletions() {
        var q = PendingActionList()
        q.enqueue(action("a", .completeTask, target: "t1"))
        let once = q.overlay(snapshot(), now: t0)
        XCTAssertEqual(q.overlay(once, now: t0), once)
    }

    func testWaterAndHabit() {
        var q = PendingActionList()
        q.enqueue(action("w", .addWater, amount: 250))
        q.enqueue(action("h", .logHabit, target: "h1", at: 1))
        let s = q.overlay(snapshot(), now: t0)
        XCTAssertEqual(s.nutrition?.waterMl, 750)
        XCTAssertEqual(s.habits.first?.doneToday, true)
        XCTAssertEqual(s.habitsLeft, 0)
    }

    func testWaterOnANewDayStartsFromZero() {
        let next = t0.addingTimeInterval(86_400)
        let s = action("w", .addWater, at: 86_400, amount: 300).applied(to: snapshot(), now: next)
        XCTAssertEqual(s.nutrition?.waterMl, 300)
        XCTAssertEqual(s.nutrition?.waterGoalMl, 2000)
    }

    func testSnoozeToTomorrowLeavesTodayList() {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: t0)!
        let s = action("s", .snoozeReminder, target: "r1", until: tomorrow).applied(to: snapshot(), now: t0)
        XCTAssertFalse(s.openTasks.contains { $0.id == "r1" })
        XCTAssertEqual(s.remindersDue, 0)
    }

    func testCompletingAnOverdueReminderLowersOverdueNotDue() {
        var base = snapshot()
        base.overdue = 2            // one overdue to-do + one overdue reminder
        base.remindersOverdue = 1
        base.tasks?.append(.init(id: "r2", kind: .reminder, title: "Late call", due: t0.addingTimeInterval(-3600), isOverdue: true))
        XCTAssertEqual(base.todosLeft, 2)       // 1 due today + 1 overdue to-do
        XCTAssertEqual(base.remindersLeft, 2)   // 1 ahead + 1 overdue
        let s = action("c", .completeReminder, target: "r2").applied(to: base, now: t0)
        XCTAssertEqual(s.overdue, 1)
        XCTAssertEqual(s.remindersOverdue, 0)
        XCTAssertEqual(s.remindersDue, 1)
        XCTAssertEqual(s.todosLeft, 2)
        XCTAssertEqual(s.remindersLeft, 1)
    }

    func testWorkoutsThisWeekFollowsTheCalendarsWeekStart() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Chicago")!
        cal.firstWeekday = 1   // Sunday, like a US phone (and the Hevy analysis that counts the week)
        let saturday = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 18))!
        var s = WidgetSnapshot(updated: saturday, line: "x", dueToday: 0, overdue: 0, remindersDue: 0, habitsLeft: 0, areas: [], habits: [], readiness: nil)
        s.gym = .init(focus: nil, isTrainingDay: false, trainedToday: false, thisWeek: 4, target: 4)
        XCTAssertEqual(s.workoutsThisWeek(at: saturday.addingTimeInterval(3600), calendar: cal)?.done, 4)
        XCTAssertNil(s.workoutsThisWeek(at: saturday.addingTimeInterval(20 * 3600), calendar: cal),
                     "Sunday starts a new week: Saturday's count isn't this week's")
    }

    func testSnapshotFromYesterdayIsDayStaleAfterMidnight() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Chicago")!
        let late = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 23, minute: 50))!
        let s = WidgetSnapshot(updated: late, line: "x", dueToday: 3, overdue: 0, remindersDue: 0, habitsLeft: 0, areas: [], habits: [], readiness: nil)
        XCTAssertFalse(s.isDayStale(at: late.addingTimeInterval(5 * 60), calendar: cal))
        XCTAssertTrue(s.isDayStale(at: late.addingTimeInterval(20 * 60), calendar: cal), "after midnight yesterday's due-today counts aren't today's")
        XCTAssertFalse(s.isStale(at: late.addingTimeInterval(20 * 60)), "still under a day old")
    }
}

final class WidgetSnapshotCompatTests: XCTestCase {
    /// JSON as written by builds before Phase 3 (and before events/gym/paycheck): must still decode.
    func testOldSnapshotDecodes() throws {
        let json = """
        {"updated":1800000000,"line":"2 due today.","dueToday":2,"overdue":0,"remindersDue":1,"habitsLeft":1,
         "areas":[{"id":"gym","name":"Gym","symbol":"dumbbell","accentHex":"#E86A5C","value":"3/4","label":"workouts","progress":0.75}],
         "habits":[{"id":"h1","title":"Stretch","doneToday":true}],"readiness":78}
        """
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        let s = try d.decode(WidgetSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(s.dueToday, 2)
        XCTAssertNil(s.tasks)
        XCTAssertNil(s.nutrition)
        XCTAssertNil(s.lawnBros)
        XCTAssertNil(s.shifts)
        XCTAssertNil(s.paycheck)
        XCTAssertTrue(s.openTasks.isEmpty)
    }

    func testNewSnapshotRoundTrips() throws {
        var s = WidgetSnapshot.placeholder
        s.tasks = [.init(id: "t", kind: .reminder, title: "Call", due: Date(timeIntervalSince1970: 1_800_000_000), isOverdue: false, repeats: true)]
        s.nutrition = .init(day: Date(timeIntervalSince1970: 1_800_000_000), waterMl: 250, waterGoalMl: nil, imperial: true)
        s.lawnBros = .init(openLeads: 1, newQuotes: 0, leads: [.init(id: "k", isQuote: false, name: "Sam", detail: "Mowing")], jobsToday: [])
        s.shifts = [.init(id: "x", jobName: "Lifeguard", start: Date(timeIntervalSince1970: 1_800_000_000),
                          end: Date(timeIntervalSince1970: 1_800_014_400), pay: 60, paidHours: 4)]
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        let back = try d.decode(WidgetSnapshot.self, from: e.encode(s))
        XCTAssertEqual(back.tasks, s.tasks)
        XCTAssertEqual(back.nutrition, s.nutrition)
        XCTAssertEqual(back.lawnBros, s.lawnBros)
        XCTAssertEqual(back.shifts, s.shifts)
    }

    /// A task snapshot written without the defaulted fields (areaName, accentHex, repeats) still decodes.
    func testTodoItemWithoutOptionalKeysDecodes() throws {
        let json = #"{"id":"t","kind":"item","title":"A","isOverdue":false}"#
        let item = try JSONDecoder().decode(WidgetSnapshot.TodoItem.self, from: Data(json.utf8))
        XCTAssertNil(item.areaName)
        XCTAssertFalse(item.repeats)
    }
}

final class ShiftPayAndRouteTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testEarnedSoFar() {
        let end = start.addingTimeInterval(4 * 3600)
        XCTAssertEqual(ShiftEarnings.earned(pay: 60, start: start, end: end, at: start.addingTimeInterval(-60)), 0)
        XCTAssertEqual(ShiftEarnings.earned(pay: 60, start: start, end: end, at: start.addingTimeInterval(3600)), 15)
        XCTAssertEqual(ShiftEarnings.earned(pay: 60, start: start, end: end, at: end.addingTimeInterval(600)), 60)
        XCTAssertEqual(ShiftEarnings.earned(pay: 60, start: end, end: start, at: start), 0)   // bad window: nothing
    }

    func testCheckpointsCoverTheShift() {
        let end = start.addingTimeInterval(3600)
        let points = ShiftEarnings.checkpoints(start: start, end: end, from: start.addingTimeInterval(-60))
        XCTAssertEqual(points.first, start)
        XCTAssertEqual(points.last, end)
        XCTAssertEqual(points.count, 5)   // start, +15, +30, +45, end
    }

    func testCurrentShift() {
        var s = WidgetSnapshot.empty
        s.shifts = [.init(id: "b", jobName: "B", start: start.addingTimeInterval(7200), end: start.addingTimeInterval(9000), pay: 1, paidHours: 1),
                    .init(id: "a", jobName: "A", start: start, end: start.addingTimeInterval(3600), pay: 1, paidHours: 1)]
        XCTAssertEqual(s.currentShift(at: start.addingTimeInterval(60))?.shift.id, "a")
        XCTAssertEqual(s.currentShift(at: start.addingTimeInterval(60))?.inProgress, true)
        XCTAssertEqual(s.currentShift(at: start.addingTimeInterval(4000))?.shift.id, "b")
        XCTAssertEqual(s.currentShift(at: start.addingTimeInterval(4000))?.inProgress, false)
        XCTAssertNil(s.currentShift(at: start.addingTimeInterval(10_000)))
    }

    func testRoutes() {
        let id = UUID()
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://task/\(id.uuidString)")!), .task(id))
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://nutrition")!), .nutrition)
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://lawnbros/leads")!), .lawnBrosLeads)
        XCTAssertEqual(DeepLinkRoute(WidgetDeepLinks.url("lawnbros", "lead", "Sam K|2026-05-01")!), .lawnBrosLead("Sam K|2026-05-01"))
        XCTAssertNil(DeepLinkRoute(URL(string: "forge://capture")!))   // handled by the existing capture link
        XCTAssertNil(DeepLinkRoute(URL(string: "https://example.com")!))
    }
}

/// Review pass: the action queue and snapshot pieces decode across builds, and per-day button ids.
final class WidgetCompatPassTests: XCTestCase {
    private func decoder() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }

    func testQueueWrittenWithoutAttemptsDecodes() throws {
        let json = #"{"pending":[{"id":"a","kind":"addWater","amount":250,"createdAt":1800000000}],"applied":{"z":1800000000}}"#
        let q = try decoder().decode(PendingActionList.self, from: Data(json.utf8))
        XCTAssertEqual(q.pending.map(\.id), ["a"])
        XCTAssertEqual(q.pending.first?.attempts, 0)
        XCTAssertNotNil(q.applied["z"])
    }

    /// One entry this build can't read (a kind from a newer build) drops alone; the rest and the ledger stay.
    func testQueueKeepsReadableEntries() throws {
        let json = #"{"pending":[{"id":"x","kind":"teleport","createdAt":1800000000},{"id":"b","kind":"completeTask","target":"t","createdAt":1800000001,"attempts":3}],"applied":{"z":1800000000}}"#
        let q = try decoder().decode(PendingActionList.self, from: Data(json.utf8))
        XCTAssertEqual(q.pending.map(\.id), ["b"])
        XCTAssertEqual(q.pending.first?.attempts, 3)
        XCTAssertNotNil(q.applied["z"])
    }

    func testEmptyQueueObjectDecodes() throws {
        let q = try decoder().decode(PendingActionList.self, from: Data("{}".utf8))
        XCTAssertEqual(q, PendingActionList())
    }

    func testActionRoundTripsWithAllFields() throws {
        let a = WidgetAction(id: "e", kind: .logExpense, target: nil, amount: 12.5, until: Date(timeIntervalSince1970: 1_800_000_100),
                             category: "food", note: "lunch", createdAt: Date(timeIntervalSince1970: 1_800_000_000), attempts: 2)
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        XCTAssertEqual(try decoder().decode(WidgetAction.self, from: e.encode(a)), a)
    }

    func testNutritionWithoutDefaultedKeysDecodes() throws {
        let json = #"{"day":1800000000,"waterMl":500}"#
        let n = try decoder().decode(WidgetSnapshot.NutritionToday.self, from: Data(json.utf8))
        XCTAssertEqual(n.waterMl, 500)
        XCTAssertNil(n.waterGoalMl)
        XCTAssertFalse(n.imperial)
    }

    /// The same widget button on a snapshot that outlived midnight is a new tap the next day.
    func testDailyActionIdChangesWithTheDayOnly() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let s = WidgetSnapshot.empty
        let morning = cal.date(from: DateComponents(year: 2027, month: 3, day: 1, hour: 9))!
        let evening = cal.date(from: DateComponents(year: 2027, month: 3, day: 1, hour: 22))!
        let nextDay = cal.date(from: DateComponents(year: 2027, month: 3, day: 2, hour: 9))!
        let id = { (d: Date) in s.dailyActionId("water", ["0"], now: d, calendar: cal) }
        XCTAssertEqual(id(morning), id(evening))
        XCTAssertNotEqual(id(morning), id(nextDay))
        var q = PendingActionList()
        XCTAssertTrue(q.enqueue(WidgetAction(id: id(morning), kind: .addWater, amount: 250, createdAt: morning)))
        q.markApplied(id(morning), at: morning)
        XCTAssertTrue(q.enqueue(WidgetAction(id: id(nextDay), kind: .addWater, amount: 250, createdAt: nextDay)))
    }

    func testWidgetDeepLinksResolve() {
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://pay")!), .pay)
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://gym")!), .gym)
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://reminders")!), .reminders)
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://lawnbros/job/abc")!), .lawnBrosJob("abc"))
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://expense")!), .expense)
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://quickadd")!), .quickAdd)
        XCTAssertEqual(DeepLinkRoute(WidgetDeepLinks.url("lawnbros", "lead", "Jo 50% off|x")!), .lawnBrosLead("Jo 50% off|x"),
                       "a key with a literal % survives the round trip")
    }
}
