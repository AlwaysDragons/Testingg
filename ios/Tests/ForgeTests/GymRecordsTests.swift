import XCTest
@testable import Forge

/// Records and comparisons shared by the live set rows, Finish, workout detail and lift detail.
final class GymRecordsTests: XCTestCase {
    private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + Double(n) * 86_400) }

    private func set(_ kg: Double?, _ reps: Int?, type: String = "normal") -> HevySet {
        HevySet(index: 0, type: type, weightKg: kg, reps: reps, distanceMeters: nil, durationSeconds: nil, rpe: nil)
    }

    private func workout(_ d: Int, id: String? = nil, title: String = "Push", exercise: String = "Bench Press (Barbell)",
                         template: String? = "T1", sets: [HevySet]) -> HevyWorkout {
        HevyWorkout(id: id ?? "w\(d)", title: title, description: nil, startTime: day(d), endTime: day(d).addingTimeInterval(3600),
                    updatedAt: nil, exercises: [
                        HevyExercise(index: 0, title: exercise, notes: nil, exerciseTemplateId: template, supersetId: nil, sets: sets),
                    ])
    }

    // MARK: Best so far

    func testBestIgnoresWarmupsLaterWorkoutsAndExcludedId() {
        let history = [
            workout(1, sets: [set(100, 5), set(140, 3, type: "warmup")]),
            workout(5, sets: [set(120, 5)]),          // after `before`
            workout(2, id: "self", sets: [set(130, 5)]),
        ]
        let b = GymRecords.best(templateId: "T1", title: "Bench", in: history, before: day(3), excluding: "self")
        XCTAssertTrue(b.hasHistory)
        XCTAssertEqual(b.heaviestKg, 100)
        XCTAssertEqual(b.reps, 5)
        XCTAssertEqual(b.e1rmKg, WorkoutLogMath.e1rm(kg: 100, reps: 5), accuracy: 0.001)
    }

    func testBestMatchesByTitleWithoutTemplate() {
        let history = [workout(1, exercise: "Pull Up", template: nil, sets: [set(nil, 10)])]
        let b = GymRecords.best(templateId: nil, title: "pull up", in: history, before: day(2))
        XCTAssertTrue(b.hasHistory)
        XCTAssertEqual(b.reps, 10)
        XCTAssertEqual(b.heaviestKg, 0)
    }

    // MARK: Record kinds

    func testFirstTimeIsNeverARecord() {
        XCTAssertTrue(GymRecords.kinds(kg: 200, reps: 5, best: GymRecords.Best()).isEmpty)
    }

    func testHeavierSetIsHeaviestAndE1rm() {
        let b = GymRecords.Best(heaviestKg: 100, e1rmKg: WorkoutLogMath.e1rm(kg: 100, reps: 5), reps: 5, hasHistory: true)
        XCTAssertEqual(GymRecords.kinds(kg: 102.5, reps: 5, best: b), [.heaviest, .e1rm])
        // Same weight, more reps: only the est. 1RM moves.
        XCTAssertEqual(GymRecords.kinds(kg: 100, reps: 8, best: b), [.e1rm])
        // Within the rounding tolerance: nothing.
        XCTAssertTrue(GymRecords.kinds(kg: 100.04, reps: 5, best: b).isEmpty)
    }

    func testBodyweightRepsRecord() {
        let b = GymRecords.Best(heaviestKg: 0, e1rmKg: 0, reps: 10, hasHistory: true)
        XCTAssertEqual(GymRecords.kinds(kg: 0, reps: 11, best: b), [.reps])
        XCTAssertTrue(GymRecords.kinds(kg: 0, reps: 10, best: b).isEmpty)
    }

    func testLiveRecordNeedsCheckedWorkingSet() {
        let b = GymRecords.Best(heaviestKg: 100, e1rmKg: WorkoutLogMath.e1rm(kg: 100, reps: 5), reps: 5, hasHistory: true)
        let open = LoggedSet(weightText: "110", repsText: "5", done: false)
        let warm = LoggedSet(kind: .warmup, weightText: "110", repsText: "5", done: true)
        let done = LoggedSet(weightText: "110", repsText: "5", done: true)
        XCTAssertFalse(GymRecords.isRecord(open, lbs: false, best: b))
        XCTAssertFalse(GymRecords.isRecord(warm, lbs: false, best: b))
        XCTAssertTrue(GymRecords.isRecord(done, lbs: false, best: b))
    }

    func testLiveRecordAgreesWithFinishRecords() {
        // Re-logging 225 lb (102.0583 kg in Hevy) must not show a trophy, same as the Finish screen.
        let history = [workout(1, sets: [set(225 / WorkoutLogMath.kgToLb, 5)])]
        let s = LoggedSet(weightText: "225", repsText: "5", done: true)
        let w = LoggedWorkout(startedAt: day(10), lbs: true, exercises: [LoggedExercise(templateId: "T1", title: "Bench", sets: [s])])
        let b = GymRecords.best(templateId: "T1", title: "Bench", in: history, before: w.startedAt)
        XCTAssertFalse(GymRecords.isRecord(s, lbs: true, best: b))
        XCTAssertTrue(WorkoutLogMath.prs(w, history: history).isEmpty)
    }

    // MARK: Saved workouts

    func testRecordsInSavedWorkoutSkipItself() {
        let earlier = workout(1, sets: [set(100, 5)])
        let now = workout(2, sets: [set(105, 5), set(60, 10, type: "warmup")])
        let r = GymRecords.records(in: now, history: [earlier, now])
        XCTAssertEqual(r[0], [.heaviest, .e1rm])
        XCTAssertTrue(GymRecords.records(in: earlier, history: [earlier, now]).isEmpty)
    }

    func testE1rmChangeVsLastSession() {
        let a = workout(1, sets: [set(100, 5)])
        let b = workout(2, sets: [set(110, 5)])
        let pct = GymRecords.e1rmChangePct(b.exercises[0], before: b.startTime, in: [a, b], excluding: b.id)
        XCTAssertEqual(pct ?? 0, 10, accuracy: 0.01)
        XCTAssertNil(GymRecords.e1rmChangePct(a.exercises[0], before: a.startTime, in: [a, b], excluding: a.id))
    }

    func testExerciseFooterAndLabels() {
        XCTAssertNil(GymRecords.exerciseFooter(kinds: [], change: 0.2))
        XCTAssertEqual(GymRecords.exerciseFooter(kinds: [.heaviest], change: 3.4), "Records: Heaviest weight · Est. 1RM +3% vs last time")
        XCTAssertEqual(GymRecords.setLabels([set(20, 10, type: "warmup"), set(100, 5), set(100, 5)]), ["Warm-up", "Set 1", "Set 2"])
    }

    // MARK: Vs last time

    func testComparisonUsesLastSameTitleAndWorkingSets() {
        let history = [
            workout(1, title: "Legs", sets: [set(100, 10)]),        // 1000 kg
            workout(3, title: " legs ", sets: [set(100, 5)]),       // 500 kg, newest Legs
            workout(4, title: "Push", sets: [set(50, 5)]),
        ]
        let w = LoggedWorkout(startedAt: day(5), lbs: false, exercises: [LoggedExercise(templateId: "T1", title: "Squat", sets: [
            LoggedSet(kind: .warmup, weightText: "60", repsText: "10", done: true),
            LoggedSet(weightText: "110", repsText: "5", done: true),
            LoggedSet(weightText: "110", repsText: "5", done: false),
        ])])
        XCTAssertEqual(GymRecords.workingVolumeKg(w), 550, accuracy: 0.001)
        let c = GymRecords.comparison(w, title: "Legs", history: history)
        XCTAssertEqual(c?.previousDate, day(3))
        XCTAssertEqual(c?.volumePct ?? 0, 10, accuracy: 0.01)
        XCTAssertEqual(c?.setsNow, 1)
        XCTAssertEqual(c?.setsBefore, 1)
        XCTAssertNil(GymRecords.comparison(w, title: "Pull", history: history))
        XCTAssertNil(GymRecords.comparison(w, title: "  ", history: history))
    }

    func testComparisonLine() {
        let same = GymRecords.Comparison(previousDate: day(1), volumePct: 0.2, setsNow: 3, setsBefore: 3)
        XCTAssertTrue(GymRecords.comparisonLine(same)?.hasPrefix("Same volume as last time") == true)
        let up = GymRecords.Comparison(previousDate: day(1), volumePct: 8.4, setsNow: 3, setsBefore: 3)
        XCTAssertTrue(GymRecords.comparisonLine(up)?.hasPrefix("Volume +8% vs last time") == true)
        XCTAssertNil(GymRecords.comparisonLine(GymRecords.Comparison(previousDate: day(1), volumePct: nil, setsNow: 1, setsBefore: 0)))
    }

    // MARK: Lift bests

    func testLiftBestsKeepFirstOnTiesAndCountSessions() {
        let history = [
            workout(3, sets: [set(100, 5)]),
            workout(1, sets: [set(100, 5), set(80, 12)]),
            workout(2, sets: [set(60, 5, type: "warmup")]),   // warm-ups only: not a session
        ]
        let b = GymRecords.liftBests(title: "Bench", templateId: "T1", in: history)
        XCTAssertEqual(b.sessions, 2)
        XCTAssertEqual(b.heaviest?.date, day(1))
        XCTAssertEqual(b.mostReps?.reps, 12)
        XCTAssertEqual(b.bestVolumeKg, 1460, accuracy: 0.001)
        XCTAssertEqual(b.bestVolumeDate, day(1))
        XCTAssertEqual(b.e1rmKg, max(WorkoutLogMath.e1rm(kg: 100, reps: 5), WorkoutLogMath.e1rm(kg: 80, reps: 12)), accuracy: 0.001)
    }

    // MARK: Chart ranges

    func testLiftChartRangeFilter() {
        let now = day(400)
        let dates = [day(1), day(200), day(350), day(390)]
        XCTAssertEqual(LiftChartRange.all.filter(dates, date: { $0 }, now: now).count, 4)
        XCTAssertEqual(LiftChartRange.year.filter(dates, date: { $0 }, now: now), [day(200), day(350), day(390)])
        XCTAssertEqual(LiftChartRange.quarter.filter(dates, date: { $0 }, now: now), [day(350), day(390)])
        XCTAssertEqual(LiftChartRange.month.filter(dates, date: { $0 }, now: now), [day(390)])
    }

    func testShortSpanAxis() {
        let p = { (d: Int) in LiftWeightSeries.Point(date: self.day(d), weight: 100, reps: 5, isPR: false) }
        XCTAssertTrue(LiftWeightSeries.shortSpan([p(1), p(30)]))
        XCTAssertFalse(LiftWeightSeries.shortSpan([p(1), p(100)]))
        XCTAssertFalse(LiftWeightSeries.shortSpan([]))
    }
}
