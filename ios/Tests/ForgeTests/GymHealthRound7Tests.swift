import XCTest
@testable import Forge

/// Round 7, gym & health journeys: the Snap food "Logged" line, the workout mini-bar's VoiceOver text and the
/// pending-workout rule Retry relies on. Pure; nothing is sent to Hevy or Supabase.
final class GymHealthRound7Tests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func plan(calories: Double?, protein: Double?, name: String = "Chicken bowl") -> FoodPhotoLog.Plan {
        var metrics: [RecentMeals.Entry] = []
        if let protein { metrics.append(RecentMeals.Entry(name: "protein_g", value: protein, unit: "g")) }
        if let calories { metrics.append(RecentMeals.Entry(name: "calories", value: calories, unit: "kcal")) }
        return FoodPhotoLog.Plan(metrics: metrics, note: name, data: .emptyObject)
    }

    private func targets(kcal: Double, protein: Double) -> [Nutrition.Target] {
        [Nutrition.Target(metric: "water_ml", label: "Water", unit: "ml", goal: 2500, today: 1000),
         Nutrition.Target(metric: "protein_g", label: "Protein", unit: "g", goal: 140, today: protein),
         Nutrition.Target(metric: "calories", label: "Calories", unit: "kcal", goal: 2400, today: kcal)]
    }

    // MARK: Snap food → Logged

    func testLoggedTitleNamesTheMealAndItsNumbers() {
        XCTAssertEqual(MealLoggedSummary.title(plan(calories: 520, protein: 42)), "Chicken bowl · 520 kcal · 42 g protein")
        XCTAssertEqual(MealLoggedSummary.title(plan(calories: nil, protein: nil, name: "Coffee")), "Coffee")
    }

    func testTodayAddsTheMealToWhatWasLoggedBefore() {
        let line = MealLoggedSummary.today(before: targets(kcal: 1420, protein: 85), plan: plan(calories: 520, protein: 42))
        XCTAssertEqual(line, "Today: 1,940 of 2,400 kcal · 127 of 140 g protein")
    }

    func testTodayOnlyShowsWhatTheMealAddedTo() {
        let line = MealLoggedSummary.today(before: targets(kcal: 0, protein: 85), plan: plan(calories: nil, protein: 30))
        XCTAssertEqual(line, "Today: 115 of 140 g protein")
        XCTAssertNil(MealLoggedSummary.today(before: targets(kcal: 900, protein: 85), plan: plan(calories: nil, protein: nil)))
    }

    func testTodayWithoutTargetsStillAddsUp() {
        // The Nutrition area couldn't be read before the write: the meal's own numbers, no invented goal.
        XCTAssertEqual(MealLoggedSummary.today(before: [], plan: plan(calories: 520, protein: nil)), "Today: 520 kcal")
    }

    // MARK: Mini-bar

    func testMiniBarSpeaksTitleSetsAndRest() {
        XCTAssertEqual(WorkoutMiniBarText.spoken(title: "Legs", sets: 1, restEndsAt: nil, now: t0), "Legs, 1 set logged")
        XCTAssertEqual(WorkoutMiniBarText.spoken(title: "Legs", sets: 4, restEndsAt: t0.addingTimeInterval(45), now: t0),
                       "Legs, 4 sets logged, rest 45 s left")
        XCTAssertEqual(WorkoutMiniBarText.spoken(title: "Legs", sets: 4, restEndsAt: t0.addingTimeInterval(90.2), now: t0),
                       "Legs, 4 sets logged, rest 1 min 31 s left")
        // A rest that already ended isn't read out.
        XCTAssertEqual(WorkoutMiniBarText.spoken(title: "Legs", sets: 4, restEndsAt: t0.addingTimeInterval(-5), now: t0),
                       "Legs, 4 sets logged")
    }

    // MARK: Retry

    func testAWorkoutOffThePendingListCountsAsSaved() {
        let w = LoggedWorkout(startedAt: t0, lbs: true)
        let item = PendingHevyWorkout(workout: w, title: "Legs", description: "", endedAt: t0.addingTimeInterval(3600), lastError: nil)
        XCTAssertFalse(WorkoutFinishMath.isSaved(w.id, pending: [item]))
        XCTAssertTrue(WorkoutFinishMath.isSaved(w.id, pending: []))
        XCTAssertTrue(WorkoutFinishMath.isSaved(UUID(), pending: [item]))
    }
}
