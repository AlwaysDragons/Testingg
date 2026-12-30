import XCTest
@testable import Forge

/// Round 7 (money, widgets, sign-in): a Siri / Shortcut expense counts on the Budget widget at once and
/// only once, what Siri says back, and the sign-in field checks.
final class MoneySetupRound7Tests: XCTestCase {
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
    private func snapshot(_ money: WidgetSnapshot.Money?, at now: Date) -> WidgetSnapshot {
        var s = WidgetSnapshot(updated: now, line: "Today", dueToday: 0, overdue: 0, remindersDue: 0, habitsLeft: 0,
                               areas: [], habits: [], readiness: nil)
        s.money = money
        return s
    }
    private func expense(_ amount: Double, id: String = "expense:1", at: Date) -> WidgetAction {
        WidgetAction(id: id, kind: .logExpense, amount: amount, category: "food", createdAt: at)
    }

    // MARK: Budget widget counts a queued expense

    func testQueuedExpenseCountsOnBudget() {
        let now = date(2026, 12, 17)
        let m = WidgetSnapshot.Money.make(spent: 1088, budget: 1500, currency: "USD", now: now, calendar: cal)
        let after = expense(12, at: now).applied(to: snapshot(m, at: now), now: now, calendar: cal)
        XCTAssertEqual(after.money?.spent, 1100)
        XCTAssertEqual(after.money?.left, 400)
        XCTAssertEqual(after.money?.queued, ["expense:1"])
    }

    func testQueuedExpenseNeverCountsTwice() {
        let now = date(2026, 12, 17)
        let m = WidgetSnapshot.Money.make(spent: 100, budget: 500, currency: "USD", now: now, calendar: cal)
        let a = expense(20, at: now)
        // Enqueue patched the saved snapshot; a full write that starts from it overlays the queue again.
        let once = a.applied(to: snapshot(m, at: now), now: now, calendar: cal)
        let again = a.applied(to: once, now: now, calendar: cal)
        XCTAssertEqual(again.money?.spent, 120)
        // A second, different expense still counts.
        let two = expense(5, id: "expense:2", at: now).applied(to: again, now: now, calendar: cal)
        XCTAssertEqual(two.money?.spent, 125)
    }

    func testExpenseLeavesOtherMonthsAndLockedMoneyAlone() {
        let now = date(2027, 1, 2)
        let december = WidgetSnapshot.Money.make(spent: 900, budget: 1500, currency: "USD", now: date(2026, 12, 30), calendar: cal)
        XCTAssertEqual(expense(12, at: now).applied(to: snapshot(december, at: now), now: now, calendar: cal).money?.spent, 900,
                       "last month's numbers are not this month's")
        XCTAssertNil(expense(12, at: now).applied(to: snapshot(nil, at: now), now: now, calendar: cal).money, "Money locked: nothing appears")
        let m = WidgetSnapshot.Money.make(spent: 10, budget: nil, currency: "USD", now: now, calendar: cal)
        XCTAssertEqual(expense(-5, at: now).applied(to: snapshot(m, at: now), now: now, calendar: cal).money?.spent, 10)
        XCTAssertEqual(expense(.infinity, at: now).applied(to: snapshot(m, at: now), now: now, calendar: cal).money?.spent, 10)
        // An expense tapped on Dec 31 and sent on Jan 1 isn't added to January.
        XCTAssertEqual(expense(7, at: date(2026, 12, 31)).applied(to: snapshot(m, at: now), now: now, calendar: cal).money?.spent, 10)
    }

    func testMoneyPatchKeepsQueuedExpenses() {
        let now = date(2026, 12, 17)
        var list = PendingActionList()
        list.enqueue(expense(30, at: now))
        list.enqueue(WidgetAction(id: "water:1", kind: .addWater, amount: 250, createdAt: now))
        let server = WidgetSnapshot.Money.make(spent: 200, budget: 1000, currency: "USD", now: now, calendar: cal)
        XCTAssertEqual(list.withQueuedExpenses(server, now: now, calendar: cal)?.spent, 230, "offline Siri expense stays counted")
        XCTAssertNil(list.withQueuedExpenses(nil, now: now, calendar: cal))
        list.markApplied("expense:1", at: now)
        XCTAssertEqual(list.withQueuedExpenses(server, now: now, calendar: cal)?.spent, 200, "once sent, the server total has it")
    }

