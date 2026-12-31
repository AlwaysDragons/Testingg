import XCTest
@testable import Forge

/// Routine auto-update store: off and nothing picked by default, choices and snapshots kept on the phone,
/// rest measured from "Log set" check-offs. No Hevy calls (the engine's mock-Hevy tests are in RoutineTuneTests).
final class RoutineAutoUpdateTests: XCTestCase {
    private func fresh() -> (UserDefaults, URL) {
        let name = "routine-auto-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".json")
        return (d, url)
    }

    @MainActor func testOffAndNothingPickedByDefaultThenChoicesPersist() async {
        let (d, url) = fresh()
        let a = RoutineAutoUpdate(defaults: d, fileURL: url)
        XCTAssertFalse(a.enabled)
        XCTAssertTrue(a.selected.isEmpty)
        XCTAssertNil(a.nextRunText())
        a.enabled = true
        XCTAssertEqual(a.nextRunText(), "Pick a routine first")
        a.toggle(id: "r-1", title: "Push")
        let b = RoutineAutoUpdate(defaults: d, fileURL: url)
        XCTAssertTrue(b.enabled)
        XCTAssertTrue(b.isSelected("r-1"))
        XCTAssertEqual(b.nextRunText(), "Next time Hevy syncs")
        b.refreshTitles([["id": "r-1", "title": "Push A"]])
        XCTAssertEqual(b.selected["r-1"], "Push A")
        b.toggle(id: "r-1", title: "Push A")
        XCTAssertFalse(RoutineAutoUpdate(defaults: d, fileURL: url).isSelected("r-1"))
    }

    @MainActor func testLogSetStampsTheTimeAndUndoClearsIt() async {
        let t = Date(timeIntervalSince1970: 1_000_000)
        var w = LoggedWorkout(startedAt: t, lbs: false, exercises: [
            LoggedExercise(templateId: "T", title: "Bench Press (Barbell)", sets: [LoggedSet(weightText: "80", repsText: "8"), LoggedSet(weightText: "80", repsText: "8")]),
        ])
        let id = w.exercises[0].sets[0].id
        LiveWorkoutEngine.logSet(&w, setId: id, now: t)
        XCTAssertEqual(w.exercises[0].sets[0].doneAt, t)
        LiveWorkoutEngine.undoLast(&w)
        XCTAssertNil(w.exercises[0].sets[0].doneAt)
    }

    @MainActor func testRestRecordedFromCheckOffs() async {
        let (d, url) = fresh()
        let a = RoutineAutoUpdate(defaults: d, fileURL: url)
        let t = Date(timeIntervalSince1970: 1_000_000)
        var w = LoggedWorkout(startedAt: t, lbs: false, exercises: [
            LoggedExercise(templateId: "T", title: "Bench Press (Barbell)", sets: [
                LoggedSet(kind: .warmup, weightText: "40", repsText: "10", done: true, doneAt: t.addingTimeInterval(-100)),
                LoggedSet(weightText: "80", repsText: "8", done: true, doneAt: t),
                LoggedSet(weightText: "80", repsText: "8", done: true, doneAt: t.addingTimeInterval(174)),
                LoggedSet(weightText: "80", repsText: "8", done: false),
            ]),
        ])
        XCTAssertEqual(RoutineAutoUpdate.doneSets(w).count, 2)   // warm-up and open set left out
        a.recordRest(from: w)
        XCTAssertEqual(a.restSamples.map(\.seconds), [150])       // 174 s − 24 s of work
        XCTAssertEqual(RoutineAutoUpdate(defaults: d, fileURL: url).restSamples.count, 1)
        w.exercises[0].sets = []
        a.recordRest(from: w)
        XCTAssertEqual(a.restSamples.count, 1)
    }
}
