import XCTest
@testable import Forge

/// The gallery-only Home widgets (Calendar, Leads, Lift progress, Health, Custom): snapshot logic, and that
/// adding their kinds keeps old layouts decoding and stays out of the default layout. Pure, no stores.
final class HomeWidgetsMoreTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Chicago")!; return c }

    private func date(_ h: Int, _ m: Int = 0, day: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 5, day: day, hour: h, minute: m))!
    }

    private func event(_ id: String, _ start: Date, _ end: Date, allDay: Bool = false) -> CalEvent {
        CalEvent(id: id, title: "E" + id, start: start, end: end, isAllDay: allDay, calendarTitle: "Home", colorHex: nil)
    }

    // MARK: Kinds and layout

    func testNewKindsAreNotInTheDefaultLayout() {
        let kinds = Set(HomeWidgetLayout.defaultLayout().widgets.map(\.kind))
        for k in [ForgeWidgetKind.calendar, .leads, .liftProgress, .health, .custom] {
            XCTAssertFalse(kinds.contains(k), k.rawValue)
            XCTAssertTrue(k.sizes.contains(.small) && k.sizes.contains(.wide) && k.sizes.contains(.large), k.rawValue)
        }
        XCTAssertEqual(ForgeWidgetKind.liftProgress.rawValue, "lift_progress")
    }

    func testOldLayoutStillDecodesAndNewKindsRoundTrip() {
        let old = """
        {"version":2,"order":["w:gym","w:tasks"],"widgets":[{"id":"gym","kind":"gym","size":"wide"},{"id":"tasks","kind":"tasks","size":"wide","settings":{"actions":["check_off"]}}],"smart_order":false,"updated_at":10}
        """
        var l = HomeWidgetLayout.decode(old)
        XCTAssertEqual(l?.widgets.map(\.id), ["gym", "tasks"])
        var settings = ForgeWidgetSettings()
        settings.setOption("lift", "Squat (Barbell)")
        l?.add(.liftProgress, size: .large, settings: settings)
        l?.add(.custom)
        let back = l.flatMap { HomeWidgetLayout.decode($0.encoded) }
        XCTAssertEqual(back?.widget("lift_progress")?.size, .large)
        XCTAssertEqual(back?.widget("lift_progress")?.settings.option("lift"), "Squat (Barbell)")
        XCTAssertEqual(back?.widget("custom")?.kind, .custom)
    }

    // MARK: Calendar

    func testCalendarSplitsNowUpcomingAndAllDay() {
        let now = date(10)
        let s = CalendarDaySnapshot.build(today: [
            event("1", date(7), date(8)),
            event("2", date(9, 30), date(10, 30)),
            event("3", date(13), date(14)),
            event("4", date(0), date(0, day: 13), allDay: true),
        ], now: now, calendar: cal)
        XCTAssertEqual(s.timed.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(s.current?.id, "2")
        XCTAssertEqual(s.upcoming.map(\.id), ["3"])
        XCTAssertEqual(s.allDay.map(\.id), ["4"])
        XCTAssertEqual(s.leftToday, 2)
        XCTAssertTrue(s.week.isEmpty, "no week strip unless asked for")
        XCTAssertEqual(s.range.lowerBound, date(7), "widened to the first event's hour")
        XCTAssertEqual(s.range.upperBound, date(20))
    }

    func testCalendarWeekUsesTodaysListForTodayAndNeverInventsDays() {
        let s = CalendarDaySnapshot.build(today: [event("1", date(9), date(10))], week: [9, 2, 0], now: date(8), calendar: cal)
        XCTAssertEqual(s.week.count, 7)
        XCTAssertEqual(s.week.map(\.count), [1, 2, 0, 0, 0, 0, 0])
        XCTAssertTrue(s.week[0].isToday)
        XCTAssertEqual(s.week[1].date, cal.startOfDay(for: date(0, day: 13)))
    }

    func testCalendarWithNothingHasNoContent() {
        XCTAssertFalse(CalendarDaySnapshot.build(today: [], now: date(9), calendar: cal).hasContent)
        XCTAssertTrue(CalendarDaySnapshot.build(today: [], week: [0, 0, 3], now: date(9), calendar: cal).hasContent)
    }

    // MARK: Leads

    private func quote(_ id: String, _ name: String, status: String = "new", phone: String = "", timestamp: String = "") -> LBQuote {
        LBQuote(json: ["id": .string(id), "name": .string(name), "status": .string(status), "phone": .string(phone),
                       "timestamp": .string(timestamp), "services": .string("Mowing")])
    }

    private func lead(_ id: String, _ author: String, status: String = "", phone: String = "", scraped: String = "") -> LBNextdoorLead {
        LBNextdoorLead(json: ["postId": .string(id), "author": .string(author), "status": .string(status), "phone": .string(phone),
                              "scraped": .string(scraped)])
    }

    func testLeadsKeepOnlyNewStageAndSortByPriority() {
        let now = date(12)
        let s = LeadsSnapshot.build(
            openLeads: [lead("a", "Ann", scraped: "2026-05-12 10:00"),
                        lead("b", "Bo", scraped: "2026-05-10 12:00"),
                        lead("c", "Cy", scraped: "2026-05-09 12:00"),     // marked contacted on this phone
                        lead("d", "Di", scraped: "2026-05-08 12:00")],    // quoted on this phone
            newQuotes: [quote("q1", "Quinn Q", phone: "2055550100", timestamp: "2026-05-11 12:00"),
                        quote("q2", "Old", status: "contacted")],
            localDone: ["c"], quoted: ["d"], now: now, calendar: cal)
        XCTAssertEqual(s.leads.map(\.id), ["b", "q1", "a"], "longest wait first; contacted and quoted leads left out")
        XCTAssertEqual(s.urgency, .urgent)
        XCTAssertTrue(s.leads.first { $0.id == "q1" }?.isQuote ?? false)
        XCTAssertFalse(s.leads.first?.draft.isEmpty ?? true, "a prefilled reply is ready (opened, never sent)")
    }

    func testLeadIndexWrapsBothWays() {
        XCTAssertEqual(LeadsSnapshot.wrap(3, count: 3), 0)
        XCTAssertEqual(LeadsSnapshot.wrap(-1, count: 3), 2)
        XCTAssertEqual(LeadsSnapshot.wrap(5, count: 0), 0)
        XCTAssertNil(LeadsSnapshot().lead(at: 2))
        XCTAssertEqual(LeadsSnapshot.wait(52), "2d")
        XCTAssertEqual(LeadsSnapshot.wait(0.5), "under 1h")
    }

    // MARK: Lift progress

    private func set(_ kg: Double?, _ reps: Int) -> HevySet {
        HevySet(index: 0, type: "normal", weightKg: kg, reps: reps, distanceMeters: nil, durationSeconds: nil, rpe: nil)
    }

    private func lift(_ title: String, _ kgs: [Double?], trend: Double? = nil) -> LiftStat {
        let pts = kgs.enumerated().map { i, kg in
            LiftPoint(date: date(9, day: 1 + i), e1rm: (kg ?? 0) * 1.1, topSet: set(kg, 5))
        }
        return LiftStat(title: title, group: .chest, points: pts, bestE1RM: pts.map(\.e1rm).max() ?? 0, trendPct: trend, isStalled: false)
    }

    func testLiftProgressUsesRealTopSets() {
        let s = LiftProgressSnapshot.build(lift: lift("Bench", [60, 62.5, 61.235], trend: 3), lbs: true)
        XCTAssertEqual(s?.latestWeight, 135, "kg converted and cleaned to lb")
        XCTAssertEqual(s?.latestReps, 5)
        XCTAssertEqual(s?.bestWeight, 138, "62.5 kg = 137.8 lb, nearest 0.5")
        XCTAssertEqual(s?.sessions, 3)
        XCTAssertEqual(s?.trendPct, 3)
        XCTAssertEqual(s?.latestIsPR, false)
        XCTAssertNil(LiftProgressSnapshot.build(lift: lift("Pull up", [nil, nil]), lbs: true), "bodyweight-only: nothing to chart")
    }

    func testLiftPickAndSwitch() {
        let lifts = [lift("Bench", [60, 62]), lift("Squat", [100, 102, 105]), lift("Pull up", [nil])]
        XCTAssertEqual(LiftProgressSnapshot.pick(lifts, title: nil)?.title, "Squat", "most sessions when nothing is chosen")
        XCTAssertEqual(LiftProgressSnapshot.pick(lifts, title: "bench")?.title, "Bench")
        XCTAssertNil(LiftProgressSnapshot.pick(lifts, title: "Deadlift"), "a chosen lift that's gone is never swapped silently")
        let choices = LiftProgressSnapshot.choices(lifts)
        XCTAssertEqual(choices, ["Squat", "Bench"], "weighted lifts only, most sessions first")
        XCTAssertEqual(LiftProgressSnapshot.next(after: "Bench", in: choices), "Squat")
        XCTAssertEqual(LiftProgressSnapshot.next(after: nil, in: choices), "Bench")
    }

    // MARK: Health

    func testHealthShowsOnlyFreshReadingsAndTrustedReadiness() {
        let now = date(12)
        let signals = [
            HealthStatus.Signal(metric: "steps", name: "Steps", latestDate: now, latestValue: 4200, isFresh: true),
            HealthStatus.Signal(metric: "sleep_hours", name: "Sleep", latestDate: date(7), latestValue: 7.5, isFresh: true),
            HealthStatus.Signal(metric: "resting_hr", name: "Resting heart rate", latestDate: date(9, day: 1), latestValue: 50, isFresh: false),
            HealthStatus.Signal(metric: "hrv", name: "HRV", latestDate: nil, latestValue: nil, isFresh: false),
        ]
        let s = HealthWidgetSnapshot.build(signals: signals, steps: [DailyMetric(date: date(8), value: 4200)],
                                           readiness: nil, lastSynced: now, now: now, calendar: cal)
        XCTAssertEqual(s.stepsToday, 4200)
        XCTAssertEqual(s.sleepHours, 7.5)
        XCTAssertNil(s.restingHR, "a stale resting HR is not shown as current")
        XCTAssertNil(s.readiness, "no score without the gate's trusted readiness")
        XCTAssertEqual(s.missing, ["Resting heart rate", "HRV"])
        XCTAssertTrue(s.hasContent)

        let r = HealthWidgetSnapshot.build(signals: [], steps: [], readiness: Readiness(score: 72, factors: []), lastSynced: nil, now: now, calendar: cal)
        XCTAssertEqual(r.readiness, 72)
        XCTAssertEqual(r.readinessLabel, "Ready")
        XCTAssertFalse(HealthWidgetSnapshot.build(signals: [], steps: [], readiness: nil, lastSynced: nil, now: now, calendar: cal).hasContent)
    }

    func testHealthStepsFallBackToStoredMetrics() {
        let area = UUID()
        let stored = [
            Metric(id: UUID(), areaId: area, name: "steps", value: 3000, unit: nil, recordedAt: date(9), data: .object([:]), source: "healthkit"),
            Metric(id: UUID(), areaId: area, name: "steps", value: 5000, unit: nil, recordedAt: date(18), data: .object([:]), source: "healthkit"),
            Metric(id: UUID(), areaId: area, name: "hrv", value: 40, unit: "ms", recordedAt: date(9), data: .object([:]), source: "healthkit"),
        ]
        let steps = HealthWidgetSnapshot.stepsSource(health: [], stored: stored, calendar: cal)
        XCTAssertEqual(steps.map(\.value), [5000], "one value per day, the latest")
        let own = [DailyMetric(date: date(8), value: 1)]
        XCTAssertEqual(HealthWidgetSnapshot.stepsSource(health: own, stored: stored, calendar: cal).map(\.value), [1])
    }

    // MARK: Custom

    func testCustomMetricLatestUnitChangeAndNames() {
        let area = UUID()
        let m: (String, Double, String?, Int) -> Metric = { name, v, unit, day in
            Metric(id: UUID(), areaId: area, name: name, value: v, unit: unit, recordedAt: self.date(9, day: day), data: .object([:]), source: "app")
        }
        let metrics = [m("deep_work_minutes", 40, "min", 1), m("deep_work_minutes", 70, "min", 3), m("deep_work_minutes", 95, "min", 5),
                       m("pages_read", 12, nil, 4)]
        XCTAssertEqual(CustomMetricSnapshot.metricNames(metrics), ["deep_work_minutes", "pages_read"], "most recent first")
        let s = CustomMetricSnapshot.build(areaName: "School", metrics: metrics, name: "deep_work_minutes", imperial: false)
        XCTAssertEqual(s?.latest, 95)
        XCTAssertEqual(s?.unit, "min")
        XCTAssertEqual(s?.change, 25)
        XCTAssertEqual(s?.series, [40, 70, 95])
        XCTAssertEqual(s?.title, "Deep work minutes")
        XCTAssertNil(CustomMetricSnapshot.build(areaName: "School", metrics: metrics, name: "missing", imperial: false))
        XCTAssertNil(CustomMetricSnapshot.build(areaName: "School", metrics: metrics, name: "pages_read", imperial: false)?.previous)
    }

    func testCustomWaterShowsInFluidOunces() {
        let area = UUID()
        let water = Metric(id: UUID(), areaId: area, name: "water_ml", value: 473.176, unit: "ml", recordedAt: date(9), data: .object([:]), source: "app")
        let s = CustomMetricSnapshot.build(areaName: "Nutrition", metrics: [water], name: "water_ml", imperial: true)
        XCTAssertEqual(s?.unit, "fl oz")
        XCTAssertEqual(s?.latest ?? 0, 16, accuracy: 0.01)
    }

    // MARK: Setup copy

    func testNewSetupsHaveCopy() {
        XCTAssertEqual(WidgetSetup.connectHealth.actionTitle, "Connect")
        XCTAssertEqual(WidgetSetup.chooseMetric.title, "Pick a number to show")
        XCTAssertEqual(WidgetEmptyChoice.setup(.chooseMetric).renderedSize(.large), .small)
    }
}
