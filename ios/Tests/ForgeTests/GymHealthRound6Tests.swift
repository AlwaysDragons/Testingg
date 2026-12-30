import XCTest
@testable import Forge

/// Round 6, gym & health: deleting a set during a live workout, the cached volume formatter.
/// Pure; nothing is sent to Hevy.
final class GymHealthRound6Tests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func workout() -> LoggedWorkout {
        LoggedWorkout(startedAt: t0, lbs: true, exercises: [
            LoggedExercise(templateId: "T1", title: "Bench", restSeconds: 90, sets: [
                LoggedSet(weightText: "140", repsText: "10"), LoggedSet(weightText: "140", repsText: "10"),
                LoggedSet(weightText: "140", repsText: "10"),
            ]),
        ])
    }

    func testDeletingTheSelectedSetSelectsTheNextOpenOne() {
        var w = workout()
        let ids = w.exercises[0].sets.map(\.id)
        LiveWorkoutEngine.select(&w, setId: ids[1])
        LiveWorkoutEngine.deleteSet(&w, exerciseId: w.exercises[0].id, setId: ids[1])
        XCTAssertEqual(w.exercises[0].sets.map(\.id), [ids[0], ids[2]])
        XCTAssertEqual(w.selectedSetId, ids[2])
        XCTAssertEqual(LiveWorkoutEngine.primaryAction(w), .log(setId: ids[2], label: "2"))
    }

    func testDeletingTheLastSelectedSetFallsBackToAnEarlierOpenSet() {
        var w = workout()
        let ids = w.exercises[0].sets.map(\.id)
        LiveWorkoutEngine.select(&w, setId: ids[2])
        LiveWorkoutEngine.deleteSet(&w, exerciseId: w.exercises[0].id, setId: ids[2])
        XCTAssertEqual(w.selectedSetId, ids[0])
    }

    func testDeletingALoggedSetDropsItsUndoSoUndoStillWorksOnTheOthers() {
        var w = workout()
        let ids = w.exercises[0].sets.map(\.id)
        LiveWorkoutEngine.logSet(&w, setId: ids[0], now: t0)
        LiveWorkoutEngine.logSet(&w, setId: ids[1], now: t0)
        LiveWorkoutEngine.deleteSet(&w, exerciseId: w.exercises[0].id, setId: ids[1])
        XCTAssertEqual(w.undoStack?.count, 1)
        XCTAssertTrue(LiveWorkoutEngine.undoLast(&w))
        XCTAssertFalse(w.exercises[0].sets[0].done)   // undo reached the set that still exists
        XCTAssertEqual(w.selectedSetId, ids[0])
    }

    func testDeletingAnUnselectedSetKeepsTheSelection() {
        var w = workout()
        let ids = w.exercises[0].sets.map(\.id)
        LiveWorkoutEngine.select(&w, setId: ids[0])
        LiveWorkoutEngine.deleteSet(&w, exerciseId: w.exercises[0].id, setId: ids[2])
        XCTAssertEqual(w.selectedSetId, ids[0])
    }

    func testDeletingAnUnknownSetChangesNothing() {
        var w = workout()
        let before = w
        LiveWorkoutEngine.deleteSet(&w, exerciseId: w.exercises[0].id, setId: UUID())
        LiveWorkoutEngine.deleteSet(&w, exerciseId: UUID(), setId: w.exercises[0].sets[0].id)
        XCTAssertEqual(w, before)
    }

    func testGroupedVolume() {
        XCTAssertEqual(LiveWorkoutEngine.grouped(5150), "5,150")
        XCTAssertEqual(LiveWorkoutEngine.grouped(0), "0")
        XCTAssertEqual(LiveWorkoutEngine.grouped(1234567.6), "1,234,568")
        XCTAssertEqual(LiveWorkoutEngine.grouped(.nan), "0")
        XCTAssertEqual(LiveWorkoutEngine.grouped(.infinity), "0")
    }
}

/// Round 6 app-only parts (need the app target: HabitsStore, MeasurementUnits).
final class HealthRound6AppTests: XCTestCase {
    private func streak(_ id: UUID, done: Bool, current: Int) -> HabitStreak {
        HabitStreak(itemId: id, title: "Read", current: current, longest: current, doneToday: done, last7: current, areaId: nil, unit: nil)
    }

    func testReloadKeepsAHabitCheckThatIsStillSaving() {
        let a = UUID(), b = UUID()
        let shown = [a: streak(a, done: true, current: 5), b: streak(b, done: true, current: 3)]
        // The server hasn't seen B's check yet.
        let server = [streak(a, done: true, current: 5), streak(b, done: false, current: 2)]
        let merged = HabitsStore.merged(server: server, current: shown, inFlight: [b])
        XCTAssertEqual(merged[b]?.doneToday, true)
        XCTAssertEqual(merged[b]?.current, 3)
        XCTAssertEqual(merged[a], server[0])
    }

    func testReloadTakesTheServerOnceNothingIsSaving() {
        let a = UUID()
        let merged = HabitsStore.merged(server: [streak(a, done: false, current: 2)], current: [a: streak(a, done: true, current: 3)], inFlight: [])
        XCTAssertEqual(merged[a]?.doneToday, false)
    }

    func testMeasurementUnitChoicesFitTheType() {
        XCTAssertEqual(MeasurementUnits.choices("waist"), ["in", "cm"])
        XCTAssertEqual(MeasurementUnits.choices("weight"), ["lb", "kg"])
        XCTAssertEqual(MeasurementUnits.choices("body_fat"), ["%"])
        for type in ["waist", "chest", "arm", "thigh", "hips", "neck", "body_fat", "weight"] {
            for lbs in [true, false] {
                XCTAssertTrue(MeasurementUnits.choices(type).contains(MeasurementUnits.defaultUnit(type, lbs: lbs)), type)
            }
        }
    }

    func testProgressPhotoSizeNeverEnlargesAndKeepsShape() {
        let s = MeasurementUnits.scaledSize(width: 4032, height: 3024, maxLong: 2048)
        XCTAssertEqual(s.width, 2048)
        XCTAssertEqual(s.height, 1536)
        let small = MeasurementUnits.scaledSize(width: 800, height: 600, maxLong: 2048)
        XCTAssertEqual(small.width, 800)
        XCTAssertEqual(small.height, 600)
        XCTAssertEqual(MeasurementUnits.scaledSize(width: 0, height: 600, maxLong: 2048).width, 0)
    }
}
