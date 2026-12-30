import XCTest
@testable import Forge

/// Area → Charts: the All range, "vs previous" windows, weekly bars for long ranges, low/high.
final class AreaChartRangeTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 1
        return c
    }
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    private func metric(_ name: String, _ value: Double, _ at: Date) -> Metric {
        Metric(id: UUID(), areaId: UUID(), name: name, value: value, unit: nil, recordedAt: at, data: .emptyObject, source: "test")
    }

    func testAllStartsAtFirstReading() {
        let now = day(2026, 12, 30)
        XCTAssertEqual(ChartRange.all.start(now: now, calendar: cal, earliest: day(2024, 3, 5, 18)), day(2024, 3, 5, 0))
        XCTAssertEqual(ChartRange.all.start(now: now, calendar: cal, earliest: nil), day(2025, 12, 31, 0), "a year back with no data")
        XCTAssertEqual(ChartRange.all.start(now: now, calendar: cal, earliest: day(2027, 1, 1)), day(2026, 12, 30, 0), "never after today")
        XCTAssertNil(ChartRange.all.days)
        XCTAssertNil(ChartRange.all.previous(now: now, calendar: cal))
        XCTAssertEqual(ChartRange(rawValue: "30D"), .month, "the saved choice still reads back")
    }

    func testFixedRangesUnchanged() {
        let now = day(2026, 12, 30)
        XCTAssertEqual(ChartRange.week.start(now: now, calendar: cal), day(2026, 12, 24, 0))
        XCTAssertEqual(ChartRange.month.start(now: now, calendar: cal), day(2026, 12, 1, 0))
    }

    func testPreviousWindowIsSameLengthJustBefore() {
        let w = ChartRange.week.previous(now: day(2026, 12, 30), calendar: cal)!
        XCTAssertEqual(w.start, day(2026, 12, 17, 0))
        XCTAssertEqual(w.end, day(2026, 12, 24, 0))
    }

    func testChangeVsPrevious() {
        let now = day(2026, 12, 30)
        let ms = [metric("bodyweight", 80, day(2026, 12, 18)), metric("bodyweight", 82, day(2026, 12, 20)),
                  metric("bodyweight", 79, day(2026, 12, 26)), metric("bodyweight", 79.5, day(2026, 12, 29))]
        let r = ChartRange.week
        let cur = ChartSeries.points(ms, name: "bodyweight", since: r.start(now: now, calendar: cal), calendar: cal)
        let w = r.previous(now: now, calendar: cal)!
        let prev = ChartSeries.points(ms, name: "bodyweight", from: w.start, to: w.end, calendar: cal)
        XCTAssertEqual(cur.count, 2)
        XCTAssertEqual(prev.count, 2)
        XCTAssertEqual(ChartSeries.changeVsPrevious(current: cur, previous: prev)!, 79.25 - 81, accuracy: 0.0001)
        XCTAssertNil(ChartSeries.changeVsPrevious(current: cur, previous: []), "no earlier data, no comparison")
    }

    func testWeeklyBarsSumDailyTotals() {
        // Sun Dec 20 – Sat Dec 26 is one week with firstWeekday = Sunday.
        let pts = [ChartSeries.Point(date: day(2026, 12, 20, 0), value: 1000), ChartSeries.Point(date: day(2026, 12, 26, 0), value: 500),
                   ChartSeries.Point(date: day(2026, 12, 27, 0), value: 700)]
        let w = ChartSeries.weekly(pts, calendar: cal)
        XCTAssertEqual(w.map(\.value), [1500, 700])
        XCTAssertEqual(w.first?.date, day(2026, 12, 20, 0))
        XCTAssertTrue(ChartRange.year.groupsByWeek)
        XCTAssertTrue(ChartRange.all.groupsByWeek)
        XCTAssertFalse(ChartRange.quarter.groupsByWeek)
    }

    func testExtremes() {
        let pts = [ChartSeries.Point(date: day(2026, 12, 1), value: 5), ChartSeries.Point(date: day(2026, 12, 2), value: 2),
                   ChartSeries.Point(date: day(2026, 12, 3), value: 9)]
        let e = ChartSeries.extremes(pts)!
        XCTAssertEqual(e.low.value, 2)
        XCTAssertEqual(e.high.value, 9)
        XCTAssertNil(ChartSeries.extremes([]))
    }
}
