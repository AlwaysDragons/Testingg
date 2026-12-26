import XCTest
@testable import Forge

final class WorkoutLiveActivityTests: XCTestCase {
    // MARK: ContentState decoding

    #if canImport(ActivityKit) && os(iOS)
    func testOldContentStateStillDecodes() throws {
        // A state saved by a build before the set fields existed.
        let json = #"{"exercise":"Bench Press","setsDone":2,"totalSets":9,"restEndsAt":1000}"#
        let s = try JSONDecoder().decode(WorkoutActivityAttributes.ContentState.self, from: Data(json.utf8))
        XCTAssertEqual(s.exercise, "Bench Press")
        XCTAssertEqual(s.setsDone, 2)
        XCTAssertEqual(s.totalSets, 9)
        XCTAssertEqual(s.restEndsAt, Date(timeIntervalSinceReferenceDate: 1000))
        XCTAssertNil(s.setLabel)
        XCTAssertNil(s.setText)
        XCTAssertNil(s.nextSetId)
        XCTAssertNil(s.restStartedAt)
    }

    func testOldContentStateWithoutOptionalsDecodes() throws {
        let json = #"{"setsDone":0,"totalSets":0}"#
        let s = try JSONDecoder().decode(WorkoutActivityAttributes.ContentState.self, from: Data(json.utf8))
        XCTAssertNil(s.exercise)
        XCTAssertNil(s.restEndsAt)
        XCTAssertNil(s.nextSetId)
    }

    func testNewContentStateRoundTrips() throws {
        let id = UUID().uuidString
        let s = WorkoutActivityAttributes.ContentState(
            exercise: "Lat Pulldown", setsDone: 1, totalSets: 3, restEndsAt: Date(timeIntervalSinceReferenceDate: 500),
            setLabel: "Set 2 of 3", setText: "140 × 10", nextSetId: id, restStartedAt: Date(timeIntervalSinceReferenceDate: 410))
        let back = try JSONDecoder().decode(WorkoutActivityAttributes.ContentState.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }
    #endif

    // MARK: Formatting

    func testSetLabel() {
        XCTAssertEqual(LiveActivityFormat.setLabel(position: 2, of: 3), "Set 2 of 3")
        XCTAssertNil(LiveActivityFormat.setLabel(position: 0, of: 3))
        XCTAssertNil(LiveActivityFormat.setLabel(position: 4, of: 3))
        XCTAssertNil(LiveActivityFormat.setLabel(position: 1, of: 0))
    }

    func testSetText() {
        XCTAssertEqual(LiveActivityFormat.setText(weight: "140", reps: "10"), "140 × 10")
        XCTAssertEqual(LiveActivityFormat.setText(weight: " 62,5 ", reps: " 8"), "62,5 × 8")
        XCTAssertEqual(LiveActivityFormat.setText(weight: "140", reps: ""), "140")
        XCTAssertEqual(LiveActivityFormat.setText(weight: "", reps: "12"), "12 reps")
        XCTAssertEqual(LiveActivityFormat.setText(weight: "", reps: "1"), "1 rep")
        XCTAssertNil(LiveActivityFormat.setText(weight: "  ", reps: ""))
    }

    func testCompactLabelAndButtonTitle() {
        XCTAssertEqual(LiveActivityFormat.compactSetLabel("Set 2 of 3"), "Set 2/3")
        XCTAssertEqual(LiveActivityFormat.compactSetLabel("Set 12 of 14"), "Set 12/14")
        XCTAssertNil(LiveActivityFormat.compactSetLabel(nil))
        XCTAssertNil(LiveActivityFormat.compactSetLabel("Warm-up"))
        XCTAssertEqual(LiveActivityFormat.logButtonTitle("Set 2 of 3"), "Log set 2")
        XCTAssertEqual(LiveActivityFormat.logButtonTitle(nil), "Log set")
    }

    func testRestStartKeepsStartWhenRestIsOnlyExtended() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let start = now.addingTimeInterval(-30)
        // +15 s on the same rest: same sets done, earlier rest still running → keep start.
        XCTAssertEqual(LiveActivityFormat.restStart(previousStart: start, previousEnd: now.addingTimeInterval(60),
                                                    previousSetsDone: 3, newEnd: now.addingTimeInterval(75),
                                                    newSetsDone: 3, now: now), start)
        // A new set logged → new rest starts now.
        XCTAssertEqual(LiveActivityFormat.restStart(previousStart: start, previousEnd: now.addingTimeInterval(60),
                                                    previousSetsDone: 3, newEnd: now.addingTimeInterval(90),
                                                    newSetsDone: 4, now: now), now)
        // Earlier rest already over → new rest.
        XCTAssertEqual(LiveActivityFormat.restStart(previousStart: start, previousEnd: now.addingTimeInterval(-1),
                                                    previousSetsDone: 3, newEnd: now.addingTimeInterval(90),
                                                    newSetsDone: 3, now: now), now)
        // Not resting → nil.
        XCTAssertNil(LiveActivityFormat.restStart(previousStart: start, previousEnd: nil, previousSetsDone: 3,
                                                  newEnd: nil, newSetsDone: 3, now: now))
    }

