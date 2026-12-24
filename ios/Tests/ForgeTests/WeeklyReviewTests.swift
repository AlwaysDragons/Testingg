import XCTest
@testable import Forge

/// The weekly review decodes old (flat) and new (per-area) server results.
final class WeeklyReviewTests: XCTestCase {
    private func decode(_ json: String) throws -> WeeklyReview {
        try JSONDecoder().decode(WeeklyReview.self, from: Data(json.utf8))
    }

    func testOldResultHasNoAreaGroups() throws {
        let r = try decode(#"{"summary":"Good week.","wins":["Gym: 3 of 4 workouts"],"misses":[],"focus":"Sleep earlier.","suggestions":[]}"#)
        XCTAssertNil(r.areas)
        XCTAssertTrue(r.areaGroups.isEmpty)
        XCTAssertEqual(r.wins, ["Gym: 3 of 4 workouts"])
    }

    func testAreasDecodeLenientlyAndSkipEmptyGroups() throws {
        let r = try decode(#"""
        {"summary":"s","wins":[],"misses":[],"focus":"","suggestions":[],
         "areas":[{"area":"Gym","wins":["3 of 4 workouts"],"misses":["Skipped legs"],"next":"Book Friday"},
                  {"area":"Lawn Bros","misses":["2 overdue jobs"]},
                  {"area":"Health","wins":[],"misses":[],"next":""}]}
        """#)
        XCTAssertEqual(r.areaGroups.map(\.area), ["Gym", "Lawn Bros"])
        XCTAssertEqual(r.areaGroups[1].wins, [])
        XCTAssertEqual(r.areaGroups[1].next, "")
        // Round-trips through the on-device archive.
        let again = try JSONDecoder().decode(WeeklyReview.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(again, r)
    }
}
