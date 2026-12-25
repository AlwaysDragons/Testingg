import XCTest
@testable import Forge

final class LiveActivityFormatTests: XCTestCase {
    func testSetsLabel() {
        XCTAssertEqual(LiveActivityFormat.setsLabel(done: 3, total: 12), "3/12 sets")
        XCTAssertEqual(LiveActivityFormat.setsLabel(done: 15, total: 12), "12/12 sets")
        XCTAssertEqual(LiveActivityFormat.setsLabel(done: -1, total: 4), "0/4 sets")
        XCTAssertEqual(LiveActivityFormat.setsLabel(done: 0, total: 0), "No sets")
        XCTAssertEqual(LiveActivityFormat.setsLabel(done: 2, total: 0), "2 sets")
    }

    func testSetsProgress() {
        XCTAssertEqual(LiveActivityFormat.setsProgress(done: 3, total: 12), 0.25, accuracy: 0.0001)
        XCTAssertEqual(LiveActivityFormat.setsProgress(done: 20, total: 12), 1)
        XCTAssertEqual(LiveActivityFormat.setsProgress(done: -2, total: 12), 0)
        XCTAssertEqual(LiveActivityFormat.setsProgress(done: 3, total: 0), 0)
    }

    func testRest() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(LiveActivityFormat.isResting(restEndsAt: nil, now: now))
        XCTAssertTrue(LiveActivityFormat.isResting(restEndsAt: now.addingTimeInterval(90), now: now))
        XCTAssertFalse(LiveActivityFormat.isResting(restEndsAt: now.addingTimeInterval(-1), now: now))
        XCTAssertEqual(LiveActivityFormat.restRemaining(restEndsAt: now.addingTimeInterval(90), now: now), 90)
        XCTAssertEqual(LiveActivityFormat.restRemaining(restEndsAt: now.addingTimeInterval(-5), now: now), 0)
        XCTAssertEqual(LiveActivityFormat.restRemaining(restEndsAt: nil, now: now), 0)
    }

    func testCountdownRangeNeverReverses() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let past = LiveActivityFormat.countdownRange(to: now.addingTimeInterval(-30), now: now)
        XCTAssertEqual(past.lowerBound, now)
        XCTAssertEqual(past.upperBound, now)
        let future = LiveActivityFormat.countdownRange(to: now.addingTimeInterval(60), now: now)
        XCTAssertEqual(future.upperBound, now.addingTimeInterval(60))
    }

    func testExerciseLine() {
        XCTAssertEqual(LiveActivityFormat.exerciseLine("  Bench Press "), "Bench Press")
        XCTAssertEqual(LiveActivityFormat.exerciseLine(nil), "Workout in progress")
        XCTAssertEqual(LiveActivityFormat.exerciseLine("   "), "Workout in progress")
    }

    func testJobPrice() {
        XCTAssertNil(LiveActivityFormat.jobPrice(nil))
        XCTAssertNil(LiveActivityFormat.jobPrice(0))
        XCTAssertNil(LiveActivityFormat.jobPrice(-10))
        XCTAssertNil(LiveActivityFormat.jobPrice(.nan))
        XCTAssertEqual(LiveActivityFormat.jobPrice(45), 45)
    }
}
