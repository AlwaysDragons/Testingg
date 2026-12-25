import XCTest
@testable import Forge

/// In-app workout logger: totals, set labels, previous values, PRs and the Hevy body.
final class WorkoutLoggerTests: XCTestCase {
    private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: Double(n) * 86_400) }

    private func hevySet(_ type: String = "normal", _ kg: Double?, _ reps: Int?) -> HevySet {
        HevySet(index: 0, type: type, weightKg: kg, reps: reps, distanceMeters: nil, durationSeconds: nil, rpe: nil)
    }

    private func hevyWorkout(_ d: Int, template: String = "T1", title: String = "Bench Press (Barbell)", sets: [HevySet]) -> HevyWorkout {
        HevyWorkout(id: "w\(d)", title: "Push", description: nil, startTime: day(d), endTime: day(d), updatedAt: nil, exercises: [
            HevyExercise(index: 0, title: title, notes: nil, exerciseTemplateId: template, supersetId: nil, sets: sets),
        ])
    }

    private func set(_ kind: LoggedSetKind = .normal, _ w: String, _ r: String, done: Bool = true) -> LoggedSet {
        LoggedSet(kind: kind, weightText: w, repsText: r, done: done)
    }

    private func set(_ w: String, _ r: String, done: Bool = true) -> LoggedSet {
        set(.normal, w, r, done: done)
    }

    private func hevySet(_ kg: Double?, _ reps: Int?) -> HevySet { hevySet("normal", kg, reps) }

    // MARK: Totals

    func testVolumeAndSetsCountOnlyCheckedSets() {
        let e = LoggedExercise(templateId: "T1", title: "Bench", sets: [
            set(.warmup, "20", "10"), set("60", "8"), set("60", "8", done: false),
        ])
        let w = LoggedWorkout(startedAt: day(10), lbs: false, exercises: [e])
        XCTAssertEqual(WorkoutLogMath.volume(w), 20 * 10 + 60 * 8, accuracy: 0.001)
        XCTAssertEqual(WorkoutLogMath.doneSets(w), 2)
        XCTAssertEqual(WorkoutLogMath.totalSets(w), 3)
    }

    func testDecimalCommaAndJunkParsing() {
        XCTAssertEqual(WorkoutLogMath.number("62,5"), 62.5)
        XCTAssertNil(WorkoutLogMath.number(""))
        XCTAssertNil(WorkoutLogMath.number("abc"))
        XCTAssertEqual(WorkoutLogMath.kg("135", lbs: true)!, 61.24, accuracy: 0.001)
        XCTAssertEqual(WorkoutLogMath.displayText(kg: 61.235, lbs: true), "135")
        XCTAssertEqual(WorkoutLogMath.displayText(kg: 62.5, lbs: false), "62.5")
    }

    func testSetLabels() {
        let sets = [set(.warmup, "", ""), set(.normal, "", ""), set(.dropset, "", ""), set(.normal, "", ""), set(.failure, "", "")]
        XCTAssertEqual(WorkoutLogMath.setLabels(sets), ["W", "1", "D", "3", "F"])
    }

    func testDefaultTitle() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(WorkoutLogMath.defaultTitle(startedAt: Date(timeIntervalSince1970: 8 * 3600), routine: nil, calendar: cal), "Morning Workout")
        XCTAssertEqual(WorkoutLogMath.defaultTitle(startedAt: Date(timeIntervalSince1970: 19 * 3600), routine: nil, calendar: cal), "Evening Workout")
        XCTAssertEqual(WorkoutLogMath.defaultTitle(startedAt: Date(), routine: "Push A", calendar: cal), "Push A")
    }

    // MARK: Previous

    func testPreviousUsesNewestEarlierWorkoutAndPairsWarmupsSeparately() {
        let history = [
            hevyWorkout(1, sets: [hevySet(nil, 8)]),
            hevyWorkout(5, sets: [hevySet("warmup", 20, 10), hevySet(60, 8), hevySet(62.5, 6)]),
            hevyWorkout(20, sets: [hevySet(100, 1)]),   // after the workout started: ignored
        ]
        let prev = WorkoutLogMath.previousSets(templateId: "T1", title: "x", in: history, before: day(10))
        XCTAssertEqual(prev.count, 3)
        let rows = [set(.warmup, "", ""), set(.normal, "", ""), set(.normal, "", ""), set(.normal, "", "")]
        XCTAssertEqual(WorkoutLogMath.previous(for: rows, index: 0, history: prev)?.weightKg, 20)
        XCTAssertEqual(WorkoutLogMath.previous(for: rows, index: 1, history: prev)?.weightKg, 60)
        XCTAssertEqual(WorkoutLogMath.previous(for: rows, index: 2, history: prev)?.weightKg, 62.5)
        XCTAssertNil(WorkoutLogMath.previous(for: rows, index: 3, history: prev))
        XCTAssertEqual(WorkoutLogMath.previousText(prev[1], lbs: false), "60 × 8")
        XCTAssertEqual(WorkoutLogMath.previousText(nil, lbs: false), "-")
    }

    func testPreviousFallsBackToTitleWithoutTemplate() {
        let history = [hevyWorkout(1, template: "OTHER", title: "Pull Up", sets: [hevySet(nil, 12)])]
        XCTAssertEqual(WorkoutLogMath.previousSets(templateId: nil, title: "pull up", in: history).count, 1)
    }

    func testCheckingEmptySetFillsFromPrevious() {
        let filled = WorkoutLogMath.filledFromPrevious(LoggedSet(), previous: hevySet(60, 8), lbs: false)
        XCTAssertEqual(filled.weightText, "60")
        XCTAssertEqual(filled.repsText, "8")
        let typed = WorkoutLogMath.filledFromPrevious(set("70", "5", done: false), previous: hevySet(60, 8), lbs: false)
        XCTAssertEqual(typed.weightText, "70")
        XCTAssertEqual(typed.repsText, "5")
    }

    func testAddSetCopiesLastValuesUnchecked() {
        let next = WorkoutLogMath.nextSet(after: [set(.failure, "60", "8")])
        XCTAssertEqual(next.kind, .normal)
        XCTAssertEqual(next.weightText, "60")
        XCTAssertFalse(next.done)
    }

    // MARK: PRs

    func testPRsAgainstHistory() {
        let history = [hevyWorkout(1, sets: [hevySet("warmup", 100, 1), hevySet(60, 8)])]
        let heavier = LoggedWorkout(startedAt: day(10), lbs: false, exercises: [
            LoggedExercise(templateId: "T1", title: "Bench", sets: [set("62.5", "8")]),
        ])
        let prs = WorkoutLogMath.prs(heavier, history: history)
        XCTAssertEqual(Set(prs.map(\.kind)), Set<WorkoutLogMath.PRKind>([.heaviest, .e1rm]))   // the warm-up 100 kg doesn't count
        let same = LoggedWorkout(startedAt: day(10), lbs: false, exercises: [
            LoggedExercise(templateId: "T1", title: "Bench", sets: [set("60", "8"), set("70", "5", done: false)]),
        ])
        XCTAssertTrue(WorkoutLogMath.prs(same, history: history).isEmpty)
    }

    func testNoPRWithoutHistoryAndBodyweightReps() {
        let w = LoggedWorkout(startedAt: day(10), lbs: false, exercises: [
            LoggedExercise(templateId: "NEW", title: "New", sets: [set("100", "5")]),
            LoggedExercise(templateId: "T1", title: "Pull Up", sets: [set("", "13")]),
        ])
        let history = [hevyWorkout(1, sets: [hevySet(nil, 12)])]
        let prs = WorkoutLogMath.prs(w, history: history)
        XCTAssertEqual(prs.map(\.kind), [.reps])
        XCTAssertEqual(prs.first?.value, 13)
    }

    // MARK: Hevy body

    func testHevyBodyMapsSetTypesAndSkipsUncheckedAndUnmatched() throws {
        let w = LoggedWorkout(routineTitle: "Push A", startedAt: day(10), lbs: true, exercises: [
            LoggedExercise(templateId: "T1", title: "Bench", notes: " heavy ", sets: [
                set(.warmup, "95", "10"), set(.normal, "135", "8"), set(.dropset, "115", "6"), set(.failure, "", "4"),
                set(.normal, "135", "8", done: false),
            ]),
            LoggedExercise(templateId: nil, title: "Mystery", sets: [set("10", "10")]),
            LoggedExercise(templateId: "T2", title: "Fly", sets: [set("20", "10", done: false)]),
        ])
        let body = WorkoutLogMath.hevyBody(w, title: "  ", description: "", endedAt: day(10).addingTimeInterval(3600))
        let workout = try XCTUnwrap(body["workout"] as? [String: Any])
        XCTAssertEqual(workout["title"] as? String, "Push A")
        XCTAssertTrue(workout["description"] is NSNull)
        XCTAssertEqual(workout["start_time"] as? String, "1970-01-11T00:00:00Z")
        XCTAssertEqual(workout["end_time"] as? String, "1970-01-11T01:00:00Z")
        let exercises = try XCTUnwrap(workout["exercises"] as? [[String: Any]])
        XCTAssertEqual(exercises.count, 1)
        XCTAssertEqual(exercises[0]["exercise_template_id"] as? String, "T1")
        XCTAssertEqual(exercises[0]["notes"] as? String, "heavy")
        let sets = try XCTUnwrap(exercises[0]["sets"] as? [[String: Any]])
        XCTAssertEqual(sets.map { $0["type"] as? String }, ["warmup", "normal", "dropset", "failure"])
        XCTAssertEqual(sets[1]["weight_kg"] as? Double ?? 0, 61.24, accuracy: 0.001)
        XCTAssertEqual(sets[1]["reps"] as? Int, 8)
        XCTAssertTrue(sets[3]["weight_kg"] is NSNull)
        XCTAssertEqual(WorkoutLogMath.unsendable(w), ["Mystery"])
    }

    func testSetKindFromHevyType() {
        XCTAssertEqual(LoggedSetKind(hevyType: "warmup"), .warmup)
        XCTAssertEqual(LoggedSetKind(hevyType: "dropset"), .dropset)
        XCTAssertEqual(LoggedSetKind(hevyType: "failure"), .failure)
        XCTAssertEqual(LoggedSetKind(hevyType: "normal"), .normal)
        XCTAssertEqual(LoggedSetKind(hevyType: nil), .normal)
    }

    func testFromRoutine() {
        let warm: [String: Any] = ["type": "warmup", "weight_kg": 40.0, "reps": 10]
        let range: [String: Any] = ["start": 8, "end": 12]
        let work: [String: Any] = ["type": "normal", "weight_kg": NSNull(), "reps": NSNull(), "rep_range": range]
        let exercise: [String: Any] = ["index": 0, "title": "Row", "exercise_template_id": "R1", "rest_seconds": 120,
                                       "notes": NSNull(), "sets": [warm, work]]
        let routine: [String: Any] = ["title": "Pull A", "exercises": [exercise]]
        let w = WorkoutLogMath.fromRoutine(routine, lbs: false, now: day(3))
        XCTAssertEqual(w.routineTitle, "Pull A")
        XCTAssertEqual(w.exercises.first?.restSeconds, 120)
        XCTAssertEqual(w.exercises.first?.templateId, "R1")
        XCTAssertEqual(w.exercises.first?.sets.map(\.kind), [.warmup, .normal])
        XCTAssertEqual(w.exercises.first?.sets.first?.weightText, "40")
        XCTAssertEqual(w.exercises.first?.sets.last?.repsText, "12")
        XCTAssertEqual(w.exercises.first?.notes, "")
    }

    func testRestText() {
        XCTAssertEqual(ExerciseCard.restText(0), "Off")
        XCTAssertEqual(ExerciseCard.restText(45), "45s")
        XCTAssertEqual(ExerciseCard.restText(90), "1min 30s")
        XCTAssertEqual(ExerciseCard.restText(120), "2min")
    }
}
