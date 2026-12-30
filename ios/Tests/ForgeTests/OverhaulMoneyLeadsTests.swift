import XCTest
@testable import Forge

/// Lead pipeline counts, follow-ups, money owed, spending pace / breakdown and subscription math.
final class OverhaulMoneyLeadsTests: XCTestCase {
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private func quote(_ id: String, _ name: String, status: String = "new", phone: String = "2055550100",
                       timestamp: String = "", services: String = "Mowing") -> LBQuote {
        LBQuote(json: ["id": .string(id), "name": .string(name), "status": .string(status), "phone": .string(phone),
                       "timestamp": .string(timestamp), "services": .string(services)])
    }

    private func lead(_ id: String, _ author: String, status: String = "", statusAt: String = "", scraped: String = "") -> LBNextdoorLead {
        LBNextdoorLead(json: ["postId": .string(id), "author": .string(author), "status": .string(status),
                              "statusAt": .string(statusAt), "scraped": .string(scraped), "services": .string("Mowing, edging")])
    }

    private func ago(_ hours: Double, from now: Date) -> String { iso.string(from: now.addingTimeInterval(-hours * 3600)) }

    // MARK: Pipeline

    func testPipelineCountsAndWinRate() {
        let quotes = [quote("1", "A"), quote("2", "B", status: "contacted"), quote("3", "C", status: "quoted"),
                      quote("4", "D", status: "booked"), quote("5", "E", status: "booked"), quote("6", "F", status: "dead"),
                      quote("7", "TEST", status: "booked")]
        let s = LBPipeline.summary(quotes: quotes, testIds: [LBLeadLogic.id(quote: quotes[6])])
        XCTAssertEqual([s.new, s.contacted, s.quoted, s.won, s.lost], [1, 1, 1, 2, 1])
        XCTAssertEqual(s.open, 3)
        XCTAssertEqual(s.total, 6, "test leads aren't counted")
        XCTAssertEqual(s.winRate ?? 0, 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(s.winRateText, "Won 2 of 3 decided (67%)")
        for st in LBLeadStage.allCases { XCTAssertGreaterThanOrEqual(s.count(st), 1) }
    }

    func testPipelineWithoutDecisionsHasNoWinRate() {
        let s = LBPipeline.summary([.new, .contacted])
        XCTAssertNil(s.winRate)
        XCTAssertNil(s.winRateText)
        XCTAssertEqual(LBPipeline.summary([]).total, 0)
    }

    func testNextdoorPipelineUsesLocalFlags() {
        let leads = [lead("1", "Pat"), lead("2", "Sam", status: "replied"), lead("3", "Jo", status: "booked"), lead("4", "Al")]
        let s = LBPipeline.summary(leads: leads, localDone: ["4"], quoted: ["2"], testIds: [])
        XCTAssertEqual([s.new, s.contacted, s.quoted, s.won, s.lost], [1, 1, 1, 1, 0])
    }

    // MARK: Follow-ups

    func testWebsiteFollowUpsOnlyForQuietContactedOrQuoted() {
        let now = Date()
        let quotes = [
            quote("1", "Linda Moore", status: "quoted", timestamp: ago(72, from: now)),      // due
            quote("2", "Fresh", status: "contacted", timestamp: ago(10, from: now)),         // too soon
            quote("3", "New lead", status: "new", timestamp: ago(100, from: now)),           // not contacted yet
            quote("4", "Old", status: "quoted", timestamp: ago(30 * 24, from: now)),         // given up
            quote("5", "Won", status: "booked", timestamp: ago(72, from: now)),
            quote("6", "Test one", status: "quoted", timestamp: ago(72, from: now)),
        ]
        let f = LBPipeline.followUps(quotes: quotes, leads: [], localDone: [], quoted: [],
                                     testIds: [LBLeadLogic.id(quote: quotes[5])], now: now)
        XCTAssertEqual(f.map(\.id), ["q:1"])
        XCTAssertEqual(f.first?.stage, .quoted)
        XCTAssertEqual(f.first?.detail, "Quoted · asked 3d ago", "website leads only know when they came in")
        XCTAssertTrue(f.first?.text.hasPrefix("Hi Linda,") ?? false)
        XCTAssertTrue(f.first?.text.contains("mowing") ?? false)
        XCTAssertEqual(f.first?.target, .quote("1"))
    }

    func testNextdoorFollowUpsUseReplyTimeAndSortLongestQuietFirst() {
        let now = Date()
        let leads = [
            lead("1", "Pat Smith", status: "replied", statusAt: ago(50, from: now), scraped: ago(80, from: now)),
            lead("2", "Sam", status: "replied", statusAt: ago(5, from: now), scraped: ago(80, from: now)),     // replied just now
            lead("3", "Jo", status: "", scraped: ago(90, from: now)),                                           // contacted on this phone
            lead("4", "Al", status: "replied", statusAt: ago(60, from: now), scraped: ago(25 * 24, from: now)), // post too old
            lead("5", "Bo", status: "", scraped: ago(90, from: now)),                                           // still new
        ]
        let f = LBPipeline.followUps(quotes: [], leads: leads, localDone: ["3"], quoted: [], testIds: [], now: now)
        XCTAssertEqual(f.map(\.id), ["nd:3", "nd:1"])
        XCTAssertTrue(f.last?.text.hasPrefix("Hi Pat,") ?? false)
        XCTAssertTrue(f.last?.text.contains("mowing") ?? false)
        XCTAssertEqual(f.last?.detail, "Contacted · quiet 2d", "timed from the reply")
        XCTAssertEqual(f.first?.detail, "Contacted · asked 3d ago")
    }

    func testQuietLabel() {
        XCTAssertEqual(LBPipeline.quietLabel(5), "5h")
        XCTAssertEqual(LBPipeline.quietLabel(47.6), "48h")
        XCTAssertEqual(LBPipeline.quietLabel(50), "2d")
        XCTAssertFalse(LBPipeline.isDue(hoursQuiet: nil))
        XCTAssertTrue(LBPipeline.isDue(hoursQuiet: 48))
    }

    func testAssistantBlockListsFollowUpsAndOwed() {
        let now = Date()
        let quotes = [quote("1", "Linda Moore", status: "quoted", timestamp: ago(72, from: now))]
        var done = LBJob.new(customer: "Pat", date: LawnBrosLogic.day(now), price: "60", assigned: ["raoul"])
        done.status = "completed"
        let owed = LBPaidLogic.Owed(jobs: [done])
        let s = LawnBrosContext.block(jobs: [done], quotes: quotes, leads: [], owed: owed, now: now, limit: 4000)
        XCTAssertTrue(s.contains("Follow-ups due: 1: [q:1] Linda Moore - quoted · asked 3d ago"), s)
        XCTAssertTrue(s.contains("still owed $60 on 1 completed job marked not paid yet"), s)
        let none = LawnBrosContext.block(jobs: [], quotes: [], leads: [], now: now, limit: 4000)
        XCTAssertFalse(none.contains("Follow-ups"))
        XCTAssertFalse(none.contains("still owed"))
    }

    // MARK: Owed

    func testOwedListsUnpaidCompletedJobsOldestFirst() {
        func job(_ id: String, _ date: String, _ status: String, _ price: String) -> LBJob {
            var j = LBJob.new(customer: id, date: date, price: price, assigned: ["raoul"])
            j.id = id
            j.status = status
            return j
        }
        let jobs = [job("a", "2026-06-10", "completed", "60"), job("b", "2026-06-01", "completed", "45"),
                    job("c", "2026-06-05", "completed", "80"), job("d", "2026-06-02", "scheduled", "50"),
                    job("e", "2026-06-03", "completed", "30")]
        func rec(_ paid: Bool) -> LBInvoiceRecord { LBInvoiceRecord(number: "1", issued: "2026-06-01", lines: [], paid: paid, note: "") }
        let records: [String: LBInvoiceRecord] = ["a": rec(false), "b": rec(false), "c": rec(true), "d": rec(false)]
        let owed = LBPaidLogic.owed(jobs) { records[$0] }
        XCTAssertEqual(owed.jobs.map(\.id), ["b", "a"], "paid, not-done and never-asked jobs are left out")
        XCTAssertEqual(owed.total, 105)
        XCTAssertTrue(LBPaidLogic.owed([]) { _ in nil }.isEmpty)
    }

    // MARK: Spending pace

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testProjectedSpend() {
        // $300 by the 10th of a 30-day month → $900.
        XCTAssertEqual(MoneyInsights.projected(spent: 300, now: date(2026, 6, 10), calendar: cal) ?? 0, 900, accuracy: 0.001)
        XCTAssertNil(MoneyInsights.projected(spent: 300, now: date(2026, 6, 2), calendar: cal), "too early to say")
        XCTAssertNil(MoneyInsights.projected(spent: 0, now: date(2026, 6, 20), calendar: cal))
    }

    func testPerDayLeftAndPaceLine() {
        XCTAssertEqual(MoneyInsights.perDayLeft(budget: 1000, spent: 400, daysLeft: 20) ?? 0, 30, accuracy: 0.001)
        XCTAssertNil(MoneyInsights.perDayLeft(budget: 1000, spent: 1200, daysLeft: 5))
        XCTAssertNil(MoneyInsights.perDayLeft(budget: nil, spent: 10, daysLeft: 5))
        XCTAssertEqual(MoneyInsights.perDayLeft(budget: 100, spent: 50, daysLeft: 0) ?? 0, 50, accuracy: 0.001, "last day counts as one")
        let line = MoneyInsights.paceLine(spent: 300, budget: 1000, daysLeft: 21, now: date(2026, 6, 10), calendar: cal) { "$\(Int($0.rounded()))" }
        XCTAssertEqual(line, "On pace for $900 · $33 a day left")
        XCTAssertNil(MoneyInsights.paceLine(spent: 0, budget: nil, daysLeft: nil, now: date(2026, 6, 10), calendar: cal) { "\($0)" })
    }

    func testOnPaceToOverspend() {
        XCTAssertTrue(MoneyInsights.onPaceToOverspend(spent: 500, budget: 1000, now: date(2026, 6, 10), calendar: cal))
        XCTAssertFalse(MoneyInsights.onPaceToOverspend(spent: 200, budget: 1000, now: date(2026, 6, 10), calendar: cal))
        XCTAssertFalse(MoneyInsights.onPaceToOverspend(spent: 1200, budget: 1000, now: date(2026, 6, 10), calendar: cal), "already over shows as over, not as pace")
        XCTAssertFalse(MoneyInsights.onPaceToOverspend(spent: 500, budget: nil, now: date(2026, 6, 10), calendar: cal))
    }

    // MARK: Where it went

    func testBreakdownSortsAndFoldsTheRestIntoOther() {
        let cats: [BudgetStatus.Category] = [
            .init(category: "food", spent: 200, budget: 300, left: 100), .init(category: "fun", spent: 50, budget: nil, left: nil),
            .init(category: "bills", spent: 400, budget: nil, left: nil), .init(category: "transport", spent: 120, budget: nil, left: nil),
            .init(category: "home", spent: 30, budget: nil, left: nil), .init(category: "other", spent: 20, budget: nil, left: nil),
            .init(category: "gifts", spent: 0, budget: 50, left: 50),
        ]
        let b = MoneyInsights.breakdown(cats, limit: 4)
        XCTAssertEqual(b.map(\.category), ["bills", "food", "transport", "other"])
        XCTAssertEqual(b.last?.spent ?? 0, 100, accuracy: 0.001, "fun + home + other")
        XCTAssertEqual(b.map(\.share).reduce(0, +), 1, accuracy: 0.0001)
        XCTAssertEqual(MoneyInsights.breakdown(cats).count, 5)
        XCTAssertTrue(MoneyInsights.breakdown([.init(category: "food", spent: 0, budget: 10, left: 10)]).isEmpty)
    }

    func testBreakdownMergesCase() {
        let b = MoneyInsights.breakdown([.init(category: "Food", spent: 10, budget: nil, left: nil), .init(category: "food", spent: 5, budget: nil, left: nil)])
        XCTAssertEqual(b.count, 1)
        XCTAssertEqual(b.first?.spent ?? 0, 15, accuracy: 0.001)
    }

    // MARK: Subscriptions

    private func sub(_ name: String, _ amount: Double, _ cycle: String, _ renews: String?, currency: String = "USD") -> Subscription {
        Subscription(id: UUID(), name: name, amount: amount, currency: currency, billingCycle: cycle, renewsOn: renews, reminderId: nil)
    }

    func testYearlyTotalSkipsOtherCurrencies() {
        let subs = [sub("Netflix", 15, "monthly", nil), sub("iCloud", 120, "yearly", nil), sub("Euro thing", 10, "monthly", nil, currency: "EUR")]
        XCTAssertEqual(MoneyInsights.yearly(subs, currency: "usd"), 15 * 12 + 120, accuracy: 0.001)
    }

    func testRenewingSoonIgnoresPastDates() {
        let now = Date()
        func day(_ offset: Int) -> String { LifeCoding.dayString(Calendar.current.date(byAdding: .day, value: offset, to: now)!) }
        let subs = [sub("Later", 5, "monthly", day(20)), sub("Past", 5, "monthly", day(-2)), sub("Soon", 5, "monthly", day(3)),
                    sub("Today", 5, "monthly", day(0)), sub("No date", 5, "monthly", nil)]
        XCTAssertEqual(MoneyInsights.renewingSoon(subs, now: now).map(\.name), ["Today", "Soon"])
    }

    // MARK: YMCA paycheck trend

    private func paycheck(_ p: PayPeriod, gross: Double, shiftEnds: [Date] = []) -> PaycheckEstimate {
        let shifts = shiftEnds.enumerated().map { i, end in
            PayShift(id: "\(i)", title: "Front desk", start: end.addingTimeInterval(-3600), end: end, jobId: "desk", hours: 1, pay: gross / Double(max(1, shiftEnds.count)))
        }
        return PaycheckEstimate(period: p, payday: p.payday(calendar: cal), shifts: shifts, gross: gross, hours: 0, hoursByJob: [:], takeHome: nil)
    }

    func testPayTrendOrdersByPaydayAndMarksProjected() {
        let now = date(2026, 12, 20)
        let p1 = paycheck(PayPeriod(year: 2026, month: 11, firstHalf: true), gross: 250)
        let p2 = paycheck(PayPeriod(year: 2026, month: 11, firstHalf: false), gross: 300)
        let next = paycheck(PayPeriod(year: 2026, month: 12, firstHalf: true), gross: 400, shiftEnds: [date(2026, 12, 5)])
        let following = paycheck(PayPeriod(year: 2026, month: 12, firstHalf: false), gross: 200, shiftEnds: [date(2026, 12, 18), date(2026, 12, 28)])
        let bars = PayTrend.bars(recent: [p2, p1, p2], next: next, following: following, now: now)
        XCTAssertEqual(bars.map(\.gross), [250, 300, 400, 200], "payday order, each period once")
        XCTAssertEqual(bars.map(\.projected), [false, false, false, true], "only one with shifts still ahead is projected")
        XCTAssertEqual(PayTrend.paidAverage(bars) ?? 0, 950.0 / 3.0, accuracy: 0.001)
        XCTAssertNil(PayTrend.paidAverage([]))
    }
}