    func testOldMoneySnapshotStillDecodes() throws {
        let json = #"{"month":"2026-12","currency":"USD","spent":12.5,"budget":100}"#
        let m = try JSONDecoder().decode(WidgetSnapshot.Money.self, from: Data(json.utf8))
        XCTAssertEqual(m.spent, 12.5)
        XCTAssertNil(m.queued)
    }

    // MARK: What Siri says

    func testSiriExpenseReply() {
        let now = date(2026, 12, 17)
        let m = WidgetSnapshot.Money.make(spent: 1100, budget: 1500, currency: "USD", now: now, calendar: cal)
        XCTAssertEqual(ExpenseSiriText.logged(amount: 12, category: "food", money: m, at: now, calendar: cal, locale: us),
                       "Logged $12 for food. $400 left this month.")
        XCTAssertEqual(ExpenseSiriText.logged(amount: 12.5, category: "food", money: m, at: now, calendar: cal, locale: us),
                       "Logged $12.50 for food. $400 left this month.")
        let over = WidgetSnapshot.Money.make(spent: 1538, budget: 1500, currency: "USD", now: now, calendar: cal)
        XCTAssertEqual(ExpenseSiriText.logged(amount: 40, category: "fun", money: over, at: now, calendar: cal, locale: us),
                       "Logged $40 for fun. That's $38 over budget this month.")
        let noBudget = WidgetSnapshot.Money.make(spent: 50, budget: nil, currency: "EUR", now: now, calendar: cal)
        XCTAssertEqual(ExpenseSiriText.logged(amount: 9, category: "other", money: noBudget, at: now, calendar: cal, locale: us),
                       "Logged €9 for other.")
        XCTAssertEqual(ExpenseSiriText.logged(amount: 9.25, category: "other", money: nil, at: now, calendar: cal, locale: us),
                       "Logged 9.25 for other.", "Money locked or never loaded: no budget, no guessed currency")
        XCTAssertEqual(ExpenseSiriText.logged(amount: 9, category: "other", money: m, at: date(2027, 1, 3), calendar: cal, locale: us),
                       "Logged 9 for other.", "last month's budget isn't spoken")
    }

    // MARK: Offline expenses

    func testOfflineExpenseMonthAndWaitingLine() {
        let now = date(2026, 12, 17)
        XCTAssertTrue(MoneyOffline.isThisMonth("2026-12-01", now: now, calendar: cal), "the budget RPC's month is a date")
        XCTAssertTrue(MoneyOffline.isThisMonth("2026-12", now: now, calendar: cal))
        XCTAssertFalse(MoneyOffline.isThisMonth("2026-11-01", now: now, calendar: cal))
        XCTAssertFalse(MoneyOffline.isThisMonth("2025-12-01", now: now, calendar: cal))
        XCTAssertNil(MoneyOffline.waitingLine(0))
        XCTAssertEqual(MoneyOffline.waitingLine(1), "1 expense saved offline · syncs when you're back online")
        XCTAssertEqual(MoneyOffline.waitingLine(3), "3 expenses saved offline · syncs when you're back online")
    }

    // MARK: Sign-in fields

    func testSignInEmailCheck() {
        XCTAssertTrue(SignInInput.looksLikeEmail("me@example.com"))
        XCTAssertTrue(SignInInput.looksLikeEmail("  Me.Name+forge@mail.example.co  "))
        XCTAssertFalse(SignInInput.looksLikeEmail("@example.com"))
        XCTAssertFalse(SignInInput.looksLikeEmail("me@"))
        XCTAssertFalse(SignInInput.looksLikeEmail("me@example"))
        XCTAssertFalse(SignInInput.looksLikeEmail("me@example."))
        XCTAssertFalse(SignInInput.looksLikeEmail("me@@example.com"))
        XCTAssertFalse(SignInInput.looksLikeEmail("me @example.com"))
        XCTAssertFalse(SignInInput.looksLikeEmail(""))
    }

    func testSignInCodeKeepsDigitsOnly() {
        XCTAssertEqual(SignInInput.code("123 456"), "123456")
        XCTAssertEqual(SignInInput.code(" 123-456\n"), "123456")
        XCTAssertEqual(SignInInput.code("12345678"), "12345678")
        XCTAssertEqual(SignInInput.code("١٢٣"), "", "only ASCII digits are sent")
        XCTAssertEqual(SignInInput.code("abc"), "")
    }
}
