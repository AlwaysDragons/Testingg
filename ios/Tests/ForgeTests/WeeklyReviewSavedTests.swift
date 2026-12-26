import XCTest
@testable import Forge

/// Saved weekly reviews: week labels, the per-week upsert key and the past-weeks list.
final class WeeklyReviewSavedTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12))! }
    private let review = WeeklyReview(summary: "Good week.", wins: ["Gym: 3 of 4 workouts"], misses: [], focus: "Sleep earlier.", suggestions: [])

    func testWeekLabels() {
        XCTAssertEqual(WeeklyReviewSaved.weekLabel("2026-12-21", now: now, calendar: cal), "Dec 21 – 27")
        XCTAssertEqual(WeeklyReviewSaved.weekLabel("2026-11-30", now: now, calendar: cal), "Nov 30 – Dec 6")
        XCTAssertEqual(WeeklyReviewSaved.weekLabel("2025-12-29", now: now, calendar: cal), "Dec 29 – Jan 4")
        XCTAssertEqual(WeeklyReviewSaved.weekLabel("2025-12-22", now: now, calendar: cal), "Dec 22 – 28, 2025")
        XCTAssertEqual(WeeklyReviewSaved.title(week: "2026-12-21", now: now, calendar: cal), "Weekly review · Dec 21 – 27")
    }

    func testUpsertKeyIsTheWeek() {
        let old = SavedWeeklyReview(itemId: UUID(), weekStart: "2026-12-14", review: review, generatedAt: Date(timeIntervalSince1970: 100), edited: false)
        var newer = old
        newer.itemId = UUID()
        newer.generatedAt = Date(timeIntervalSince1970: 200)
        let other = SavedWeeklyReview(itemId: UUID(), weekStart: "2026-12-07", review: review, generatedAt: nil, edited: true)
        let map = WeeklyReviewSaved.byWeek([old, newer, other])
        XCTAssertEqual(map.count, 2)
        XCTAssertEqual(map["2026-12-14"]?.itemId, newer.itemId)
        XCTAssertEqual(WeeklyReviewSaved.upsertId(week: "2026-12-14", in: map), newer.itemId)
        XCTAssertNil(WeeklyReviewSaved.upsertId(week: "2026-11-30", in: map))
    }

    func testDataRoundTrip() {
        let r = SavedWeeklyReview(itemId: nil, weekStart: "2026-12-14", review: review, generatedAt: nil, edited: true)
        let id = UUID()
        let back = WeeklyReviewSaved.decode(itemId: id, data: WeeklyReviewSaved.data(r))
        XCTAssertEqual(back?.review, review)
        XCTAssertEqual(back?.weekStart, "2026-12-14")
        XCTAssertEqual(back?.edited, true)
        XCTAssertEqual(back?.itemId, id)
        // Other items' data isn't read as a review.
        XCTAssertNil(WeeklyReviewSaved.decode(itemId: id, data: .object(["kind": .string("order")])))
    }

    func testPastWeeksNewestFirstWithoutThisWeek() {
        let weeks = WeeklyReviewSaved.pastWeeks(saved: ["2026-10-05", "2026-12-14", "2026-12-21"], currentWeek: "2026-12-21", recent: 2, calendar: cal)
        XCTAssertEqual(weeks, ["2026-12-14", "2026-12-07", "2026-10-05"])
        XCTAssertEqual(WeeklyReviewSaved.pastWeeks(saved: [], currentWeek: "2026-01-05", recent: 1, calendar: cal), ["2025-12-29"])
    }
}
