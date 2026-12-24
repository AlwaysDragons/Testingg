import XCTest
@testable import Forge

/// Next push / pull / legs day from the Hevy history (Phase 1 item 4).
final class NextWorkoutTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private let primary: (HevyExercise) -> MuscleGroup = { MuscleGroup.guess(fromTitle: $0.title) }

    private func set() -> HevySet {
        HevySet(index: 0, type: "normal", weightKg: 60, reps: 8, distanceMeters: nil, durationSeconds: nil, rpe: nil)
    }

    private func exercise(_ title: String, sets: Int = 3) -> HevyExercise {
        HevyExercise(index: 0, title: title, notes: nil, exerciseTemplateId: nil, supersetId: nil, sets: Array(repeating: set(), count: sets))
    }

    private func workout(_ title: String, _ start: Date, _ exercises: [HevyExercise]) -> HevyWorkout {
        HevyWorkout(id: title + "\(start.timeIntervalSince1970)", title: title, description: nil, startTime: start,
                    endTime: start.addingTimeInterval(3600), updatedAt: nil, exercises: exercises)
    }

    private var push: [HevyExercise] { [exercise("Bench Press"), exercise("Shoulder Press"), exercise("Tricep Pushdown")] }
    private var pull: [HevyExercise] { [exercise("Lat Pulldown"), exercise("Seated Row"), exercise("Bicep Curl")] }
    private var legs: [HevyExercise] { [exercise("Squat"), exercise("Leg Press"), exercise("Romanian Deadlift")] }

    func testLegsSkippedSinceNovemberBeatsPush() {
        // The bug: last session was Push (Dec 17), legs not since Nov 18, yet it said "Push day".
        let history = [
            workout("Legs", date(2026, 11, 18, 18), legs),
            workout("Pull", date(2026, 12, 15, 18), pull),
            workout("Push", date(2026, 12, 17, 18), push),
        ]
        let s = NextWorkout.suggest(workouts: history, primary: primary, now: date(2026, 12, 24, 10), calendar: cal)
        XCTAssertEqual(s?.focus, .legs)
        XCTAssertEqual(s?.daysSince, 36)
        XCTAssertEqual(s?.skipped, true)
        XCTAssertEqual(s?.reason, "Legs: last trained Nov 18 · 36 days ago")
    }

    func testLeastRecentWithoutSkipHasShortReason() {
        let history = [
            workout("Push", date(2026, 12, 20, 18), push),
            workout("Pull", date(2026, 12, 21, 18), pull),
            workout("Legs", date(2026, 12, 22, 18), legs),
        ]
        let s = NextWorkout.suggest(workouts: history, primary: primary, now: date(2026, 12, 24, 10), calendar: cal)
        XCTAssertEqual(s?.focus, .push)
        XCTAssertEqual(s?.skipped, false)
        XCTAssertEqual(s?.reason, "Push: last trained Dec 20")
    }

    func testSplitMissingFromHistoryComesFirst() {
        let history = [workout("Push", date(2026, 12, 20, 18), push), workout("Pull", date(2026, 12, 22, 18), pull)]
        let s = NextWorkout.suggest(workouts: history, primary: primary, now: date(2026, 12, 24, 10), calendar: cal)
        XCTAssertEqual(s?.focus, .legs)
        XCTAssertNil(s?.lastTrained)
        XCTAssertEqual(s?.reason, "Legs: not in your Hevy history")
    }

    func testNoHistoryNoSuggestion() {
        XCTAssertNil(NextWorkout.suggest(workouts: [], primary: primary, now: date(2026, 12, 24), calendar: cal))
        let cardio = workout("Run", date(2026, 12, 20), [exercise("Treadmill")])
        XCTAssertNil(NextWorkout.suggest(workouts: [cardio], primary: primary, now: date(2026, 12, 24), calendar: cal))
    }

    func testUpperDayCountsForPushAndPull() {
        let upper = workout("Upper", date(2026, 12, 20), [exercise("Bench Press"), exercise("Seated Row")])
        XCTAssertEqual(NextWorkout.categories(of: upper, primary: primary), [.push, .pull])
        // A couple of curls on push day don't make it a pull day.
        let mostlyPush = workout("Push", date(2026, 12, 20), push + [exercise("Bicep Curl", sets: 1)])
        XCTAssertEqual(NextWorkout.categories(of: mostlyPush, primary: primary), [.push])
    }

    func testTitleFallbackAndFutureSessionsIgnored() {
        XCTAssertEqual(NextWorkout.categories(of: workout("Leg day", date(2026, 12, 20), []), primary: primary), [.legs])
        let future = workout("Legs", date(2026, 12, 30), legs)
        let last = NextWorkout.lastTrained([future], primary: primary, now: date(2026, 12, 24))
        XCTAssertTrue(last.isEmpty)
    }

    func testOverviewLineShowsTheReason() {
        let g = Overview.Gym(trainedToday: false, trainingDays: [5], thisWeek: 1, verdict: nil, target: 4,
                             todayFocus: "Legs", lastWorkout: nil, focusReason: "Legs: last trained Nov 18 · 36 days ago")
        let line = Overview.gymLine(g, now: date(2026, 12, 24, 10), calendar: cal)   // Dec 24 2026 is a Thursday (weekday 5)
        XCTAssertEqual(line.text, "Legs day")
        XCTAssertEqual(line.detail, "Legs: last trained Nov 18 · 36 days ago")
    }
}
