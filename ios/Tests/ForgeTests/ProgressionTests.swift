import XCTest
@testable import Forge

/// Progressive overload rule: all reps hit = add weight, missed = hold, missed twice = drop 10% (pure logic).
final class ProgressionTests: XCTestCase {
    private let lb = 1 / 2.20462   // 1 lb in kg
    /// Day n, counted from 10 days before today (UTC midnights), so sessions are recent: the layoff gate
    /// (21+ days → lighter) only applies where a test asks for it.
    private func day(_ n: Int) -> Date {
        let today = (Date().timeIntervalSince1970 / 86_400).rounded(.down) * 86_400
        return Date(timeIntervalSince1970: today + Double(n - 10) * 86_400)
    }

    private func session(_ d: Int, kg: Double, reps: [Int]) -> Progression.Session {
        .init(date: day(d), sets: reps.map { .init(weightKg: kg, reps: $0) })
    }

    // MARK: All hit

    func testAllRepsHitAddsFivePoundsUpperBody() {
        let t = Progression.target(sessions: [session(1, kg: 135 * lb, reps: [8, 8, 8])], region: .upper, lbs: true)
        XCTAssertEqual(t?.decision, .increase)
        XCTAssertEqual(t?.lastWeight, 135)
        XCTAssertEqual(t?.weight, 140)
        XCTAssertEqual(t?.unit, "lb")
        XCTAssertEqual(t?.reps, 8)
    }

    func testAllRepsHitAddsTenPoundsLowerBody() {
        let t = Progression.target(sessions: [session(1, kg: 225 * lb, reps: [5, 5, 5])], region: .lower, lbs: true)
        XCTAssertEqual(t?.weight, 235)
    }

    func testBackOffSetsAreIgnored() {
        let s = Progression.Session(date: day(1), sets: [.init(weightKg: 100, reps: 5), .init(weightKg: 100, reps: 5), .init(weightKg: 80, reps: 3)])
        XCTAssertEqual(Progression.hitAllReps(s), true)
    }

    func testKnownRepTargetIsUsed() {
        let s = Progression.Session(date: day(1), sets: [.init(weightKg: 60, reps: 8, targetReps: 10), .init(weightKg: 60, reps: 8, targetReps: 10)])
        XCTAssertEqual(Progression.hitAllReps(s), false)
    }

    // MARK: Missed

    func testMissedOnceHolds() {
        let t = Progression.target(sessions: [session(1, kg: 135 * lb, reps: [8, 8, 8]), session(2, kg: 140 * lb, reps: [8, 8, 6])],
                                   region: .upper, lbs: true)
        XCTAssertEqual(t?.decision, .hold)
        XCTAssertEqual(t?.weight, 140)
        XCTAssertEqual(t?.lastReps, [8, 8, 6])
    }

    func testMissedTwiceInARowDropsTenPercentRoundedToFive() {
        // 140 × 0.9 = 126 → 125 lb
        let t = Progression.target(sessions: [session(2, kg: 140 * lb, reps: [8, 7, 6]), session(3, kg: 140 * lb, reps: [8, 8, 6])],
                                   region: .upper, lbs: true)
        XCTAssertEqual(t?.decision, .deload)
        XCTAssertEqual(t?.weight, 125)
    }

    func testOrderOfSessionsDoesNotMatter() {
        let a = session(1, kg: 100 * lb, reps: [5, 4]), b = session(2, kg: 100 * lb, reps: [5, 5])
        XCTAssertEqual(Progression.target(sessions: [b, a], region: .upper, lbs: true)?.decision, .increase)
    }

    // MARK: Units and rounding

    func testKgStorageConvertsToPounds() {
        // Hevy stores 61.235 kg for a 135 lb entry; it must read back as 135, not 134.998.
        let t = Progression.target(sessions: [session(1, kg: 61.235, reps: [10, 10])], region: .upper, lbs: true)
        XCTAssertEqual(t?.lastWeight, 135)
        XCTAssertEqual(t?.weight, 140)
    }

    func testMetricStepsWhenImperialIsOff() {
        let up = Progression.target(sessions: [session(1, kg: 60, reps: [8, 8])], region: .upper, lbs: false)
        XCTAssertEqual(up?.weight, 62.5)
        XCTAssertEqual(up?.unit, "kg")
        let low = Progression.target(sessions: [session(1, kg: 100, reps: [5, 5])], region: .lower, lbs: false)
        XCTAssertEqual(low?.weight, 105)
    }

    func testDeloadRounding() {
        XCTAssertEqual(Progression.nextWeight(from: 185, decision: .deload, region: .lower, lbs: true), 165)   // 166.5 → 165
        XCTAssertEqual(Progression.nextWeight(from: 95, decision: .deload, region: .upper, lbs: true), 85)     // 85.5 → 85
        XCTAssertEqual(Progression.nextWeight(from: 100, decision: .deload, region: .upper, lbs: false), 90)
        XCTAssertEqual(Progression.nextWeight(from: 5, decision: .deload, region: .upper, lbs: true), 5)       // never below one step
        XCTAssertEqual(Progression.format(137.5), "137.5")
        XCTAssertEqual(Progression.format(140), "140")
        // kg weights are cleaned to 0.25 kg: a quarter must not be shown rounded to one decimal.
        XCTAssertEqual(Progression.format(61.25), "61.25")
        XCTAssertEqual(Progression.format(62.75), "62.75")
        XCTAssertEqual(Progression.format(60.5), "60.5")
    }

