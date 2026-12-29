import XCTest
@testable import Forge

/// Overnight widget fixes: habits tapped on a snapshot from an earlier day, widget plurals,
/// the cached Live Activity time formatter.
final class OvernightWidgetsTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    /// Thursday 2027-01-14 12:00 UTC.
    private let noon = Date(timeIntervalSince1970: 1_799_928_000)

    private func snapshot(updated: Date, done: Bool, period: String? = nil) -> WidgetSnapshot {
        WidgetSnapshot(updated: updated, line: "x", dueToday: 0, overdue: 0, remindersDue: 0, habitsLeft: done ? 0 : 1, areas: [],
                       habits: [.init(id: "h1", title: "Read", doneToday: done, period: period)], readiness: nil)
    }

    // MARK: Habits

    func testDoneTodayOnlyCountsWhileTheSnapshotIsFromToday() {
        let h = WidgetSnapshot.Habit(id: "h", title: "Read", doneToday: true)
        XCTAssertTrue(h.isDone(at: noon, snapshotUpdated: noon.addingTimeInterval(-3600), calendar: utc))
        XCTAssertFalse(h.isDone(at: noon, snapshotUpdated: noon.addingTimeInterval(-86_400), calendar: utc))
    }

    func testWeeklyHabitStaysDoneAllWeek() {
        let h = WidgetSnapshot.Habit(id: "h", title: "Long run", doneToday: true, period: "week")
        // Written Monday, read Thursday of the same (Monday-start) week.
        XCTAssertTrue(h.isDone(at: noon, snapshotUpdated: noon.addingTimeInterval(-3 * 86_400), calendar: utc))
        // Written the week before.
        XCTAssertFalse(h.isDone(at: noon, snapshotUpdated: noon.addingTimeInterval(-7 * 86_400), calendar: utc))
    }

    func testTapOnYesterdaysSnapshotShowsAsDone() {
        // Yesterday's snapshot still says "done" (yesterday's log). Today's tap must count, and show.
        let yesterday = noon.addingTimeInterval(-86_400)
        let action = WidgetAction(id: "a", kind: .logHabit, target: "H1", createdAt: noon)
        let s = action.applied(to: snapshot(updated: yesterday, done: true), now: noon, calendar: utc)
        XCTAssertEqual(s.habits[0].doneOn, noon)
        XCTAssertTrue(s.habits[0].isDone(at: noon, snapshotUpdated: s.updated, calendar: utc))
        // And it isn't done tomorrow.
        XCTAssertFalse(s.habits[0].isDone(at: noon.addingTimeInterval(86_400), snapshotUpdated: s.updated, calendar: utc))
    }

    func testSecondTapTheSameDayChangesNothing() {
        let action = WidgetAction(id: "a", kind: .logHabit, target: "h1", createdAt: noon)
        let once = action.applied(to: snapshot(updated: noon, done: false), now: noon, calendar: utc)
        XCTAssertEqual(once.habitsLeft, 0)
        XCTAssertEqual(action.applied(to: once, now: noon.addingTimeInterval(60), calendar: utc), once)
    }

    func testOldSnapshotWithoutDoneOnStillDecodes() throws {
        let json = #"{"id":"h1","title":"Stretch","doneToday":true}"#
        let h = try JSONDecoder().decode(WidgetSnapshot.Habit.self, from: Data(json.utf8))
        XCTAssertNil(h.doneOn)
        XCTAssertNil(h.period)
    }

    // MARK: Plurals

    func testPlurals() {
        XCTAssertEqual(WidgetPlural.count(1, "reminder"), "1 reminder")
        XCTAssertEqual(WidgetPlural.count(0, "reminder"), "0 reminders")
        XCTAssertEqual(WidgetPlural.count(3, "workout"), "3 workouts")
        XCTAssertEqual(WidgetPlural.count(2, "person", plural: "people"), "2 people")
        XCTAssertEqual(WidgetPlural.word(1, "job"), "job")
        XCTAssertEqual(WidgetPlural.word(4, "job"), "jobs")
    }

    func testOneSetWithoutAPlan() {
        XCTAssertEqual(LiveActivityFormat.setsLabel(done: 1, total: 0), "1 set")
        XCTAssertEqual(LiveActivityFormat.setsLabel(done: 2, total: 0), "2 sets")
    }

    // MARK: Time formatter cache

    func testTimeFollowsTheCalendarsTimeZone() {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = TimeZone(identifier: "America/New_York")!
        XCTAssertEqual(LiveActivityText.time(noon, calendar: utc), "12:00 PM")
        XCTAssertEqual(LiveActivityText.time(noon, calendar: ny), "7:00 AM")
        // Cached formatters stay per time zone.
        XCTAssertEqual(LiveActivityText.time(noon, calendar: utc), "12:00 PM")
    }

    // MARK: Deep links

    func testWorkoutLinkIsItsOwnRoute() {
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://workout")!), .workout)
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://gym")!), .gym)
    }
}
