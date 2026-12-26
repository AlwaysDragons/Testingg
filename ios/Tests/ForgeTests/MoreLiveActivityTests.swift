import XCTest
@testable import Forge

/// Pure logic behind the package, route day, next event and shift Live Activities, and the Settings switches.
final class MoreLiveActivityTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func date(_ h: Int, _ m: Int = 0, day: Int = 26) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }

    private func order(_ status: PackageStatus, eta: Date? = nil, merchant: String = "Amazon", items: [String] = ["AirPods Pro"],
                       updated: Date? = nil, detail: String? = nil) -> TrackedOrder {
        TrackedOrder(id: UUID(), merchant: merchant, items: items, carrier: .usps, status: status, statusDetail: detail,
                     eta: eta, lastUpdated: updated ?? date(8))
    }

    // MARK: Packages

    func testStepFromStatus() {
        XCTAssertEqual(PackageActivityLogic.step(for: .ordered), 0)
        XCTAssertEqual(PackageActivityLogic.step(for: .processing), 0)
        XCTAssertEqual(PackageActivityLogic.step(for: .shipped), 1)
        XCTAssertEqual(PackageActivityLogic.step(for: .exception), 1)
        XCTAssertEqual(PackageActivityLogic.step(for: .outForDelivery), 2)
        XCTAssertEqual(PackageActivityLogic.step(for: .delivered), 3)
        XCTAssertNil(PackageActivityLogic.step(for: .cancelled))
        XCTAssertEqual(LiveActivityText.clampedStep(9), 3)
        XCTAssertEqual(LiveActivityText.clampedStep(-1), 0)
    }

    func testMostUrgentPrefersOutForDelivery() {
        let now = date(10)
        let shippedToday = order(.shipped, eta: date(0), merchant: "Target")
        let out = order(.outForDelivery, merchant: "Amazon")
        let later = order(.shipped, eta: date(0, day: 29), merchant: "Nike")
        let r = PackageActivityLogic.mostUrgent([shippedToday, later, out], now: now, calendar: cal)
        XCTAssertEqual(r?.order.id, out.id)
        XCTAssertEqual(r?.more, 1)   // the Target package is also due today; Nike isn't
    }

    func testMostUrgentNoneWhenNothingToday() {
        let now = date(10)
        XCTAssertNil(PackageActivityLogic.mostUrgent([order(.shipped, eta: date(0, day: 29)), order(.processing)], now: now, calendar: cal))
        XCTAssertNil(PackageActivityLogic.mostUrgent([order(.delivered)], now: now, calendar: cal))
    }

    func testDecideDeliveredLingersThenNextTakesOver() {
        let now = date(12)
        var shown = order(.delivered)
        shown.deliveredAt = date(11, 50)
        XCTAssertEqual(PackageActivityLogic.decide(shownId: shown.id, orders: [shown], now: now, calendar: cal), .delivered(shown.id))
        let next = order(.outForDelivery, merchant: "Target")
        XCTAssertEqual(PackageActivityLogic.decide(shownId: shown.id, orders: [shown, next], now: now, calendar: cal), .show(next.id))
        XCTAssertEqual(PackageActivityLogic.decide(shownId: nil, orders: [], now: now, calendar: cal), .endAll)
    }

    func testEtaTextWindowByAndDate() {
        let now = date(9)
        XCTAssertEqual(PackageActivityLogic.etaText(eta: nil, detail: "Expected delivery between 10:51am and 2:54pm",
                                                    status: .outForDelivery, now: now, calendar: cal),
                       "Arrives between 10:51 AM–2:54 PM")
        XCTAssertEqual(PackageActivityLogic.etaText(eta: nil, detail: "Out for Delivery, Expected Delivery by 9:00pm",
                                                    status: .outForDelivery, now: now, calendar: cal),
                       "Expected by 9:00 PM")
        XCTAssertEqual(PackageActivityLogic.etaText(eta: date(0), detail: nil, status: .shipped, now: now, calendar: cal), "Arriving today")
        XCTAssertEqual(PackageActivityLogic.etaText(eta: date(20), detail: nil, status: .shipped, now: now, calendar: cal), "Expected by 8:00 PM")
        XCTAssertEqual(PackageActivityLogic.etaText(eta: nil, detail: nil, status: .outForDelivery, now: now, calendar: cal), "Arriving today")
        XCTAssertNil(PackageActivityLogic.etaText(eta: nil, detail: nil, status: .shipped, now: now, calendar: cal))
        XCTAssertNil(PackageActivityLogic.etaText(eta: date(0), detail: nil, status: .delivered, now: now, calendar: cal))
    }

    func testTimesIgnoreWordsThatLookLikeAm() {
        XCTAssertEqual(PackageActivityLogic.times(in: "12 Amazon items"), [])
        XCTAssertEqual(PackageActivityLogic.times(in: "by 9 p.m."), ["9:00 PM"])
    }

    func testContentLines() {
        let o = order(.outForDelivery, items: ["AirPods Pro", "Case"])
        let c = PackageActivityLogic.content(o, more: 2, now: date(9), calendar: cal)
        XCTAssertEqual(c?.title, "Amazon")
        XCTAssertEqual(c?.items, "AirPods Pro +1")
        XCTAssertEqual(c?.headline, "Out for delivery")
        XCTAssertEqual(c?.step, 2)
        XCTAssertEqual(c?.moreCount, 2)
        XCTAssertEqual(c?.carrier, "USPS")
        XCTAssertEqual(LiveActivityText.moreLine(2), "+2 more")
        XCTAssertNil(LiveActivityText.moreLine(0))
        XCTAssertNil(PackageActivityLogic.content(order(.cancelled), more: 0))
    }

    // MARK: Route day

    private func job(_ id: String, _ status: String = "scheduled", price: Double = 50) -> RouteDayLogic.Job {
        RouteDayLogic.Job(id: id, customer: "Maria Lopez", address: "12 Oak St, Auburn, AL", service: "Mow", price: price, status: status)
    }

    func testRouteStateNextStopAndEarned() {
        let plan = RouteDayPlan(day: "2026-12-26", jobIds: ["a", "b", "c", "d", "e"], startedAt: date(8))
        let jobs = [job("a", "completed", price: 40), job("b"), job("c"), job("d", "cancelled"), job("e", price: 0)]
        let s = RouteDayLogic.state(plan: plan, jobs: jobs)
        XCTAssertEqual(s.total, 4)          // cancelled drops out
        XCTAssertEqual(s.position, 2)
        XCTAssertEqual(s.done, 1)
        XCTAssertEqual(s.earned, 40)
        XCTAssertEqual(s.expected, 140)
        XCTAssertEqual(s.currentJobId, "b")
        XCTAssertEqual(s.stopName, "Maria")
        XCTAssertEqual(s.stopAddress, "12 Oak St")
        XCTAssertFalse(s.finished)
        XCTAssertEqual(LiveActivityText.jobLine(position: s.position, total: s.total, finished: s.finished), "Job 2 of 4")
        XCTAssertEqual(LiveActivityText.earnedLine(earned: s.earned, expected: s.expected), "$40 of $140")
    }

    func testRouteFinishedAndMissingJobs() {
        let plan = RouteDayPlan(day: "2026-12-26", jobIds: ["a", "gone"], startedAt: date(8))
        let s = RouteDayLogic.state(plan: plan, jobs: [job("a", "completed", price: 45.5)])
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.total, 1)
        XCTAssertNil(s.currentJobId)
        XCTAssertEqual(LiveActivityText.jobLine(position: s.position, total: s.total, finished: true), "1 job done")
        XCTAssertEqual(LiveActivityText.earnedLine(earned: s.earned, expected: s.expected), "$45.50 of $45.50")
        XCTAssertEqual(LiveActivityText.jobLine(position: 0, total: 0, finished: false), "No jobs")
        XCTAssertNil(LiveActivityText.earnedLine(earned: 0, expected: 0))
        XCTAssertEqual(LiveActivityText.routeProgress(done: 1, total: 4), 0.25)
    }

    func testRouteDoneIsIdempotent() {
        let plan = RouteDayPlan(day: "2026-12-26", jobIds: ["a", "b"], startedAt: date(8))
        XCTAssertTrue(RouteDayLogic.canComplete("b", plan: plan, jobs: [job("a"), job("b")]))
        XCTAssertFalse(RouteDayLogic.canComplete("b", plan: plan, jobs: [job("a"), job("b", "completed")]))
        XCTAssertFalse(RouteDayLogic.canComplete("z", plan: plan, jobs: [job("z")]))   // not on the route
        XCTAssertFalse(RouteDayLogic.canComplete("a", plan: nil, jobs: [job("a")]))
        XCTAssertTrue(RouteDayLogic.isCurrent(plan, today: "2026-12-26"))
        XCTAssertFalse(RouteDayLogic.isCurrent(plan, today: "2026-12-27"))
    }

    // MARK: Next event

    private func event(_ id: String, start: Date, minutes: Double = 50, allDay: Bool = false) -> EventActivityLogic.Candidate {
        .init(id: id, title: "Biology", start: start, end: start.addingTimeInterval(minutes * 60), isAllDay: allDay,
              location: "Room 204", calendarTitle: "School", colorHex: nil)
    }

    func testEventWindow() {
        let start = date(10)
        XCTAssertFalse(EventActivityLogic.inWindow(start: start, now: date(9, 29)))
        XCTAssertTrue(EventActivityLogic.inWindow(start: start, now: date(9, 30)))
        XCTAssertTrue(EventActivityLogic.inWindow(start: start, now: date(10, 9)))
        XCTAssertFalse(EventActivityLogic.inWindow(start: start, now: date(10, 10)))
        XCTAssertEqual(EventActivityLogic.endTime(start: start), date(10, 10))
    }

    func testEventPickSkipsAllDayAndShifts() {
        let now = date(9, 40)
        let allDay = event("x", start: date(10), allDay: true)
        let shift = event("ymca", start: date(9, 45))
        let bio = event("bio", start: date(10))
        let later = event("late", start: date(12))
        XCTAssertEqual(EventActivityLogic.pick([later, allDay, shift, bio], shiftStarts: [date(9, 45)], now: now)?.id, "bio")
        XCTAssertNil(EventActivityLogic.pick([later], now: now))
    }

    func testEventSubtitle() {
        XCTAssertEqual(LiveActivityText.eventSubtitle(location: "Room 204", start: date(10), end: date(10, 50), calendar: cal),
                       "Room 204 · 10:00–10:50 AM")
        XCTAssertEqual(LiveActivityText.eventSubtitle(location: " ", start: date(11, 30), end: date(12, 20), calendar: cal),
                       "11:30 AM–12:20 PM")
    }

    // MARK: Shift

    func testShiftPhaseAndMoney() {
        XCTAssertEqual(LiveActivityText.shiftPhase(start: date(10), end: date(12), now: date(9, 45)), .upcoming)
        XCTAssertEqual(LiveActivityText.shiftPhase(start: date(10), end: date(12), now: date(10, 48)), .running)
        XCTAssertEqual(LiveActivityText.shiftPhase(start: date(10), end: date(12), now: date(12)), .over)
        XCTAssertEqual(LiveActivityText.shiftMoney(earned: 33.23, pay: 47.4), "$33.23 of $47.40")
        XCTAssertEqual(LiveActivityText.money(120), "$120")
        XCTAssertEqual(LiveActivityText.money(45.5), "$45.50")
    }

    // MARK: Settings switches

    func testTogglesDefaultOnExceptNextEvent() {
        let d = UserDefaults(suiteName: "MoreLiveActivityTests")!
        d.removePersistentDomain(forName: "MoreLiveActivityTests")
        for k in LiveActivityKind.allCases {
            XCTAssertEqual(LiveActivityPrefs.isOn(k, defaults: d), k != .nextEvent, k.rawValue)
        }
        LiveActivityPrefs.set(.packages, false, defaults: d)
        LiveActivityPrefs.set(.nextEvent, true, defaults: d)
        XCTAssertFalse(LiveActivityPrefs.isOn(.packages, defaults: d))
        XCTAssertTrue(LiveActivityPrefs.isOn(.nextEvent, defaults: d))
        d.removePersistentDomain(forName: "MoreLiveActivityTests")
    }
}

extension MoreLiveActivityTests {
    func testOldOutForDeliveryIsSkipped() {
        let stale = order(.outForDelivery, updated: date(9, day: 24))
        XCTAssertNil(PackageActivityLogic.mostUrgent([stale], now: date(10), calendar: cal))
    }
}

extension MoreLiveActivityTests {
    func testPackagesDeepLink() {
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://packages")!), .packages)
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://orders")!), .packages)
    }
}
