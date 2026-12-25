import XCTest
@testable import Forge

/// Live workout screen logic (pure; no network, nothing sent to Hevy): logging, corrections, undo, add set,
/// switching exercises, resume after relaunch, the short-workout decision, pending-first finish and the
/// retry dedupe matcher.
final class LiveWorkoutTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func set(_ w: String, _ r: String, done: Bool = false) -> LoggedSet {
        LoggedSet(weightText: w, repsText: r, done: done)
    }

    private func workout(rest: Int = 90) -> LoggedWorkout {
        LoggedWorkout(startedAt: t0, lbs: true, exercises: [
            LoggedExercise(templateId: "T1", title: "Bench", restSeconds: rest, sets: [set("140", "10"), set("140", "10"), set("140", "10")]),
            LoggedExercise(templateId: "T2", title: "Row", restSeconds: rest, sets: [set("120", "8"), set("120", "8")]),
        ])
    }

    // MARK: Log

    func testLogMarksDoneStartsRestAndSelectsNextOpenSet() {
        var w = workout()
        let first = w.exercises[0].sets[0].id
        XCTAssertEqual(LiveWorkoutEngine.primaryAction(w), .log(setId: first, label: "1"))
        let out = LiveWorkoutEngine.logSet(&w, setId: first, now: t0)
        XCTAssertTrue(w.exercises[0].sets[0].done)
        XCTAssertEqual(out?.startedRest?.endsAt, t0.addingTimeInterval(90))
        XCTAssertEqual(w.rest?.total, 90)
        XCTAssertEqual(LiveWorkoutEngine.selectedSetId(w), w.exercises[0].sets[1].id)
        XCTAssertEqual(WorkoutLogMath.doneSets(w), 1)
    }

    func testLogIsIdempotent() {
        var w = workout()
        let id = w.exercises[0].sets[0].id
        LiveWorkoutEngine.logSet(&w, setId: id, now: t0)
        let after = w
        XCTAssertNil(LiveWorkoutEngine.logSet(&w, setId: id, now: t0.addingTimeInterval(5)))
        XCTAssertEqual(w, after)
        XCTAssertEqual(w.undoStack?.count, 1)
    }

    func testLastSetOfExerciseThenNextThenFinish() {
        var w = workout()
        for s in w.exercises[0].sets { LiveWorkoutEngine.logSet(&w, setId: s.id, now: t0) }
        XCTAssertEqual(LiveWorkoutEngine.primaryAction(w), .next(exerciseId: w.exercises[1].id, title: "Row"))
        XCTAssertEqual(LiveWorkoutEngine.primaryTitle(LiveWorkoutEngine.primaryAction(w)), "Next: Row")
        LiveWorkoutEngine.selectExercise(&w, id: w.exercises[1].id)
        XCTAssertEqual(LiveWorkoutEngine.primaryAction(w), .log(setId: w.exercises[1].sets[0].id, label: "1"))
        for s in w.exercises[1].sets { LiveWorkoutEngine.logSet(&w, setId: s.id, now: t0) }
        XCTAssertEqual(LiveWorkoutEngine.primaryAction(w), .finish)
        XCTAssertEqual(LiveWorkoutEngine.primaryTitle(.finish), "Finish workout")
        XCTAssertNil(LiveWorkoutEngine.nextOpenSetId(w))
    }

    func testEmptyFieldsTakeEarlierSetValues() {
        var w = workout()
        w.exercises[0].sets[1] = set("", "")
        LiveWorkoutEngine.logSet(&w, setId: w.exercises[0].sets[0].id, now: t0)
        LiveWorkoutEngine.logSet(&w, setId: w.exercises[0].sets[1].id, now: t0)
        XCTAssertEqual(w.exercises[0].sets[1].weightText, "140")
        XCTAssertEqual(w.exercises[0].sets[1].repsText, "10")
    }

    // MARK: Edit a finished set

    func testSelectingFinishedSetEditsItAndSaveReturnsToOpenSet() {
        var w = workout()
        let first = w.exercises[0].sets[0].id
        LiveWorkoutEngine.logSet(&w, setId: first, now: t0)
        LiveWorkoutEngine.select(&w, setId: first)
        XCTAssertEqual(LiveWorkoutEngine.primaryAction(w), .save(setId: first, label: "1"))
        w.exercises[0].sets[0].weightText = LiveWorkoutEngine.stepped(w.exercises[0].sets[0].weightText, by: 5)
        XCTAssertEqual(w.exercises[0].sets[0].weightText, "145")
        XCTAssertTrue(w.exercises[0].sets[0].done)
        w.selectedSetId = nil
        XCTAssertEqual(LiveWorkoutEngine.selectedSetId(w), w.exercises[0].sets[1].id)
    }

    // MARK: Undo

    func testUndoRestoresSetAndStopsItsRest() {
        var w = workout()
        let before = w.exercises[0].sets[0]
        LiveWorkoutEngine.logSet(&w, setId: before.id, now: t0)
        XCTAssertNotNil(w.rest)
        XCTAssertTrue(LiveWorkoutEngine.undoLast(&w))
        XCTAssertEqual(w.exercises[0].sets[0], before)
        XCTAssertNil(w.rest)
        XCTAssertEqual(LiveWorkoutEngine.selectedSetId(w), before.id)
        XCTAssertFalse(LiveWorkoutEngine.undoLast(&w))
    }

    func testUndoLeavesALaterRestAlone() {
        var w = workout()
        LiveWorkoutEngine.logSet(&w, setId: w.exercises[0].sets[0].id, now: t0)
        let manual = LoggedRest(endsAt: t0.addingTimeInterval(500), total: 500, exercise: "Bench")
        w.rest = manual
        LiveWorkoutEngine.undoLast(&w)
        XCTAssertEqual(w.rest, manual)
    }

    func testAdjustRestNeverBelowZero() {
        var w = workout()
        LiveWorkoutEngine.logSet(&w, setId: w.exercises[0].sets[0].id, now: t0)
        LiveWorkoutEngine.adjustRest(&w, by: 15, now: t0)
        XCTAssertEqual(w.rest?.endsAt, t0.addingTimeInterval(105))
        XCTAssertEqual(w.rest?.total, 105)
        LiveWorkoutEngine.adjustRest(&w, by: -200, now: t0)
        XCTAssertNil(w.rest)
    }

    // MARK: Add set / switch exercise

    func testAddSetCopiesLastAndSelectsIt() {
        var w = workout()
        let id = LiveWorkoutEngine.addSet(&w, exerciseId: w.exercises[1].id)
        XCTAssertEqual(w.exercises[1].sets.count, 3)
        XCTAssertEqual(w.exercises[1].sets.last?.weightText, "120")
        XCTAssertFalse(w.exercises[1].sets.last?.done ?? true)
        XCTAssertEqual(LiveWorkoutEngine.selectedSetId(w), id)
        XCTAssertEqual(LiveWorkoutEngine.currentExercise(w)?.title, "Row")
    }

    func testSwitchExerciseAndPrevNext() {
        var w = workout()
        XCTAssertEqual(LiveWorkoutEngine.currentExercise(w)?.title, "Bench")
        LiveWorkoutEngine.moveCurrent(&w, by: 1)
        XCTAssertEqual(LiveWorkoutEngine.currentExercise(w)?.title, "Row")
        LiveWorkoutEngine.moveCurrent(&w, by: 1)   // no wrap
        XCTAssertEqual(LiveWorkoutEngine.currentExercise(w)?.title, "Row")
        LiveWorkoutEngine.moveCurrent(&w, by: -1)
        XCTAssertEqual(LiveWorkoutEngine.currentExercise(w)?.title, "Bench")
        XCTAssertEqual(LiveWorkoutEngine.nextOpenSetId(w), w.exercises[0].sets[0].id)
    }

    func testSegmentsAndSummary() {
        var w = workout()
        LiveWorkoutEngine.logSet(&w, setId: w.exercises[0].sets[0].id, now: t0)
        XCTAssertEqual(LiveWorkoutEngine.segments(w)[0], 1.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(LiveWorkoutEngine.segments(w)[1], 0)
        XCTAssertEqual(LiveWorkoutEngine.summary(w), "1 set · 1,400 lb")
    }

    // MARK: Exercise kinds and text

    func testModesAndAccessibilityText() {
        XCTAssertEqual(LoggedExerciseMode(hevyType: "bodyweight_reps"), .repsOnly)
        XCTAssertEqual(LoggedExerciseMode(hevyType: "duration"), .duration)
        XCTAssertEqual(LoggedExerciseMode(hevyType: "distance_duration"), .distanceDuration)
        XCTAssertEqual(LoggedExerciseMode(hevyType: nil), .weightReps)
        let s = set("140", "10")
        XCTAssertEqual(LiveWorkoutEngine.accessibilityText(s, label: "2", mode: .weightReps, lbs: true), "Set 2, 140 pounds, 10 reps, not done")
        XCTAssertEqual(LiveWorkoutEngine.valueText(s, mode: .weightReps, lbs: true), "140 × 10")
        var plank = LoggedSet()
        plank.durationSeconds = 90
        XCTAssertEqual(LiveWorkoutEngine.valueText(plank, mode: .duration, lbs: true), "1:30")
        XCTAssertEqual(LiveWorkoutEngine.seconds(fromText: "1:30"), 90)
        XCTAssertEqual(LiveWorkoutEngine.stepped("", by: 2.5), "2.5")
        XCTAssertEqual(LiveWorkoutEngine.stepped("5", by: -10), "0")
    }

    func testHevyBodyCarriesDurationAndDistance() throws {
        var s = LoggedSet(done: true)
        s.durationSeconds = 600
        s.distanceMeters = 1609.344
        let e = LoggedExercise(templateId: "RUN", title: "Running", sets: [s], exerciseType: "distance_duration")
        let sets = WorkoutLogMath.hevySets(e, lbs: true)
        XCTAssertEqual(sets.first?["duration_seconds"] as? Int, 600)
        XCTAssertEqual(try XCTUnwrap(sets.first?["distance_meters"] as? Double), 1609.344, accuracy: 0.001)
    }

    // MARK: Resume after relaunch

    func testEncodeDecodeKeepsRestCursorAndUndo() throws {
        var w = workout()
        LiveWorkoutEngine.logSet(&w, setId: w.exercises[0].sets[0].id, now: t0)
        let data = try JSONEncoder().encode(w)
        let back = try JSONDecoder().decode(LoggedWorkout.self, from: data)
        XCTAssertEqual(back, w)
        XCTAssertEqual(back.rest?.endsAt, t0.addingTimeInterval(90))
        XCTAssertEqual(back.undoStack?.count, 1)
    }

    func testOldSavedWorkoutWithoutNewFieldsStillDecodes() throws {
        let json = """
        {"id":"\(UUID().uuidString)","startedAt":0,"lbs":true,"exercises":[{"id":"\(UUID().uuidString)","title":"Bench","notes":"","restSeconds":90,
        "sets":[{"id":"\(UUID().uuidString)","kind":"normal","weightText":"100","repsText":"5","done":true}]}]}
        """
        let w = try JSONDecoder().decode(LoggedWorkout.self, from: Data(json.utf8))
        XCTAssertNil(w.rest)
        XCTAssertNil(w.exercises[0].sets[0].durationSeconds)
        XCTAssertEqual(WorkoutLogMath.doneSets(w), 1)
    }

    @MainActor
    func testSessionResumesWorkoutAndRestAfterRelaunch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        var w = workout(rest: 600)
        LiveWorkoutEngine.logSet(&w, setId: w.exercises[0].sets[0].id, now: Date())
        let a = WorkoutSession(folder: dir)
        a.workout = w
        let b = WorkoutSession(folder: dir)
        XCTAssertEqual(b.workout, w)
        XCTAssertNotNil(b.restEndsAt)
        XCTAssertEqual(b.restTotal, 600)
    }

    // MARK: Finish

    func testTinyWorkoutDecision() {
        var w = workout()
        for s in w.exercises[0].sets { LiveWorkoutEngine.logSet(&w, setId: s.id, now: t0) }
        XCTAssertTrue(WorkoutFinishMath.isTiny(w, endedAt: t0.addingTimeInterval(120)))   // 3 sets, 2 min
        XCTAssertFalse(WorkoutFinishMath.isTiny(w, endedAt: t0.addingTimeInterval(1800))) // 3 sets, 30 min
        var two = workout()
        LiveWorkoutEngine.logSet(&two, setId: two.exercises[0].sets[0].id, now: t0)
        LiveWorkoutEngine.logSet(&two, setId: two.exercises[0].sets[1].id, now: t0)
        XCTAssertTrue(WorkoutFinishMath.isTiny(two, endedAt: t0.addingTimeInterval(3600)))  // 2 sets
    }

    @MainActor
    func testHandOffWritesPendingBeforeClearingCurrent() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = WorkoutSession(folder: dir)
        var w = workout()
        LiveWorkoutEngine.logSet(&w, setId: w.exercises[0].sets[0].id, now: t0)
        session.workout = w
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.currentURL.path))

        let item = try XCTUnwrap(session.handOff(title: "Push", description: "", uncounted: true, endedAt: t0.addingTimeInterval(600)))
        XCTAssertNil(session.workout)
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.currentURL.path))
        let onDisk = try JSONDecoder().decode([PendingHevyWorkout].self, from: Data(contentsOf: session.pendingURL))
        XCTAssertEqual(onDisk.map(\.id), [w.id])
        XCTAssertEqual(onDisk.first?.uncounted, true)
        XCTAssertEqual(onDisk.first?.attempts, 0)
        XCTAssertNil(onDisk.first?.workout.rest)
        // A relaunch right now (force-quit during upload) still has the workout.
        XCTAssertEqual(WorkoutSession(folder: dir).pending.map(\.id), [item.id])
    }

    func testPendingAfterHandOffReplacesSameWorkout() {
        let w = workout()
        let a = PendingHevyWorkout(workout: w, title: "A", description: "", endedAt: t0, lastError: nil)
        var b = a
        b.lastError = "offline"
        let list = WorkoutFinishMath.pendingAfterHandOff([a], adding: b)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.lastError, "offline")
    }

    // MARK: Retry dedupe

    func testDedupeMatchesSameStartAndTitleOnly() {
        let start = WorkoutLogMath.hevyTime(t0)
        let other = WorkoutLogMath.hevyTime(t0.addingTimeInterval(3600))
        let remote: [[String: Any]] = [
            ["id": "x1", "title": "Push", "start_time": other],
            ["id": "x2", "title": "Pull", "start_time": start],
            ["id": "x3", "title": " push ", "start_time": start],
        ]
        XCTAssertEqual(HevyUploadDedupe.matchingId(in: remote, startedAt: t0, title: "Push"), "x3")
        XCTAssertNil(HevyUploadDedupe.matchingId(in: remote, startedAt: t0, title: "Legs"))
        XCTAssertNil(HevyUploadDedupe.matchingId(in: [], startedAt: t0, title: "Push"))
    }

    func testSentTitleFallsBackToDefault() {
        let item = PendingHevyWorkout(workout: LoggedWorkout(routineTitle: "Push A", startedAt: t0, lbs: true), title: "  ",
                                      description: "", endedAt: t0, lastError: nil)
        XCTAssertEqual(WorkoutFinishMath.sentTitle(item), "Push A")
    }

    // MARK: Recommended workout

    func testStartFromRecommendedFillsPlannedValues() {
        let rec = RecommendedWorkout(title: "Push", reason: "", exercises: [
            RecommendedWorkout.Item(title: "Bench", templateId: "T1", lastText: nil, plannedWeightKg: 100, plannedReps: 5, sets: 3),
        ])
        let w = LiveWorkoutEngine.workout(from: rec, lbs: false, now: t0)
        XCTAssertEqual(w.routineTitle, "Push")
        XCTAssertEqual(w.exercises.first?.sets.count, 3)
        XCTAssertEqual(w.exercises.first?.sets.first?.weightText, "100")
        XCTAssertEqual(w.exercises.first?.sets.first?.repsText, "5")
        XCTAssertEqual(Set(w.exercises[0].sets.map(\.id)).count, 3)
    }
}
