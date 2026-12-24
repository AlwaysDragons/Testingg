import XCTest
@testable import Forge

/// Readiness never shows a number without body data behind it (Phase 1 item 1).
final class ReadinessDataTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func area(_ name: String = "Health") -> Area {
        Area(id: UUID(), name: name, icon: nil, color: nil, kind: "custom", config: .object([:]),
             sortOrder: 0, pinned: true, hidden: false, createdAt: Date(), updatedAt: Date())
    }

    private func metric(_ area: Area, _ name: String, _ value: Double, _ at: Date) -> Metric {
        Metric(id: UUID(), areaId: area.id, name: name, value: value, unit: nil, recordedAt: at, data: .object([:]), source: "forge")
    }

    func testFreshReadingWithoutBaselineIsNotReadiness() {
        // One HRV reading today has no 30-day baseline, so only training load would score: that was the bogus 100.
        var h = HealthData()
        h.hrv = [DailyMetric(date: date(2026, 12, 24), value: 50)]
        var a = Analysis()
        a.totalWorkouts = 10
        a.setsLast48h = 0
        let r = ReadinessGate.evaluate(health: h, analysis: a, now: date(2026, 12, 24, 10), calendar: cal)
        XCTAssertNil(r.readiness)
    }

    func testTrainingLoadAloneIsNotReadiness() {
        var a = Analysis()
        a.totalWorkouts = 10
        let r = ReadinessGate.evaluate(health: HealthData(), analysis: a, now: date(2026, 12, 24, 10), calendar: cal)
        XCTAssertNil(r.readiness)
    }

    func testSavedPointsWithoutBodyDataAreFilteredOnRead() {
        let health = area()
        let bogus = metric(health, "readiness", 100, date(2026, 12, 24, 12))
        let real = metric(health, "readiness", 72, date(2026, 10, 29, 12))
        let hrv = metric(health, "hrv", 48, date(2026, 10, 28))
        let steps = metric(health, "steps", 9000, date(2026, 12, 24))
        let kept = ReadinessGate.supportedMetrics([bogus, real, hrv, steps], calendar: cal)
        XCTAssertEqual(Set(kept.map(\.id)), [real.id, hrv.id, steps.id])
    }

    func testSignalInAnotherAreaDoesNotSupportAPoint() {
        let health = area(), other = area("Other")
        let point = metric(health, "readiness", 80, date(2026, 12, 24, 12))
        let hrv = metric(other, "hrv", 48, date(2026, 12, 24))
        XCTAssertTrue(ReadinessGate.supportedMetrics([point, hrv], calendar: cal).filter { $0.name == "readiness" }.isEmpty)
    }

    func testHealthHeroShowsNoDataInsteadOfSavedHundred() {
        let health = area()
        let now = date(2026, 12, 24, 10)
        let bogus = metric(health, "readiness", 100, date(2026, 12, 24, 12))
        let h = Summaries.hero(Summaries.AreaData(area: health, metrics: [bogus]), now: now, calendar: cal)
        XCTAssertEqual(h.value, "–")
        XCTAssertEqual(h.secondary, "No data")
        XCTAssertNil(h.progress)
    }

    func testHealthHeroShowsSupportedScore() {
        let health = area()
        let now = date(2026, 12, 24, 13)
        let point = metric(health, "readiness", 74, date(2026, 12, 24, 12))
        let sleep = metric(health, "sleep_hours", 7.2, date(2026, 12, 24))
        let h = Summaries.hero(Summaries.AreaData(area: health, metrics: [point, sleep]), now: now, calendar: cal)
        XCTAssertEqual(h.value, "74")
    }
}
