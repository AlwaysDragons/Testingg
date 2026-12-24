import XCTest
@testable import Forge

/// Money: YMCA pay and Lawn Bros income this month, net = income − expenses (Phase 1 item 8).
final class MoneyIncomeTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func paycheck(_ period: PayPeriod, gross: Double) -> PaycheckEstimate {
        PaycheckEstimate(period: period, payday: period.payday(calendar: cal), shifts: [], gross: gross, hours: 0, hoursByJob: [:], takeHome: nil)
    }

    private func job(_ date: String, _ price: String, _ status: String) -> LBJob {
        LBJob(raw: ["id": .string(UUID().uuidString), "date": .string(date), "price": .string(price), "status": .string(status)])
    }

    func testYMCACountsPaydaysThisMonthUpToToday() {
        let nov2 = paycheck(PayPeriod(year: 2026, month: 11, firstHalf: false), gross: 300)   // paid Dec 15
        let dec1 = paycheck(PayPeriod(year: 2026, month: 12, firstHalf: true), gross: 412.5)   // paid Dec 31
        let nov1 = paycheck(PayPeriod(year: 2026, month: 11, firstHalf: true), gross: 250)    // paid Nov 30
        let line = MoneyIncome.ymcaLine([dec1, nov2, nov1, nov2], now: date(2026, 12, 24), calendar: cal)
        XCTAssertEqual(line?.amount ?? -1, 300, accuracy: 0.001)   // Dec 15 only; Nov 30 is last month, Dec 31 not yet
        XCTAssertEqual(line?.detail, "Next \(PaycheckLogic.money(412.5)) on Dec 31")
        XCTAssertTrue(line?.source.hasPrefix("Paid Dec 15") ?? false)
        let onPayday = MoneyIncome.ymcaLine([dec1, nov2], now: date(2026, 12, 31, 8), calendar: cal)
        XCTAssertEqual(onPayday?.amount ?? -1, 712.5, accuracy: 0.001)
        XCTAssertNil(onPayday?.detail)
    }

    func testNoPaycheckThisMonthNoLine() {
        let nov1 = paycheck(PayPeriod(year: 2026, month: 11, firstHalf: true), gross: 250)
        XCTAssertNil(MoneyIncome.ymcaLine([nov1], now: date(2026, 12, 24), calendar: cal))
    }

    func testLawnBrosCountsCompletedJobsThisMonth() {
        let jobs = [job("2026-12-03", "45", "completed"), job("2026-12-20", "$120", "completed"),
                    job("2026-12-28", "60", "scheduled"), job("2026-11-30", "80", "completed")]
        let line = MoneyIncome.lawnBrosLine(jobs, month: "2026-12")
        XCTAssertEqual(line.amount, 165, accuracy: 0.001)
        XCTAssertEqual(line.source, "2 completed jobs · from Lawn Bros")
    }

    func testNetAndMissingSources() {
        let dec = paycheck(PayPeriod(year: 2026, month: 11, firstHalf: false), gross: 300)
        let m = MoneyIncome.month(paychecks: [dec], lawnJobs: [job("2026-12-03", "100", "completed")], expenses: 150,
                                  now: date(2026, 12, 24), calendar: cal)
        XCTAssertEqual(m.income, 400, accuracy: 0.001)
        XCTAssertEqual(m.net ?? -1, 250, accuracy: 0.001)
        // Nothing connected: no lines, nothing invented.
        let empty = MoneyIncome.month(paychecks: nil, lawnJobs: nil, expenses: nil, now: date(2026, 12, 24), calendar: cal)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertNil(empty.net)
    }

    func testMoneyCardShowsNet() {
        var i = HomeWidget.Inputs()
        i.income = MoneyIncome.Month(lines: [.init(id: "lawnbros", label: "Lawn Bros", amount: 400, source: "")], expenses: 150)
        let h = HomeWidget.money.card(i).hero
        XCTAssertEqual(h.label, "net this month")
        XCTAssertEqual(h.value, Summaries.money(250, "USD"))
        XCTAssertEqual(h.secondary, Summaries.money(400, "USD") + " in · " + Summaries.money(150, "USD") + " out")
    }

    func testFinanceAreaHeroUsesIncome() {
        let area = Area(id: UUID(), name: "Money", icon: nil, color: nil, kind: "finance", config: .object([:]),
                        sortOrder: 0, pinned: true, hidden: false, createdAt: Date(), updatedAt: Date())
        let now = date(2026, 12, 24)
        let expense = Metric(id: UUID(), areaId: area.id, name: "expense", value: 40, unit: "USD", recordedAt: now, data: .object([:]), source: "app")
        var d = Summaries.AreaData(area: area, metrics: [expense])
        d.income = MoneyIncome.Month(lines: [.init(id: "ymca", label: "YMCA pay", amount: 300, source: "")])
        let h = Summaries.hero(d, now: now, calendar: cal)
        XCTAssertEqual(h.value, Summaries.money(260, "USD"))
        XCTAssertEqual(h.label, "net this month")
        XCTAssertFalse(h.isEmpty)
    }
}
