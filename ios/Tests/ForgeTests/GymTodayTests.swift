import XCTest
@testable import Forge

/// Gym Today: the layoff gate, the one shared progression rule, the recommended workout (GymPlan),
/// "Not counted" workouts and the morning check-in feeding readiness. Pure logic, fake data only
/// (nothing is written to Hevy).
final class GymTodayTests: XCTestCase {
    private let lb = 1 / 2.20462   // 1 lb in kg
    private let now = Date(timeIntervalSince1970: 1_800_000_000)   // fixed, so gaps are exact
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = Locale(identifier: "en_US_POSIX")
        c.firstWeekday = 1
        return c
    }
    private func daysAgo(_ n: Int) -> Date { now.addingTimeInterval(-Double(n) * 86_400) }

    private func session(_ ago: Int, kg: Double, reps: [Int]) -> Progression.Session {
        .init(date: daysAgo(ago), sets: reps.map { .init(weightKg: kg, reps: $0) })
    }

    private func set(_ kg: Double, _ reps: Int) -> HevySet {
        HevySet(index: 0, type: "normal", weightKg: kg, reps: reps, distanceMeters: nil, durationSeconds: nil, rpe: nil)
    }

    private func workout(_ id: String, _ ago: Int, _ lifts: [(String, Double, [Int])]) -> HevyWorkout {
        HevyWorkout(id: id, title: id, description: nil, startTime: daysAgo(ago), endTime: daysAgo(ago), updatedAt: nil,
                    exercises: lifts.enumerated().map { i, l in
                        HevyExercise(index: i, title: l.0, notes: nil, exerciseTemplateId: nil, supersetId: nil,
                                     sets: l.2.map { set(l.1, $0) })
                    })
    }

    private let guess: (HevyExercise) -> MuscleGroup = { MuscleGroup.guess(fromTitle: $0.title) }

    // MARK: Layoff gate

    func testThirtySevenDayGapNeverIncreases() {
        // Every rep hit last time (would be +10 lb), but 37 days off: about 10% lighter instead.
        let t = Progression.target(sessions: [session(37, kg: 380 * lb, reps: [16, 16, 16])], region: .lower, lbs: true,
                                   now: now, calendar: cal, layoffLabel: "leg day")
        XCTAssertEqual(t?.decision, .layoff)
        XCTAssertEqual(t?.lastWeight, 380)
        XCTAssertEqual(t?.weight, 340)   // 342 → rounded down to 340
        XCTAssertLessThanOrEqual(t?.weight ?? .infinity, t?.lastWeight ?? 0)
        XCTAssertEqual(t?.reps, 16)
        XCTAssertEqual(t?.reason, "37 days since your last leg day, so this starts about 10% lighter.")
    }

    func testLayoffWinsOverEverythingAndIsSharedByBothEngines() {
        let sessions = [session(45, kg: 100, reps: [8, 8, 8]), session(40, kg: 100, reps: [8, 6, 5])]
        let a = Progression.target(sessions: sessions, region: .upper, lbs: false, now: now, calendar: cal)
        let b = AutoProgression.suggest(sessions: sessions, lbs: false, region: .upper, now: now, calendar: cal)
        XCTAssertEqual(a?.decision, .layoff)
        XCTAssertEqual(b?.decision, .layoff)
        XCTAssertEqual(a?.weight, 90)
        XCTAssertEqual(b?.weight, a?.weight)
        XCTAssertEqual(a?.reason, "40 days since you last did this lift, so this starts about 10% lighter.")
    }

    func testNormalGapFollowsRule() {
        let up = Progression.target(sessions: [session(3, kg: 380 * lb, reps: [16, 16])], region: .lower, lbs: true, now: now, calendar: cal)
        XCTAssertEqual(up?.decision, .increase)
        XCTAssertEqual(up?.weight, 390)
        // 20 days is still a normal gap; 21 starts lighter.
        XCTAssertEqual(Progression.target(sessions: [session(20, kg: 100, reps: [5, 5])], region: .upper, lbs: false, now: now, calendar: cal)?.weight, 102.5)
        XCTAssertEqual(Progression.target(sessions: [session(21, kg: 100, reps: [5, 5])], region: .upper, lbs: false, now: now, calendar: cal)?.weight, 90)
    }

    func testLighterNeverAboveLastWeight() {
        XCTAssertEqual(ProgressionRule.lighter(2.5, lbs: true), 2.5)
        XCTAssertEqual(ProgressionRule.lighter(380, lbs: true), 340)
        XCTAssertEqual(ProgressionRule.lighter(62.5, lbs: false), 55)
    }

    func testBodyweightAfterLayoffKeepsReps() {
        let s = AutoProgression.suggest(sessions: [session(30, kg: 0, reps: [12, 10])], lbs: true, now: now, calendar: cal)
        XCTAssertEqual(s?.decision, .layoff)
        XCTAssertEqual(s?.reps, 10)
    }

    // MARK: Unified rule

    func testTwoMissedSessionsAtSameWeightDeloadInBothEngines() {
        let sessions = [session(6, kg: 140 * lb, reps: [8, 7, 6]), session(3, kg: 140 * lb, reps: [8, 8, 6])]
        let a = Progression.target(sessions: sessions, region: .upper, lbs: true, now: now, calendar: cal)
        let b = AutoProgression.suggest(sessions: sessions, lbs: true, region: .upper, now: now, calendar: cal)
        XCTAssertEqual(a?.decision, .deload)
        XCTAssertEqual(b?.decision, .deload)
        XCTAssertEqual(a?.weight, 125)   // 126 → 125
        XCTAssertEqual(b?.weight, 125)
    }

    func testMissedOnceHoldsAndHitAddsByRegionInBothEngines() {
        let missed = [session(3, kg: 100, reps: [8, 8, 6])]
        XCTAssertEqual(Progression.target(sessions: missed, region: .upper, lbs: false, now: now, calendar: cal)?.decision, .hold)
        XCTAssertEqual(AutoProgression.suggest(sessions: missed, lbs: false, now: now, calendar: cal)?.weight, 100)
        let hit = [session(3, kg: 100, reps: [5, 5, 5])]
        XCTAssertEqual(Progression.target(sessions: hit, region: .lower, lbs: false, now: now, calendar: cal)?.weight, 105)
        XCTAssertEqual(AutoProgression.suggest(sessions: hit, lbs: false, region: .lower, now: now, calendar: cal)?.weight, 105)
    }

    // MARK: GymPlan

    private var history: [HevyWorkout] {
        [workout("Legs", 37, [("Squat (Barbell)", 380 * lb, [16, 16, 16]), ("Leg Press", 200, [12, 12])]),
         workout("Pull", 4, [("Lat Pulldown", 60, [10, 10])]),
         workout("Push", 2, [("Bench Press (Barbell)", 100, [8, 8])])]
    }

    func testPlanPicksTheSameSplitAsNextWorkout() {
        let rec = GymPlan.build(workouts: history, primary: guess, plan: [], lbs: true, now: now, calendar: cal)
        let next = NextWorkout.suggest(workouts: history, primary: guess, now: now, calendar: cal)
        XCTAssertEqual(next?.focus, .legs)
        XCTAssertEqual(rec?.title, next?.focus.display)
        XCTAssertEqual(rec?.startTitle, "Start legs")
        XCTAssertEqual(rec?.reason, "37 days since your last leg day, so this starts about 10% lighter.")
        XCTAssertEqual(rec?.exercises.map(\.title), ["Squat (Barbell)", "Leg Press"])
        let squat = rec?.exercises.first
        XCTAssertEqual(squat?.lastText, "380 × 16")
        XCTAssertEqual(squat?.sets, 3)
        XCTAssertEqual(squat.flatMap { GymPlan.plannedText($0, lbs: true) }, "340 × 16")
    }

    func testPlanNumbersMatchTheSharedRule() {
        let rec = GymPlan.build(workouts: history, primary: guess, plan: [], lbs: false, now: now, calendar: cal)
        let press = rec?.exercises.first { $0.title == "Leg Press" }
        let rule = Progression.target(sessions: Progression.sessions(title: "Leg Press", templateId: nil, in: history),
                                      region: .lower, lbs: false, now: now, calendar: cal)
        XCTAssertEqual(press?.plannedWeightKg, rule?.weight)   // kg: display == kg
        XCTAssertEqual(press?.plannedReps, rule?.reps)
    }

    func testContextLineCarriesWorkoutAndTargets() {
        let rec = GymPlan.build(workouts: history, primary: guess, plan: [], lbs: true, now: now, calendar: cal)!
        let line = GymPlan.contextLine(rec, lbs: true)
        XCTAssertTrue(line.hasPrefix("Next workout (same as the Gym page): Legs. 37 days since your last leg day"))
        XCTAssertTrue(line.contains("Squat (Barbell) 340 lb × 16 (3 sets)"))
    }

    func testNoHistoryNoPlan() {
        XCTAssertNil(GymPlan.build(workouts: [], primary: guess, plan: [], lbs: true, now: now, calendar: cal))
    }

    // MARK: Not counted

    func testUncountedAreFilteredFromSuggestionsAndWeeklyCount() {
        let all = history + [workout("Test", 0, [("Squat (Barbell)", 20, [1])])]
        // Counted: the test squat today would make legs "trained today".
        XCTAssertEqual(NextWorkout.suggest(workouts: all, primary: guess, now: now, calendar: cal)?.focus, .pull)
        let counted = UncountedWorkouts.filter(all, uncounted: ["Test"])
        XCTAssertEqual(counted.map(\.id), ["Legs", "Pull", "Push"])
        XCTAssertEqual(NextWorkout.suggest(workouts: counted, primary: guess, now: now, calendar: cal)?.focus, .legs)
        XCTAssertEqual(UncountedWorkouts.filter(all, uncounted: []).count, 4)

        let today = [workout("a", 0, [("Bench Press (Barbell)", 100, [5])]), workout("b", 0, [("Lat Pulldown", 50, [8])])]
        let r = MuscleResolver(templates: [:])
        XCTAssertEqual(Analyzer.analyze(today, resolver: r, now: now).workoutsThisWeek, 2)
        XCTAssertEqual(Analyzer.analyze(UncountedWorkouts.filter(today, uncounted: ["b"]), resolver: r, now: now).workoutsThisWeek, 1)
    }

    @MainActor
    func testUncountedStoreAddRemoveAndPersist() {
        let suite = "gymtoday.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let s = UncountedWorkouts(defaults: d)
        var changes = 0
        s.onChange = { changes += 1 }
        s.add(hevyId: "w1")
        s.add(hevyId: "w1")   // no-op
        XCTAssertTrue(s.contains("w1"))
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(UncountedWorkouts(defaults: d).ids, ["w1"])   // saved on the phone
        s.remove(hevyId: "w1")
        XCTAssertFalse(s.contains("w1"))
        XCTAssertEqual(UncountedWorkouts(defaults: d).ids, [])
    }

    func testCloudValueDecodes() {
        let v = JSONValue.object(["ids": .of(["a", "b"]), "updated_at": .number(5)])
        let out = UncountedWorkouts.decode(v)
        XCTAssertEqual(out.ids, ["a", "b"])
        XCTAssertEqual(out.updatedAt, 5)
    }

    // MARK: Morning check-in → readiness

    func testMorningEnergyWinsAndSorenessStaysLocal() {
        let local = RestDayReadiness.CheckIn(soreness: 3, energy: 5)
        XCTAssertEqual(RestDayReadiness.merged(local: local, morningEnergy: 2), .init(soreness: 3, energy: 2))
        XCTAssertEqual(RestDayReadiness.merged(local: nil, morningEnergy: 4), .init(soreness: nil, energy: 4))
        XCTAssertEqual(RestDayReadiness.merged(local: local, morningEnergy: nil), local)
        XCTAssertEqual(RestDayReadiness.merged(local: local, morningEnergy: 9), local)   // out of range: ignored
        XCTAssertNil(RestDayReadiness.merged(local: nil, morningEnergy: nil))
        let missing = RestDayReadiness.missingFields(.init(soreness: nil, energy: 4))
        XCTAssertTrue(missing.soreness)
        XCTAssertFalse(missing.energy)
    }

    func testLowEnergyMakesItLighterOrRestWithReason() {
        var i = RestDayReadiness.Inputs()
        i.sleepHours = 8
        i.setsLast48h = 0
        i.energy = 2
        let light = RestDayReadiness.score(i)!
        XCTAssertEqual(light.verdict, .trainLight)
        XCTAssertEqual(light.topReasons.first?.reason, "Low energy this morning (2 of 5)")
        i.energy = 1
        XCTAssertEqual(RestDayReadiness.score(i)?.verdict, .rest)
        i.energy = 5
        XCTAssertEqual(RestDayReadiness.score(i)?.verdict, .trainHard)
    }

    // MARK: Weekly goal card

    func testWeekChipsAndDaysLeft() {
        // 1_800_000_000 is Friday Jan 15, 2027 (UTC): week Sun Jan 10 – Sat Jan 16.
        let w = [workout("wed", 2, [("Squat (Barbell)", 100, [5])]), workout("lastFri", 7, [("Squat (Barbell)", 100, [5])])]
        let days = GymWeek.days(workouts: w, now: now, calendar: cal)
        XCTAssertEqual(days.map(\.letter), ["S", "M", "T", "W", "T", "F", "S"])
        XCTAssertEqual(days.filter(\.trained).map(\.index), [3])
        XCTAssertEqual(days.first { $0.isToday }?.index, 5)
        XCTAssertEqual(GymWeek.daysLeft(now: now, calendar: cal), 2)
        XCTAssertEqual(GymWeek.line(done: 0, goal: 4, daysLeft: 2), "0 of 4 this week · 2 days left")
        XCTAssertEqual(GymWeek.line(done: 3, goal: 4, daysLeft: 1), "3 of 4 this week · last day")
    }
}
