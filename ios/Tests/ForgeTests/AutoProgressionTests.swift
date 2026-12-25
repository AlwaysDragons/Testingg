import XCTest
@testable import Forge

/// Next-session targets (shared ProgressionRule): all reps hit = +5 lb upper / +10 lb lower, missed = same weight
/// + reps, 2 misses in a row at one weight = deload, 21+ days off = about 10% lighter.
final class AutoProgressionTests: XCTestCase {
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

    func testAllRepsHitAddsSmallestStepKg() {
        let s = AutoProgression.suggest(sessions: [session(1, kg: 60, reps: [10, 10, 10])], lbs: false)
        XCTAssertEqual(s?.decision, .addWeight)
        XCTAssertEqual(s?.weight, 62.5)
        XCTAssertEqual(s?.sets, 3)
        XCTAssertEqual(s?.reps, 10)
        XCTAssertEqual(s?.reason, "hit 3×10 last time → +2.5 kg")
    }

    func testAllRepsHitAddsFivePoundsUpperTenPoundsLegs() {
        let upper = AutoProgression.suggest(sessions: [session(1, kg: 225 * lb, reps: [5, 5, 5])], lbs: true)
        XCTAssertEqual(upper?.weight, 230)
        XCTAssertEqual(upper?.unit, "lb")
        let legs = AutoProgression.suggest(sessions: [session(1, kg: 225 * lb, reps: [5, 5, 5])], lbs: true, region: .lower)
        XCTAssertEqual(legs?.weight, 235)
    }

    func testMissedRepsKeepsWeightAndAddsReps() {
        let s = AutoProgression.suggest(sessions: [session(1, kg: 60, reps: [10, 10, 10]), session(3, kg: 62.5, reps: [10, 9, 8])], lbs: false)
        XCTAssertEqual(s?.decision, .addReps)
        XCTAssertEqual(s?.weight, 62.5)
        XCTAssertEqual(s?.reps, 10)
        XCTAssertEqual(s?.lastReps, [10, 9, 8])
    }

    func testPlannedRepsComeFromFirstSessionAtCurrentWeight() {
        // Started 62.5 at 10s, then hit 10, 10, 10 → add weight.
        let s = AutoProgression.suggest(sessions: [session(1, kg: 62.5, reps: [10, 9, 8]), session(3, kg: 62.5, reps: [10, 10, 10])], lbs: false)
        XCTAssertEqual(s?.decision, .addWeight)
        XCTAssertEqual(s?.weight, 65)
    }

    func testThreeMissedSessionsAtSameWeightDeloads() {
        let sessions = [session(1, kg: 100, reps: [8, 7, 6]), session(3, kg: 100, reps: [8, 7, 7]), session(5, kg: 100, reps: [8, 8, 6])]
        let s = AutoProgression.suggest(sessions: sessions, lbs: false)
        XCTAssertEqual(s?.decision, .deload)
        XCTAssertEqual(s?.weight, 90)   // 100 × 0.9
    }

    func testTwoMissesInARowAtSameWeightDeload() {
        let sessions = [session(1, kg: 100, reps: [8, 7, 6]), session(3, kg: 100, reps: [8, 7, 7])]
        let s = AutoProgression.suggest(sessions: sessions, lbs: false)
        XCTAssertEqual(s?.decision, .deload)
        XCTAssertEqual(s?.weight, 90)
    }

    func testOneMissAfterAWeightJumpHolds() {
        // Missed at 100 before, then moved to 102.5 and missed once: hold, not deload.
        let sessions = [session(1, kg: 100, reps: [8, 7, 6]), session(3, kg: 102.5, reps: [8, 7, 7])]
        XCTAssertEqual(AutoProgression.suggest(sessions: sessions, lbs: false)?.decision, .addReps)
    }

    func testDeloadRoundsDownToStep() {
        XCTAssertEqual(AutoProgression.deloadWeight(140, lbs: true), 125)   // 126 → 125
        XCTAssertEqual(AutoProgression.deloadWeight(5, lbs: true), 5)       // never below one step
        XCTAssertEqual(AutoProgression.deloadWeight(62.5, lbs: false), 55)  // 56.25 → 55
    }

    func testBodyweightAddsOneRep() {
        let s = AutoProgression.suggest(sessions: [session(1, kg: 0, reps: [12, 10, 9])], lbs: true)
        XCTAssertEqual(s?.decision, .bodyweightReps)
        XCTAssertNil(s?.weight)
        XCTAssertEqual(s?.reps, 10)
    }

    func testNoHistoryNoSuggestion() {
        XCTAssertNil(AutoProgression.suggest(sessions: [], lbs: true))
    }

    func testBackOffSetsIgnored() {
        let s = Progression.Session(date: day(1), sets: [.init(weightKg: 100, reps: 5), .init(weightKg: 100, reps: 5), .init(weightKg: 80, reps: 3)])
        let out = AutoProgression.suggest(sessions: [s], lbs: false)
        XCTAssertEqual(out?.decision, .addWeight)
        XCTAssertEqual(out?.sets, 2)
    }

    func testTweakApplied() {
        let s = AutoProgression.suggest(sessions: [session(1, kg: 60, reps: [10, 10])], lbs: false)!
        let a = AutoProgression.applied(s, .init(weightSteps: -1, reps: 2), lbs: false)
        XCTAssertEqual(a.weight, 60)
        XCTAssertEqual(a.reps, 12)
        XCTAssertEqual(AutoProgression.applied(s, .init(weightSteps: 0, reps: -20), lbs: false).reps, 1)
    }

    func testRoutineExercisesSkipMissingTemplateAndConvertToKg() {
        let s = AutoProgression.suggest(sessions: [session(1, kg: 135 * lb, reps: [8, 8])], lbs: true)!
        let items = [AutoProgression.Item(key: "t1", title: "Bench", templateId: "t1", suggestion: s),
                     AutoProgression.Item(key: "x", title: "Custom", templateId: nil, suggestion: s)]
        let out = AutoProgression.routineExercises(items, tweaks: [:], lbs: true)
        XCTAssertEqual(out.count, 1)
        let sets = out[0]["sets"] as? [[String: Any]]
        XCTAssertEqual(sets?.count, 2)
        XCTAssertEqual(sets?.first?["reps"] as? Int, 8)
        XCTAssertEqual(sets?.first?["weight_kg"] as? Double ?? 0, 63.5, accuracy: 0.01)   // 140 lb
    }

    func testMergeReplacesMatchingSetsAndKeepsOthers() {
        let existing: [[String: Any]] = [["exercise_template_id": "a", "notes": "keep", "sets": [["reps": 5]]],
                                         ["exercise_template_id": "b", "sets": [["reps": 6]]]]
        let new: [[String: Any]] = [["exercise_template_id": "a", "sets": [["reps": 8], ["reps": 8]]],
                                    ["exercise_template_id": "c", "sets": [["reps": 10]]]]
        let out = AutoProgression.merged(existing: existing, new: new)
        XCTAssertEqual(out.map { $0["exercise_template_id"] as? String }, ["a", "b", "c"])
        XCTAssertEqual((out[0]["sets"] as? [[String: Any]])?.count, 2)
        XCTAssertEqual(out[0]["notes"] as? String, "keep")
        XCTAssertEqual((out[1]["sets"] as? [[String: Any]])?.first?["reps"] as? Int, 6)
    }

    func testNextTitle() {
        XCTAssertEqual(AutoProgression.nextTitle("Push A "), "Push A (next)")
        XCTAssertEqual(AutoProgression.nextTitle(""), "Workout (next)")
    }
}
