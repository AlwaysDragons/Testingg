import XCTest
@testable import Forge

/// Per-signal staleness labels and fix advice, the sleep time-in-bed fallback, and the foreground refresh throttle.
final class HealthSignalStatusTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private var now: Date { date(2026, 12, 25, 9) }

    private func signal(_ metric: String, _ name: String, at: Date?, value: Double? = 1, days: Int = 2) -> HealthStatus.Signal {
        HealthStatus.Signal(metric: metric, name: name, latestDate: at, latestValue: at == nil ? nil : value,
                            isFresh: HealthStatus.isFresh(at, days: days, now: now, calendar: cal))
    }

    // MARK: Staleness labels

    func testFreshSignalHasNoAgeLabelOrAdvice() {
        let s = signal("steps", "Steps", at: date(2026, 12, 25, 8))
        XCTAssertNil(HealthSignalAdvice.ageLabel(s, now: now, calendar: cal))
        XCTAssertNil(HealthSignalAdvice.asOf(s, now: now, calendar: cal))
        XCTAssertNil(HealthSignalAdvice.advice(s, now: now, calendar: cal))
    }

    func testStaleSignalShowsAsOfDate() {
        let s = signal("hrv", "HRV", at: date(2026, 10, 29))
        XCTAssertFalse(s.isFresh)
        XCTAssertEqual(HealthSignalAdvice.ageLabel(s, now: now, calendar: cal), "as of Oct 29")
    }

    func testStaleSignalFromLastYearIncludesYear() {
        let s = signal("hrv", "HRV", at: date(2025, 10, 29))
        XCTAssertEqual(HealthSignalAdvice.ageLabel(s, now: now, calendar: cal), "as of Oct 29, 2025")
    }

    func testNeverReceivedSaysNoData() {
        let s = signal("sleep_hours", "Sleep", at: nil)
        XCTAssertEqual(HealthSignalAdvice.ageLabel(s, now: now, calendar: cal), "No data")
    }

    func testReadinessInputLine() {
        XCTAssertEqual(HealthSignalAdvice.lastReading(date(2026, 10, 27), isFresh: false, now: now, calendar: cal), "as of Oct 27")
        XCTAssertEqual(HealthSignalAdvice.lastReading(nil, isFresh: false, now: now, calendar: cal), "never")
    }

    // MARK: Advice

    func testWatchSignalsSayWearTheWatch() {
        for (m, n) in [("hrv", "HRV"), ("resting_hr", "Resting HR")] {
            let a = HealthSignalAdvice.advice(signal(m, n, at: date(2026, 10, 29)), now: now, calendar: cal)
            XCTAssertEqual(a?.message, "These come from Apple Watch. Wear it and open the Health app to sync.")
            XCTAssertEqual(a?.actions, [.openHealth])
        }
    }

    func testMissingSleepOffersHealthAndSettings() {
        let a = HealthSignalAdvice.advice(signal("sleep_hours", "Sleep", at: nil), now: now, calendar: cal)
        XCTAssertEqual(a?.message, "No sleep data. Turn on Sleep in the Health app or allow Sleep for Forge in Settings › Health › Data Access › Forge.")
        XCTAssertEqual(a?.actions, [.openHealth, .openSettings])
    }

    func testOldBodyweightOffersWeighIn() {
        let s = signal("bodyweight", "Bodyweight", at: date(2026, 7, 27), value: 80, days: 7)
        XCTAssertFalse(s.isFresh)
        let a = HealthSignalAdvice.advice(s, now: now, calendar: cal)
        XCTAssertEqual(a?.message, "Last weigh-in Jul 27 — log one")
        XCTAssertEqual(a?.actions, [.logWeighIn])
    }

    func testBodyweightFiveDaysOldIsStillCurrent() {
        let s = signal("bodyweight", "Bodyweight", at: date(2026, 12, 20), value: 80, days: 7)
        XCTAssertTrue(s.isFresh)
        XCTAssertNil(HealthSignalAdvice.advice(s, now: now, calendar: cal))
    }

    func testWatchSignalsShareOneGroup() {
        let groups = HealthSignalAdvice.groups([
            signal("hrv", "HRV", at: date(2026, 10, 29)), signal("steps", "Steps", at: date(2026, 12, 25, 8)),
            signal("resting_hr", "Resting HR", at: date(2026, 10, 27)), signal("sleep_hours", "Sleep", at: nil),
        ], now: now, calendar: cal)
        XCTAssertEqual(groups.map { $0.signals.map(\.metric) }, [["hrv", "resting_hr"], ["sleep_hours"]])
    }

    // MARK: Sleep fallback selection

    private func sample(_ start: Date, _ end: Date, _ kind: SleepInBed.Kind, _ src: String = "com.apple.health") -> SleepInBed.Sample {
        SleepInBed.Sample(start: start, end: end, kind: kind, source: src)
    }

    func testInBedUsedWhenNoAsleepSamples() {
        let nights = SleepInBed.fallbackNights([sample(date(2026, 12, 23, 23), date(2026, 12, 24, 7), .inBed)], calendar: cal)
        XCTAssertEqual(nights.count, 1)
        XCTAssertEqual(nights[0].date, cal.startOfDay(for: date(2026, 12, 24)))
        XCTAssertEqual(nights[0].value, 8, accuracy: 0.001)
    }

    func testAsleepNightIsNotReplacedByInBed() {
        let samples = [
            sample(date(2026, 12, 23, 23), date(2026, 12, 24, 7), .inBed, "phone"),
            sample(date(2026, 12, 23, 23, 30), date(2026, 12, 24, 6), .asleep, "watch"),
        ]
        XCTAssertTrue(SleepInBed.fallbackNights(samples, calendar: cal).isEmpty)
    }

    func testOverlappingInBedFromOneSourceCountsOnce_bestSourceWins() {
        let samples = [
            sample(date(2026, 12, 23, 23), date(2026, 12, 24, 5), .inBed, "phone"),
            sample(date(2026, 12, 24, 4), date(2026, 12, 24, 7), .inBed, "phone"),   // overlaps 4–5
            sample(date(2026, 12, 24, 0), date(2026, 12, 24, 6), .inBed, "other"),   // 6 h
        ]
        let nights = SleepInBed.fallbackNights(samples, calendar: cal)
        XCTAssertEqual(nights.first?.value ?? 0, 8, accuracy: 0.001)   // phone: 23:00–07:00 = 8 h, not 9
    }

    func testShortInBedNightDropped() {
        let nights = SleepInBed.fallbackNights([sample(date(2026, 12, 24, 6), date(2026, 12, 24, 6, 20), .inBed)], calendar: cal)
        XCTAssertTrue(nights.isEmpty)
    }

    func testDisplayHealthAddsOnlyNightsWithoutAsleepData() {
        var h = HealthData()
        h.sleepHours = [DailyMetric(date: cal.startOfDay(for: date(2026, 12, 23)), value: 7)]
        let fallback = [DailyMetric(date: cal.startOfDay(for: date(2026, 12, 23)), value: 9),
                        DailyMetric(date: cal.startOfDay(for: date(2026, 12, 24)), value: 8)]
        let shown = SleepInBed.displayHealth(h, fallback: fallback, calendar: cal)
        XCTAssertEqual(shown.sleepHours.map(\.value), [7, 8])

        let s = HealthStatus.Signal(metric: "sleep_hours", name: "Sleep", latestDate: cal.startOfDay(for: date(2026, 12, 24)),
                                    latestValue: 8, isFresh: true)
        XCTAssertTrue(SleepInBed.isTimeInBed(s, health: h, fallback: fallback, calendar: cal))
        let asleep = HealthStatus.Signal(metric: "sleep_hours", name: "Sleep", latestDate: cal.startOfDay(for: date(2026, 12, 23)),
                                         latestValue: 7, isFresh: true)
        XCTAssertFalse(SleepInBed.isTimeInBed(asleep, health: h, fallback: fallback, calendar: cal))
    }

    // MARK: Foreground throttle

    func testRefreshThrottle() {
        let t = date(2026, 12, 25, 9)
        XCTAssertTrue(HealthAutoRefresh.isDue(lastAttempt: nil, lastRead: nil, now: t))
        XCTAssertFalse(HealthAutoRefresh.isDue(lastAttempt: nil, lastRead: t.addingTimeInterval(-10 * 60), now: t))
        XCTAssertTrue(HealthAutoRefresh.isDue(lastAttempt: nil, lastRead: t.addingTimeInterval(-16 * 60), now: t))
        XCTAssertFalse(HealthAutoRefresh.isDue(lastAttempt: t.addingTimeInterval(-60), lastRead: t.addingTimeInterval(-3600), now: t))
    }
}
