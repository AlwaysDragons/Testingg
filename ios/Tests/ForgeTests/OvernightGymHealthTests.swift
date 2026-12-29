import XCTest
@testable import Forge

/// Overnight gym & health fixes: PR rounding, sleep nights across midnight, chart and finish edge cases.
final class OvernightGymHealthTests: XCTestCase {
    private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: Double(n) * 86_400) }

    private func hevySet(_ kg: Double?, _ reps: Int?, type: String = "normal") -> HevySet {
        HevySet(index: 0, type: type, weightKg: kg, reps: reps, distanceMeters: nil, durationSeconds: nil, rpe: nil)
    }

    private func hevyWorkout(_ d: Int, sets: [HevySet]) -> HevyWorkout {
        HevyWorkout(id: "w\(d)", title: "Push", description: nil, startTime: day(d), endTime: day(d), updatedAt: nil, exercises: [
            HevyExercise(index: 0, title: "Bench Press (Barbell)", notes: nil, exerciseTemplateId: "T1", supersetId: nil, sets: sets),
        ])
    }

    // MARK: PRs

    func testRelogging225LbIsNotARecord() {
        // Hevy keeps 225 lb as 102.0583 kg; typed again in lb it becomes 102.06 kg.
        let history = [hevyWorkout(1, sets: [hevySet(225 / WorkoutLogMath.kgToLb, 5)])]
        let w = LoggedWorkout(startedAt: day(10), lbs: true, exercises: [
            LoggedExercise(templateId: "T1", title: "Bench", sets: [LoggedSet(weightText: "225", repsText: "5", done: true)]),
        ])
        XCTAssertTrue(WorkoutLogMath.prs(w, history: history).isEmpty)
    }

    func testSmallRealIncreaseIsStillARecord() {
        let history = [hevyWorkout(1, sets: [hevySet(225 / WorkoutLogMath.kgToLb, 5)])]
        let w = LoggedWorkout(startedAt: day(10), lbs: true, exercises: [
            LoggedExercise(templateId: "T1", title: "Bench", sets: [LoggedSet(weightText: "227.5", repsText: "5", done: true)]),
        ])
        XCTAssertEqual(Set(WorkoutLogMath.prs(w, history: history).map(\.kind)), Set<WorkoutLogMath.PRKind>([.heaviest, .e1rm]))
    }

    // MARK: Sleep nights

    private var ny: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        ny.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testSegmentEndingBeforeMidnightBelongsToTheNextMorning() {
        XCTAssertEqual(SleepNight.wakeDay(end: at(2026, 12, 23, 23, 50), calendar: ny), at(2026, 12, 24))
        XCTAssertEqual(SleepNight.wakeDay(end: at(2026, 12, 24, 7), calendar: ny), at(2026, 12, 24))
        XCTAssertEqual(SleepNight.wakeDay(end: at(2026, 12, 24, 15), calendar: ny), at(2026, 12, 24))   // afternoon nap
    }

    func testInBedNightSplitAtMidnightCountsAsOneNight() {
        let samples = [
            SleepInBed.Sample(start: at(2026, 12, 23, 22), end: at(2026, 12, 23, 23, 45), kind: .inBed, source: "phone"),
            SleepInBed.Sample(start: at(2026, 12, 24, 0, 15), end: at(2026, 12, 24, 6, 30), kind: .inBed, source: "phone"),
        ]
        let nights = SleepInBed.fallbackNights(samples, calendar: ny)
        XCTAssertEqual(nights.count, 1)
        XCTAssertEqual(nights.first?.date, at(2026, 12, 24))
        XCTAssertEqual(nights.first?.value ?? 0, 8, accuracy: 0.001)
    }

    func testDSTNightCountsRealHours() {
        // Clocks jump 2 am → 3 am on March 8, 2026: 11 pm to 7 am is 7 hours asleep.
        let s = [SleepInBed.Sample(start: at(2026, 3, 7, 23), end: at(2026, 3, 8, 7), kind: .inBed, source: "phone")]
        let nights = SleepInBed.fallbackNights(s, calendar: ny)
        XCTAssertEqual(nights.first?.date, at(2026, 3, 8))
        XCTAssertEqual(nights.first?.value ?? 0, 7, accuracy: 0.001)
    }

    // MARK: Lift chart

    func testLiftSeriesNearestAndSinglePoint() {
        let lift = [LiftPoint(date: day(1), e1rm: 0, topSet: hevySet(100, 5)), LiftPoint(date: day(5), e1rm: 0, topSet: hevySet(105, 5))]
        let pts = LiftWeightSeries.points(lift, lbs: false)
        XCTAssertEqual(LiftWeightSeries.nearest(pts, to: day(4))?.date, day(5))
        XCTAssertEqual(LiftWeightSeries.nearest(pts, to: day(2))?.date, day(1))
        XCTAssertNil(LiftWeightSeries.nearest([], to: day(2)))
        XCTAssertEqual(LiftWeightSeries.points(Array(lift.prefix(1)), lbs: false).map(\.isPR), [false])
    }
}