    func testRestRange() {
        let a = Date(timeIntervalSince1970: 100)
        let b = Date(timeIntervalSince1970: 190)
        XCTAssertEqual(LiveActivityFormat.restRange(start: a, end: b), a...b)
        XCTAssertNil(LiveActivityFormat.restRange(start: b, end: a))
        XCTAssertNil(LiveActivityFormat.restRange(start: nil, end: b))
    }

    // MARK: Next open set

    private func workout() -> LoggedWorkout {
        let bench = LoggedExercise(templateId: "T1", title: "Bench Press", sets: [
            LoggedSet(weightText: "100", repsText: "5", done: true),
            LoggedSet(weightText: "100", repsText: "5", done: true)
        ])
        let lat = LoggedExercise(templateId: "T2", title: "Lat Pulldown", sets: [
            LoggedSet(weightText: "140", repsText: "10", done: true),
            LoggedSet(weightText: "140", repsText: "10"),
            LoggedSet()
        ])
        return LoggedWorkout(startedAt: Date(timeIntervalSince1970: 0), lbs: true, exercises: [bench, lat])
    }

    func testNextOpenSet() {
        let w = workout()
        let c = WorkoutLiveActivityContent.next(in: w)
        XCTAssertEqual(c.exercise, "Lat Pulldown")
        XCTAssertEqual(c.setText, "140 × 10")
        XCTAssertEqual(c.setLabel, "Set 2 of 3")
        XCTAssertEqual(c.nextSetId, w.exercises[1].sets[1].id)
        XCTAssertEqual(c.setsDone, 3)
        XCTAssertEqual(c.totalSets, 5)
    }

    func testNextOpenSetWithNothingTypedShowsNoNumbers() {
        var w = workout()
        w.exercises[1].sets[1].done = true
        let c = WorkoutLiveActivityContent.next(in: w)
        XCTAssertEqual(c.setLabel, "Set 3 of 3")
        XCTAssertNil(c.setText)
    }

    func testAllDoneHasNoNextSet() {
        var w = workout()
        for i in w.exercises.indices { for j in w.exercises[i].sets.indices { w.exercises[i].sets[j].done = true } }
        let c = WorkoutLiveActivityContent.next(in: w)
        XCTAssertNil(c.nextSetId)
        XCTAssertNil(c.exercise)
        XCTAssertEqual(c.setsDone, 5)
    }

    /// The Lock Screen shows (and "Log set" logs) the set of the exercise you're on, like the app's big button,
    /// not an open set left behind in an earlier exercise.
    func testNextOpenSetFollowsTheCurrentExercise() {
        var w = workout()
        w.exercises[0].sets[1].done = false          // bench still has an open set
        w.currentExerciseId = w.exercises[1].id       // but you moved on to lat pulldown
        let c = WorkoutLiveActivityContent.next(in: w)
        XCTAssertEqual(c.exercise, "Lat Pulldown")
        XCTAssertEqual(c.nextSetId, w.exercises[1].sets[1].id)
        XCTAssertEqual(c.setLabel, "Set 2 of 3")
        // Lat done too: back to the bench set left open.
        w.exercises[1].sets[1].done = true; w.exercises[1].sets[2].done = true
        XCTAssertEqual(WorkoutLiveActivityContent.next(in: w).nextSetId, w.exercises[0].sets[1].id)
    }

    func testIsOpenSetMakesLoggingIdempotent() {
        let w = workout()
        XCTAssertTrue(WorkoutLiveActivityContent.isOpenSet(w.exercises[1].sets[1].id, in: w))
        XCTAssertFalse(WorkoutLiveActivityContent.isOpenSet(w.exercises[1].sets[0].id, in: w)) // already done
        XCTAssertFalse(WorkoutLiveActivityContent.isOpenSet(UUID(), in: w))
        XCTAssertFalse(WorkoutLiveActivityContent.isOpenSet(w.exercises[1].sets[1].id, in: nil))
    }
}