    // MARK: No data

    func testBodyweightOnlyHasNoTarget() {
        XCTAssertNil(Progression.target(sessions: [session(1, kg: 0, reps: [12, 12])], region: .upper, lbs: true))
        XCTAssertNil(Progression.target(sessions: [], region: .upper, lbs: true))
    }

    // MARK: Classification and Hevy sessions

    func testRegionClassification() {
        XCTAssertEqual(Progression.region(title: "Squat (Barbell)", group: .quadriceps), .lower)
        XCTAssertEqual(Progression.region(title: "Deadlift (Barbell)", group: .lowerBack), .lower)
        XCTAssertEqual(Progression.region(title: "Bench Press (Barbell)", group: .chest), .upper)
        XCTAssertEqual(Progression.region(title: "Lat Pulldown", group: .lats), .upper)
    }

    func testSessionsFromHevySkipWarmupsAndMatchTitle() {
        let w = HevyWorkout(id: "1", title: "Push", description: nil, startTime: day(5), endTime: day(5), updatedAt: nil, exercises: [
            HevyExercise(index: 0, title: "Bench Press (Barbell)", notes: nil, exerciseTemplateId: nil, supersetId: nil, sets: [
                HevySet(index: 0, type: "warmup", weightKg: 40, reps: 10, distanceMeters: nil, durationSeconds: nil, rpe: nil),
                HevySet(index: 1, type: "normal", weightKg: 80, reps: 6, distanceMeters: nil, durationSeconds: nil, rpe: nil)
            ])
        ])
        let s = Progression.sessions(title: "bench press (barbell)", templateId: nil, in: [w])
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s.first?.sets, [.init(weightKg: 80, reps: 6)])
    }

    // MARK: Next workout plan

    private func workout(_ id: String, _ d: Int, _ titles: [String]) -> HevyWorkout {
        HevyWorkout(id: id, title: id, description: nil, startTime: day(d), endTime: day(d), updatedAt: nil,
                    exercises: titles.enumerated().map { i, t in
                        HevyExercise(index: i, title: t, notes: nil, exerciseTemplateId: nil, supersetId: nil,
                                     sets: [HevySet(index: 0, type: "normal", weightKg: 50, reps: 8, distanceMeters: nil, durationSeconds: nil, rpe: nil)])
                    })
    }

    func testPlanUsesMostRecentSessionOfThatSplit() {
        let old = workout("push1", 1, ["Bench Press (Barbell)"])
        let new = workout("push2", 8, ["Incline Bench Press (Dumbbell)", "Bench Press (Barbell)"])
        let legs = workout("legs", 9, ["Squat (Barbell)"])
        let plan = WorkoutTargets.plan(focus: .push, subtitle: "Today", workouts: [old, new, legs],
                                    category: { $0.id == "legs" ? .legs : .push }, primary: { MuscleGroup.guess(fromTitle: $0.title) })
        XCTAssertEqual(plan?.title, "Push day")
        XCTAssertEqual(plan?.exercises.map(\.title), ["Incline Bench Press (Dumbbell)", "Bench Press (Barbell)"])
        XCTAssertNil(WorkoutTargets.plan(focus: .pull, subtitle: nil, workouts: [old], category: { _ in .push }, primary: { _ in .chest }))
    }

    func testNextPlannedDaySkipsRestAndDoneDays() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = day(10).addingTimeInterval(3600)
        let plan = [
            DayPlan(date: day(10), isTraining: true, focus: .push, completedTitle: "Push", items: [], notes: []),
            DayPlan(date: day(11), isTraining: false, focus: nil, completedTitle: nil, items: [], notes: []),
            DayPlan(date: day(12), isTraining: true, focus: .legs, completedTitle: nil, items: [], notes: [])
        ]
        let next = WorkoutTargets.nextPlannedDay(plan, now: now, calendar: cal)
        XCTAssertEqual(next?.focus, .legs)
    }

    // MARK: Lift chart PRs

    func testWeightPRsAreHeavierThanEveryEarlierTopSet() {
        func pt(_ d: Int, _ kg: Double) -> LiftPoint {
            LiftPoint(date: day(d), e1rm: kg, topSet: HevySet(index: 0, type: "normal", weightKg: kg, reps: 5, distanceMeters: nil, durationSeconds: nil, rpe: nil))
        }
        let s = LiftWeightSeries.points([pt(3, 105), pt(1, 100), pt(2, 100), pt(4, 0), pt(5, 102.5)], lbs: false)
        XCTAssertEqual(s.map(\.weight), [100, 100, 105, 102.5])   // unweighted session dropped
        XCTAssertEqual(s.map(\.isPR), [false, false, true, false])
    }
}
