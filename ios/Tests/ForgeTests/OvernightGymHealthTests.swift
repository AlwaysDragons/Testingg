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
}
