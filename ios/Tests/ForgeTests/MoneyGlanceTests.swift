import XCTest
@testable import Forge

/// Budget widget / Siri / Home money words (WidgetMoneyGlance.swift) and Home's payday fact (HomeGlance.swift).
final class MoneyGlanceTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    private func money(spent: Double, budget: Double?, at now: Date) -> WidgetSnapshot.Money {
        WidgetSnapshot.Money.make(spent: spent, budget: budget, currency: "usd", now: now, calendar: cal)!
    }

    func testMakeCleansInput() {
        let now = date(2026, 12, 17)
        let m = money(spent: 100, budget: 0, at: now)
        XCTAssertEqual(m.month, "2026-12")
        XCTAssertEqual(m.currency, "USD")
        XCTAssertNil(m.budget, "a zero budget means no budget")
        XCTAssertNil(WidgetSnapshot.Money.make(spent: -1, budget: 10, currency: nil, now: now, calendar: cal))
        XCTAssertNil(WidgetSnapshot.Money.make(spent: .nan, budget: 10, currency: nil, now: now, calendar: cal))
        XCTAssertEqual(WidgetSnapshot.Money.make(spent: 1, budget: nil, currency: "dollars", now: now, calendar: cal)?.currency, "USD")
        XCTAssertEqual(WidgetSnapshot.Money.make(spent: 1, budget: nil, currency: "eur", now: now, calendar: cal)?.currency, "EUR")
    }

    func testMonthAndDaysLeft() {
        let m = money(spent: 1088, budget: 1500, at: date(2026, 12, 17))
        XCTAssertTrue(m.isCurrent(at: date(2026, 12, 31), calendar: cal))
        XCTAssertFalse(m.isCurrent(at: date(2027, 1, 1), calendar: cal), "last month's numbers are never shown as this month's")
        XCTAssertEqual(WidgetSnapshot.Money.daysLeft(at: date(2026, 12, 17), calendar: cal), 15)
        XCTAssertEqual(WidgetSnapshot.Money.daysLeft(at: date(2026, 12, 31), calendar: cal), 1)
        XCTAssertEqual(WidgetSnapshot.Money.daysLeft(at: date(2027, 2, 1), calendar: cal), 28)
        XCTAssertEqual(m.left, 412)
        XCTAssertEqual(m.used!, 1088.0 / 1500, accuracy: 0.0001)
        XCTAssertEqual(m.perDay(at: date(2026, 12, 17), calendar: cal)!, 412.0 / 15, accuracy: 0.0001)
    }

    func testOverAndNoBudget() {
        let over = money(spent: 1538, budget: 1500, at: date(2026, 12, 17))
        XCTAssertTrue(over.isOver)
        XCTAssertEqual(over.used, 1, "the gauge never overflows")
        XCTAssertNil(over.perDay(at: date(2026, 12, 17), calendar: cal))
        let none = money(spent: 80, budget: nil, at: date(2026, 12, 17))
        XCTAssertNil(none.left)
        XCTAssertNil(none.used)
        XCTAssertFalse(none.isOver)
    }

    func testWidgetLines() {
        let now = date(2026, 12, 17)
        XCTAssertEqual(MoneyGlanceText.headline(money(spent: 1088, budget: 1500, at: now), locale: us), "$412 left")
        XCTAssertEqual(MoneyGlanceText.headline(money(spent: 1538, budget: 1500, at: now), locale: us), "$38 over")
        XCTAssertEqual(MoneyGlanceText.headline(money(spent: 1088, budget: nil, at: now), locale: us), "$1,088 spent")
        XCTAssertEqual(MoneyGlanceText.detail(money(spent: 1088, budget: 1500, at: now), at: now, calendar: cal, locale: us), "$27 a day · 15 days left")
        XCTAssertEqual(MoneyGlanceText.detail(money(spent: 1538, budget: 1500, at: now), at: now, calendar: cal, locale: us), "of $1,500 · 15 days left")
        XCTAssertEqual(MoneyGlanceText.detail(money(spent: 9, budget: nil, at: now), at: now, calendar: cal, locale: us), "this month")
        XCTAssertEqual(MoneyGlanceText.detail(money(spent: 1400, budget: 1500, at: date(2026, 12, 31)), at: date(2026, 12, 31), calendar: cal, locale: us),
                       "$100 a day · last day")
    }

    func testHomeFact() {
        let now = date(2026, 12, 17)
        XCTAssertEqual(MoneyGlanceText.homeFact(money(spent: 1088, budget: 1500, at: now), at: now, calendar: cal, locale: us), "$27/day left")
        XCTAssertEqual(MoneyGlanceText.homeFact(money(spent: 1538, budget: 1500, at: now), at: now, calendar: cal, locale: us), "Budget: $38 over")
        XCTAssertEqual(MoneyGlanceText.homeFact(money(spent: 1500, budget: 1500, at: now), at: now, calendar: cal, locale: us), "Budget used up")
        XCTAssertNil(MoneyGlanceText.homeFact(money(spent: 50, budget: nil, at: now), at: now, calendar: cal, locale: us), "no budget, no fact")
        XCTAssertNil(MoneyGlanceText.homeFact(nil, at: now, calendar: cal, locale: us))
        XCTAssertNil(MoneyGlanceText.homeFact(money(spent: 1, budget: 10, at: now), at: date(2027, 1, 2), calendar: cal, locale: us))
    }

    func testSiriBudget() {
        let now = date(2026, 12, 17)
        XCTAssertEqual(MoneyGlanceText.siri(money(spent: 1088, budget: 1500, at: now), at: now, calendar: cal, locale: us),
                       "You've spent $1,088 of your $1,500 budget this month. $412 left, about $27 a day for 15 days.")
        XCTAssertEqual(MoneyGlanceText.siri(money(spent: 1538, budget: 1500, at: now), at: now, calendar: cal, locale: us),
                       "You've spent $1,538 of your $1,500 budget this month. That's $38 over.")
        XCTAssertEqual(MoneyGlanceText.siri(money(spent: 80, budget: nil, at: now), at: now, calendar: cal, locale: us),
                       "You've spent $80 so far this month. No monthly budget is set.")
        XCTAssertEqual(MoneyGlanceText.siri(nil, at: now, calendar: cal, locale: us), MoneyGlanceText.stale)
        XCTAssertEqual(MoneyGlanceText.siri(money(spent: 1, budget: 2, at: now), at: date(2027, 1, 1), calendar: cal, locale: us), MoneyGlanceText.stale)
        let lastDay = date(2026, 12, 31)
        XCTAssertTrue(MoneyGlanceText.siri(money(spent: 1400, budget: 1500, at: lastDay), at: lastDay, calendar: cal, locale: us).hasSuffix("about $100 for today."))
    }

    func testSiriPaycheck() {
        let now = date(2026, 12, 17, 9)
        let updated = now.addingTimeInterval(-600)
        let done = WidgetSnapshot.Paycheck(date: date(2026, 12, 18, 0), gross: 412.5, hours: 30, shifts: 7, takeHome: 360)
        XCTAssertEqual(PaycheckSiriText.next(done, updated: updated, at: now, calendar: cal, locale: us),
                       "About $412.50 gross tomorrow, from 7 shifts. Take-home about $360.00.")
        let shifts = [WidgetSnapshot.Paycheck.ShiftPay(start: date(2026, 12, 15, 8), end: date(2026, 12, 15, 12), pay: 60),
                      WidgetSnapshot.Paycheck.ShiftPay(start: date(2026, 12, 18, 8), end: date(2026, 12, 18, 12), pay: 60)]
        let ahead = WidgetSnapshot.Paycheck(date: date(2026, 12, 20, 0), gross: 120, hours: 8, shifts: 2, shiftList: shifts)
        XCTAssertEqual(PaycheckSiriText.next(ahead, updated: updated, at: now, calendar: cal, locale: us),
                       "About $120.00 gross on Sunday, if you work your 1 shift left. $60.00 earned so far.")
        let today = WidgetSnapshot.Paycheck(date: date(2026, 12, 17, 0), gross: 50, hours: 4, shifts: 1)
        XCTAssertTrue(PaycheckSiriText.next(today, updated: updated, at: now, calendar: cal, locale: us).contains("gross today, from 1 shift."))
        XCTAssertEqual(PaycheckSiriText.next(nil, updated: updated, at: now, calendar: cal, locale: us), PaycheckSiriText.noCalendar)
        XCTAssertEqual(PaycheckSiriText.next(done, updated: nil, at: now, calendar: cal, locale: us), PaycheckSiriText.stale)
        XCTAssertEqual(PaycheckSiriText.next(done, updated: now.addingTimeInterval(-2 * 86_400), at: now, calendar: cal, locale: us), PaycheckSiriText.stale)
        let past = WidgetSnapshot.Paycheck(date: date(2026, 12, 15, 0), gross: 50, hours: 4, shifts: 1)
        XCTAssertEqual(PaycheckSiriText.next(past, updated: updated, at: now, calendar: cal, locale: us), PaycheckSiriText.stale)
    }

    func testHomePaydayFact() {
        let now = date(2026, 12, 17, 9)   // a Thursday
        XCTAssertEqual(HomeGlance.paydayFact(payday: date(2026, 12, 17, 0), gross: 412.6, now: now, calendar: cal, locale: us), "Payday today ~$413")
        XCTAssertEqual(HomeGlance.paydayFact(payday: date(2026, 12, 18, 0), gross: 412.6, now: now, calendar: cal, locale: us), "Payday tomorrow ~$413")
        XCTAssertEqual(HomeGlance.paydayFact(payday: date(2026, 12, 20, 0), gross: 300, now: now, calendar: cal, locale: us), "Payday Sun ~$300")
        XCTAssertNil(HomeGlance.paydayFact(payday: date(2026, 12, 21, 0), gross: 300, now: now, calendar: cal, locale: us), "more than 3 days off")
        XCTAssertNil(HomeGlance.paydayFact(payday: date(2026, 12, 16, 0), gross: 300, now: now, calendar: cal, locale: us), "already past")
        XCTAssertNil(HomeGlance.paydayFact(payday: date(2026, 12, 18, 0), gross: 0, now: now, calendar: cal, locale: us), "no $0 estimates")
    }

    func testHomeFactsOrderAndCap() {
        XCTAssertEqual(HomeGlance.facts(base: ["Gym 2/4 this week", "1 overdue"], money: "$27/day left", payday: nil),
                       ["Gym 2/4 this week", "1 overdue", "$27/day left"])
        XCTAssertEqual(HomeGlance.facts(base: ["a", "b", "c"], money: "m", payday: "p"), ["a", "b", "c", "m"], "one glance long")
        XCTAssertEqual(HomeGlance.facts(base: [], money: nil, payday: "p"), ["p"])
    }

    func testSnapshotDecodesWithoutMoney() throws {
        // Snapshots written by older builds have no "money" key.
        let json = #"{"updated":0,"line":"x","dueToday":0,"overdue":0,"remindersDue":0,"habitsLeft":0,"areas":[],"habits":[]}"#
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        let s = try d.decode(WidgetSnapshot.self, from: Data(json.utf8))
        XCTAssertNil(s.money)
        var withMoney = s
        withMoney.money = money(spent: 5, budget: 10, at: date(2026, 12, 1))
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        XCTAssertEqual(try d.decode(WidgetSnapshot.self, from: e.encode(withMoney)).money, withMoney.money)
    }

    func testSettingsSearchFindsMoneyAndPay() {
        XCTAssertEqual(SettingsSearch.matches("budget").first?.id, .money)
        XCTAssertEqual(SettingsSearch.matches("subscriptions").first?.id, .money)
        XCTAssertEqual(SettingsSearch.matches("paycheck").first?.id, .pay)
        XCTAssertEqual(SettingsSearch.matches("ymca").first?.id, .pay)
        XCTAssertEqual(SettingsSearch.matches("receipts").first?.id, .gmail)
    }
}
