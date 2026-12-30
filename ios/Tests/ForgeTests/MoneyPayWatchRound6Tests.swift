import XCTest
@testable import Forge

/// Round 6 (money, YMCA pay, Watch): Watch glance lines, Money reload order, dotted thousands,
/// the pay-settings rate field and the "doesn't match a job" hint.
final class MoneyPayWatchRound6Tests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = Locale(identifier: "en_US")
        return c
    }
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    // MARK: Watch

    func testWatchBudgetLine() {
        let now = date(2026, 12, 17)
        let m = WidgetSnapshot.Money.make(spent: 1088, budget: 1500, currency: "USD", now: now, calendar: cal)
        XCTAssertEqual(WatchGlanceText.budget(m, at: now, calendar: cal, locale: us), "Budget: $412 left")
        let over = WidgetSnapshot.Money.make(spent: 1538, budget: 1500, currency: "USD", now: now, calendar: cal)
        XCTAssertEqual(WatchGlanceText.budget(over, at: now, calendar: cal, locale: us), "Budget: $38 over")
        XCTAssertNil(WatchGlanceText.budget(m, at: date(2027, 1, 2), calendar: cal, locale: us), "last month's numbers never show")
        let noBudget = WidgetSnapshot.Money.make(spent: 20, budget: nil, currency: "USD", now: now, calendar: cal)
        XCTAssertNil(WatchGlanceText.budget(noBudget, at: now, calendar: cal, locale: us))
        XCTAssertNil(WatchGlanceText.budget(nil, at: now, calendar: cal, locale: us), "locked Money: nothing")
    }

    func testWatchPaydayLine() {
        let now = date(2026, 12, 29, 9)   // a Tuesday
        func pay(_ d: Date, _ gross: Double = 412.6) -> WidgetSnapshot.Paycheck {
            WidgetSnapshot.Paycheck(date: cal.startOfDay(for: d), gross: gross, hours: 30, shifts: 6)
        }
        XCTAssertEqual(WatchGlanceText.payday(pay(now), updated: now, at: now, calendar: cal, locale: us), "Payday today ~$413")
        XCTAssertEqual(WatchGlanceText.payday(pay(date(2026, 12, 30)), updated: now, at: now, calendar: cal, locale: us), "Payday tomorrow ~$413")
        XCTAssertEqual(WatchGlanceText.payday(pay(date(2026, 12, 31)), updated: now, at: now, calendar: cal, locale: us), "Payday Thu ~$413")
        XCTAssertEqual(WatchGlanceText.payday(pay(date(2027, 1, 15)), updated: now, at: now, calendar: cal, locale: us), "Payday Jan 15 ~$413")
        XCTAssertNil(WatchGlanceText.payday(pay(date(2026, 12, 28)), updated: now, at: now, calendar: cal, locale: us), "past payday")
        XCTAssertNil(WatchGlanceText.payday(pay(now, 0), updated: now, at: now, calendar: cal, locale: us), "no $0 paycheck")
        XCTAssertNil(WatchGlanceText.payday(pay(date(2026, 12, 31)), updated: now.addingTimeInterval(-25 * 3600), at: now, calendar: cal, locale: us),
                     "day-old snapshot")
        XCTAssertNil(WatchGlanceText.payday(nil, updated: now, at: now, calendar: cal, locale: us))
    }

    func testWatchUpdatedLine() {
        let now = date(2026, 12, 29)
        XCTAssertNil(WatchGlanceText.updated(now.addingTimeInterval(-59 * 60), at: now))
        XCTAssertEqual(WatchGlanceText.updated(now.addingTimeInterval(-3 * 3600 - 60), at: now), "Updated 3 hr ago")
        XCTAssertEqual(WatchGlanceText.updated(now.addingTimeInterval(-30 * 3600), at: now), "Updated yesterday")
        XCTAssertEqual(WatchGlanceText.updated(now.addingTimeInterval(-50 * 3600), at: now), "Updated 2 days ago")
    }

    func testWatchHabitUsesWidgetRule() {
        // A widget tap marks it done even on a snapshot from yesterday (the Watch used to ignore `doneOn`).
        let now = date(2026, 12, 29)
        let h = WidgetSnapshot.Habit(id: "h", title: "Water", doneToday: false, period: nil, doneOn: now)
        XCTAssertTrue(h.isDone(at: now, snapshotUpdated: now.addingTimeInterval(-86_400), calendar: cal))
    }

    // MARK: Money

    func testOnlyNewestReloadWrites() {
        XCTAssertTrue(MoneyReloadOrder.accepts(3, latest: 3))
        XCTAssertFalse(MoneyReloadOrder.accepts(2, latest: 3), "an older reload finishing late is dropped")
    }

    func testDottedThousands() {
        XCTAssertEqual(AmountText.number("1.200.000"), 1_200_000)
        XCTAssertEqual(AmountText.number("12.50"), 12.5, "one dot stays a decimal")
        XCTAssertEqual(AmountText.number("1.200"), 1.2, "one dot stays a decimal (ambiguous, as before)")
        XCTAssertNil(AmountText.number("1.2.3"), "not thousands groups")
        XCTAssertEqual(AmountText.number("1,200,000.50"), 1_200_000.5)
    }

    // MARK: YMCA pay settings

    func testRateField() {
        XCTAssertEqual(PayRateText.field(14.85), "14.85")
        XCTAssertEqual(PayRateText.field(12), "12")
        XCTAssertEqual(PayRateText.field(1250.5), "1250.5")
        XCTAssertEqual(PayRateText.parse(nil, current: 14.85), 14.85, "untouched field keeps the rate")
        XCTAssertEqual(PayRateText.parse("15.25", current: 14.85), 15.25)
        XCTAssertEqual(PayRateText.parse("$16", current: 14.85), 16)
        XCTAssertEqual(PayRateText.parse("14,85", current: 1), 14.85)
        XCTAssertEqual(PayRateText.parse("abc", current: 14.85), 14.85, "unreadable keeps the rate")
        XCTAssertEqual(PayRateText.parse("-3", current: 14.85), 0, "never below zero")
    }

    func testUnmatchedHint() {
        var s = PaySettings()
        XCTAssertNil(PayHint.unmatched(5, settings: s), "every calendar: most events aren't shifts")
        s.calendarId = "ymca"
        XCTAssertEqual(PayHint.unmatched(1, settings: s), "1 event in your shifts calendar doesn't match a job")
        XCTAssertEqual(PayHint.unmatched(3, settings: s), "3 events in your shifts calendar don't match a job")
        XCTAssertNil(PayHint.unmatched(0, settings: s))
        s.fallbackJobId = "lifeguard"
        XCTAssertNil(PayHint.unmatched(3, settings: s), "they count as a job already")
    }

    /// The pay rules the hint and fields sit on are unchanged (calendar-based periods and paydays).
    func testPaydaysUnchanged() {
        let first = PayPeriod(year: 2026, month: 12, firstHalf: true)
        XCTAssertEqual(cal.component(.day, from: first.payday(calendar: cal)), 31)
        let second = PayPeriod(year: 2026, month: 12, firstHalf: false)
        let pd = second.payday(calendar: cal)
        XCTAssertEqual(cal.component(.month, from: pd), 1)
        XCTAssertEqual(cal.component(.day, from: pd), 15)
    }
}
