import XCTest
@testable import Forge

/// Overdue vs This week vs Later (Phase 1 item 7).
final class DueBucketsTests: XCTestCase {
    func testBuckets() {
        let today = "2026-12-24"
        XCTAssertEqual(DueBuckets.bucket(day: "2026-11-20", today: today), .overdue)
        XCTAssertEqual(DueBuckets.bucket(day: "2026-12-23", today: today), .overdue)
        XCTAssertEqual(DueBuckets.bucket(day: "2026-12-24", today: today), .thisWeek)
        XCTAssertEqual(DueBuckets.bucket(day: "2026-12-30", today: today), .thisWeek)
        XCTAssertEqual(DueBuckets.bucket(day: "2026-12-31", today: today), .later)
        XCTAssertEqual(DueBuckets.bucket(day: "2027-01-05", today: today), .later)
    }

    func testNovemberTasksAreOverdueNotThisWeek() {
        let tasks = [
            LBSeasonTask(date: "2026-11-18", brand: "lb", title: "Flyers", detail: ""),
            LBSeasonTask(date: "2026-11-25", brand: "lb", title: "Test booking", detail: ""),
            LBSeasonTask(date: "2026-12-26", brand: "lb", title: "Holiday post", detail: ""),
            LBSeasonTask(date: "2027-01-08", brand: "lb", title: "Spring promo", detail: ""),
            LBSeasonTask(date: "2026-11-10", brand: "lb", title: "Done long ago", detail: ""),
        ]
        let g = DueBuckets.seasonGroups(tasks, done: ["2026-11-10Done long ago"], today: "2026-12-24")
        XCTAssertEqual(g.overdue.map(\.title), ["Flyers", "Test booking"])
        XCTAssertEqual(g.thisWeek.map(\.title), ["Holiday post"])
        XCTAssertEqual(g.later.map(\.title), ["Spring promo"])
    }

    func testDoneThisWeekStaysVisibleButDoneOverdueDoesNot() {
        let tasks = [LBSeasonTask(date: "2026-12-25", brand: "lb", title: "A", detail: ""),
                     LBSeasonTask(date: "2026-12-01", brand: "lb", title: "B", detail: "")]
        let g = DueBuckets.seasonGroups(tasks, done: ["2026-12-25A", "2026-12-01B"], today: "2026-12-24")
        XCTAssertEqual(g.thisWeek.map(\.title), ["A"])
        XCTAssertTrue(g.overdue.isEmpty)
    }
}
