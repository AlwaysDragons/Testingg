import XCTest
@testable import Forge

/// Physique goal math: daily merge, weekly averages, rate, needed rate, projection and status.
final class PhysiqueMathTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()
    private let base = Date(timeIntervalSince1970: 1_767_571_200)   // Mon Jan 5 2026 00:00 UTC
    private func day(_ n: Double) -> Date { base.addingTimeInterval(n * 86_400) }
    private func w(_ d: Double, _ kg: Double) -> PhysiqueMath.WeighIn { .init(date: day(d), kg: kg) }

    func testMergeKeepsLatestReadingPerDay() {
        let out = PhysiqueMath.merge([[w(0.3, 80), w(1, 79)], [w(0.6, 81)]], calendar: cal)
        XCTAssertEqual(out.map(\.kg), [81, 79])
    }

    func testKgConversion() {
        XCTAssertEqual(PhysiqueMath.kg(80, unit: nil), 80)
        XCTAssertEqual(PhysiqueMath.kg(176.37, unit: "lb") ?? 0, 80, accuracy: 0.01)
        XCTAssertNil(PhysiqueMath.kg(30, unit: "in"))
    }

    func testWeeklyAverages() {
        let weeks = PhysiqueMath.weeklyAverages([w(0, 80), w(2, 82), w(7, 79)], calendar: cal)
        XCTAssertEqual(weeks.map(\.kg), [81, 79])
        XCTAssertEqual(weeks.map(\.count), [2, 1])
    }

    func testRateIsSlopePerWeek() {
        // Losing 0.5 kg a week, every day for 4 weeks.
        let pts = (0...28).map { w(Double($0), 90 - 0.5 * Double($0) / 7) }
        XCTAssertEqual(PhysiqueMath.ratePerWeek(pts) ?? 0, -0.5, accuracy: 0.001)
    }

    func testRateNeedsAWeekAndThreeReadings() {
        XCTAssertNil(PhysiqueMath.ratePerWeek([w(0, 80), w(10, 79)]))
        XCTAssertNil(PhysiqueMath.ratePerWeek([w(0, 80), w(2, 79), w(4, 78)]))
    }

    func testCurrentIsSevenDayAverage() {
        XCTAssertEqual(PhysiqueMath.current([w(0, 90), w(10, 80), w(12, 82)]), 81)
    }

    func testNeededRateAndProjection() {
        let needed = PhysiqueMath.neededPerWeek(current: 80, target: 75, by: day(70), now: day(0))
        XCTAssertEqual(needed ?? 0, -0.5, accuracy: 0.0001)
        XCTAssertNil(PhysiqueMath.neededPerWeek(current: 80, target: 75, by: day(-1), now: day(0)))
        let projected = PhysiqueMath.projectedDate(current: 80, target: 75, rate: -1, now: day(0))
        XCTAssertEqual(projected, day(35))
        XCTAssertNil(PhysiqueMath.projectedDate(current: 80, target: 75, rate: 0.5, now: day(0)))   // wrong direction
    }

    func testStatus() {
        let pts = (0...28).map { w(Double($0), 90 - 0.5 * Double($0) / 7) }   // ends ~88, −0.5/wk
        let now = day(28)
        // Ahead: target 2 kg away (~4 weeks) with a year left.
        XCTAssertEqual(PhysiqueMath.progress(points: pts, target: 86, by: day(400), now: now)?.status, .ahead)
        // Behind: 10 kg in 4 weeks.
        XCTAssertEqual(PhysiqueMath.progress(points: pts, target: 78, by: day(56), now: now)?.status, .behind)
        // Wrong direction.
        XCTAssertEqual(PhysiqueMath.progress(points: pts, target: 95, by: day(400), now: now)?.status, .behind)
        // Reached.
        XCTAssertEqual(PhysiqueMath.progress(points: pts, target: 88.5, by: day(400), now: now)?.status, .reached)
        // Not enough data.
        XCTAssertEqual(PhysiqueMath.progress(points: [w(0, 80)], target: 75, by: day(100), now: day(0))?.status, .notEnoughData)
        XCTAssertNil(PhysiqueMath.progress(points: [], target: 75, by: day(100)))
    }

    func testWeighInDue() {
        XCTAssertTrue(PhysiqueMath.weighInDue(last: nil, now: day(0), calendar: cal))
        XCTAssertFalse(PhysiqueMath.weighInDue(last: day(0), now: day(6), calendar: cal))
        XCTAssertTrue(PhysiqueMath.weighInDue(last: day(0), now: day(7), calendar: cal))
    }

    func testBMI() {
        XCTAssertEqual(PhysiqueMath.bmi(kg: 80, heightCm: 180) ?? 0, 24.69, accuracy: 0.01)
        XCTAssertNil(PhysiqueMath.bmi(kg: 80, heightCm: nil))
    }

    func testGoalDefaultDateIsEndOf2026() {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: PhysiqueGoal.defaultTargetDate)
        XCTAssertEqual([c.year, c.month, c.day], [2026, 12, 31])
    }
}
