import XCTest
@testable import Forge

/// Round 8 money: the budget editor keeps other settings, the Recent list, one-tap "again" expenses.
final class MoneyRound8Tests: XCTestCase {
    private let cal = Calendar.current
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    private func e(_ amount: Double, _ cat: String, _ note: String? = nil, _ at: Date) -> RecentExpense {
        RecentExpense(id: UUID(), amount: amount, category: cat, note: note, date: at)
    }

    func testBudgetConfigKeepsOtherKeys() {
        let base = JSONValue.object(["currency": .string("EUR"), "locked": .bool(true), "monthly_budget": .number(100),
                                     "budgets": .object(["fun": .number(20)])])
        let out = BudgetPlan.config(base, monthly: 1500, categories: ["Food ": 400, "fun": nil, "gas": 0])
        XCTAssertEqual(out["currency"]?.string, "EUR")
        XCTAssertEqual(out["locked"]?.bool, true)
        XCTAssertEqual(out["monthly_budget"]?.double, 1500)
        XCTAssertEqual(BudgetPlan.categoryBudgets(out), ["food": 400])
    }

    func testBudgetConfigRemovesWhenBlank() {
        let base = JSONValue.object(["monthly_budget": .number(100), "budgets": .object(["fun": .number(20)])])
        let out = BudgetPlan.config(base, monthly: nil, categories: ["fun": nil])
        XCTAssertNil(out["monthly_budget"])
        XCTAssertNil(out["budgets"])
        XCTAssertNil(BudgetPlan.monthly(out))
        XCTAssertEqual(BudgetPlan.buttonTitle(monthly: nil, categories: [:]), "Set a budget")
        XCTAssertEqual(BudgetPlan.buttonTitle(monthly: 10, categories: [:]), "Edit budget")
    }

    func testBudgetReadsStringsAndIgnoresJunk() {
        let c = JSONValue.object(["monthly_budget": .string("800"), "budgets": .object(["Food": .int(200), "x": .number(-5), "y": .string("nan?")])])
        XCTAssertEqual(BudgetPlan.monthly(c), 800)
        XCTAssertEqual(BudgetPlan.categoryBudgets(c), ["food": 200])
    }

    func testOverAllocated() {
        XCTAssertEqual(BudgetPlan.overAllocated(monthly: 500, categories: ["a": 300, "b": 300]), 100)
        XCTAssertNil(BudgetPlan.overAllocated(monthly: 600, categories: ["a": 300, "b": 300]))
        XCTAssertNil(BudgetPlan.overAllocated(monthly: nil, categories: ["a": 300]))
    }

    func testRecentThisMonthNewestFirstAndLimited() {
        let now = date(2026, 12, 20)
        let list = [e(5, "food", nil, date(2026, 12, 1)), e(9, "fun", nil, date(2026, 12, 19)),
                    e(7, "food", nil, date(2026, 11, 30)), e(-3, "food", nil, date(2026, 12, 18)),
                    e(4, "gas", nil, date(2026, 12, 18))]
        let r = RecentExpenses.thisMonth(list, now: now, calendar: cal, limit: 2)
        XCTAssertEqual(r.map(\.amount), [9, 4])
        XCTAssertEqual(RecentExpenses.countThisMonth(list, now: now, calendar: cal), 3)
    }

    func testDayLabel() {
        let now = date(2026, 12, 20, 15)
        XCTAssertTrue(RecentExpenses.dayLabel(date(2026, 12, 20, 9), now: now, calendar: cal).hasPrefix("Today "))
        XCTAssertEqual(RecentExpenses.dayLabel(date(2026, 12, 19, 9), now: now, calendar: cal), "Yesterday")
        XCTAssertFalse(RecentExpenses.dayLabel(date(2026, 12, 2), now: now, calendar: cal).isEmpty)
    }

    func testAgainNeedsTwoUsesAndRanksByUses() {
        let now = date(2026, 12, 20)
        let list = [e(5.5, "food", "Coffee", date(2026, 12, 19)), e(5.5, "Food", "coffee ", date(2026, 12, 18)),
                    e(5.5, "food", "Coffee", date(2026, 12, 10)),
                    e(40, "gas", nil, date(2026, 12, 15)), e(40, "gas", nil, date(2026, 12, 1)),
                    e(12, "fun", nil, date(2026, 12, 2)),
                    e(40, "gas", nil, date(2026, 8, 1))]   // too old
        let a = RecentExpenses.again(list, now: now)
        XCTAssertEqual(a.count, 2)
        XCTAssertEqual(a[0].category, "food")
        XCTAssertEqual(a[0].uses, 3)
        XCTAssertEqual(a[0].note, "Coffee")
        XCTAssertEqual(a[0].title, "Coffee")
        XCTAssertEqual(a[1].title, "Gas")
        XCTAssertEqual(a[1].uses, 2)
    }

    func testAmountTextAndSymbols() {
        XCTAssertEqual(RecentExpenses.amountText(5.5), "5.50")
        XCTAssertEqual(RecentExpenses.amountText(12), "12")
        XCTAssertEqual("5.50".positiveNumber, 5.5)
        XCTAssertEqual(ExpenseCategory.symbol("Groceries"), "cart")
        XCTAssertEqual(ExpenseCategory.symbol("whatever"), "tag")
    }
}
