import Foundation
import Observation
import WidgetKit

struct BudgetStatus: Decodable, Equatable, Sendable {
    struct Category: Decodable, Equatable, Sendable, Hashable { var category: String; var spent: Double; var budget: Double?; var left: Double? }
    var month: String
    var currency: String?
    var monthlyBudget: Double?
    var spent: Double
    var daysLeft: Int?
    var subscriptionsMonthly: Double?
    var categories: [Category]
}

struct Subscription: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var amount: Double
    var currency: String
    var billingCycle: String
    var renewsOn: String?
    var reminderId: UUID?

    /// Cost per month, for the total.
    var monthly: Double {
        switch billingCycle {
        case "weekly": return amount * 52 / 12
        case "quarterly": return amount / 3
        case "yearly": return amount / 12
        default: return amount
        }
    }
}

/// Expenses, budgets, subscriptions and savings goals. Budgets and the currency live in the finance area's config.
@Observable
@MainActor
final class MoneyStore {
    private(set) var status: BudgetStatus?
    private(set) var subscriptions: [Subscription] = []
    var lastError: String?
    /// The budget status couldn't be loaded and there's nothing from earlier to show.
    private(set) var statusFailed = false
    /// Expenses saved while offline (or from Siri) that haven't reached the server yet.
    private(set) var queuedExpenses = 0
    private var client: SupabaseClient?

    func connect(_ client: SupabaseClient?) async {
        self.client = client
        guard let client else { status = nil; subscriptions = []; statusFailed = false; return }
        // Moves past renewals forward and refreshes their reminders.
        let _: Int? = try? await LifeRepository(client: client).rpc("ai_roll_subscriptions")
        await reload()
    }

    /// Bumped by every reload: a slower, older reload (a realtime change, then an expense you added) never
    /// lands its numbers over a newer one's.
    @ObservationIgnored private var reloadGeneration = 0

    func reload() async {
        queuedExpenses = PendingActions.load().pending.filter { $0.kind == .logExpense }.count
        guard let client else { return }
        reloadGeneration += 1
        let generation = reloadGeneration
        let repo = LifeRepository(client: client)
        // A failed fetch keeps what's shown instead of blanking the budget and subscriptions.
        // Results that arrive after a sign-out are dropped.
        if let s: BudgetStatus = try? await repo.rpc("ai_budget_status") {
            guard self.client === client else { return }
            guard MoneyReloadOrder.accepts(generation, latest: reloadGeneration) else { return }
            status = s
            statusFailed = false
            WidgetBridge.updateMoney(WidgetSnapshot.Money.make(spent: s.spent, budget: s.monthlyBudget, currency: s.currency, now: Date()))
        } else if self.client === client, MoneyReloadOrder.accepts(generation, latest: reloadGeneration) {
            // Only matters while nothing is shown: the Money page says so instead of showing $0.
            statusFailed = status == nil
        }
        if let subs: [Subscription] = try? await repo.get("subscriptions", ["select": "id,name,amount,currency,billing_cycle,renews_on,reminder_id", "order": "renews_on.asc.nullslast"]), self.client === client,
           MoneyReloadOrder.accepts(generation, latest: reloadGeneration) { subscriptions = subs }
    }

    @discardableResult
    func addExpense(amount: Double, category: String, note: String?) async -> Bool {
        guard let client else { return false }
        var ok = false
        do {
            let _: JSONValue = try await LifeRepository(client: client).rpc("ai_log_expense", [
                "p_amount": .number(amount), "p_category": .string(category), "p_note": .of(note?.nilIfBlank),
            ])
            lastError = nil
            ok = true
        } catch let error where ChatStore.isOffline(error) {
            // No signal: keep it in the same queue as Siri expenses (sent when the app is back online or
            // reopened; idempotent, so never twice) instead of losing what was typed.
            queueOffline(amount: amount, category: category, note: note)
            lastError = nil
            return true
        } catch { lastError = PlainError.message(error) }
        await reload()
        return ok
    }

    private func queueOffline(amount: Double, category: String, note: String?) {
        let action = WidgetAction(id: WidgetActionDispatch.newId("expense"), kind: .logExpense, amount: amount,
                                  category: category, note: note?.nilIfBlank, createdAt: Date())
        PendingActions.enqueue(action)   // also counts it on the Budget widget right away
        WidgetCenter.shared.reloadTimelines(ofKind: "ForgeBudget")
        queuedExpenses += 1
        // This month's total on the Money page counts it too, until the server's total replaces it.
        if var s = status, MoneyOffline.isThisMonth(s.month, now: Date()) {
            s.spent += amount
            status = s
        }
    }

    @discardableResult
    func saveSubscription(name: String, amount: Double, cycle: String, renewsOn: Date) async -> Bool {
        guard let client else { return false }
        var ok = false
        do {
            let _: JSONValue = try await LifeRepository(client: client).rpc("ai_upsert_subscription", ["p": .object([
                "name": .string(name), "amount": .number(amount), "billing_cycle": .string(cycle), "renews_on": .string(LifeCoding.dayString(renewsOn)),
            ])])
            lastError = nil
            ok = true
        } catch { lastError = PlainError.message(error) }
        await reload()
        return ok
    }

    func delete(_ s: Subscription) async {
        guard let client else { return }
        do {
            let _: JSONValue = try await LifeRepository(client: client).rpc("ai_delete_subscription", ["p_id": .of(s.id)])
            lastError = nil
        } catch { lastError = PlainError.message(error) }   // tell the user instead of silently keeping it
        await reload()
    }

    var subscriptionsMonthly: Double { subscriptions.map(\.monthly).reduce(0, +) }
}

/// Savings goals are items in the finance area with data {"target_amount": 1000, "saved_amount": 250}.
enum Savings {
    static func isGoal(_ item: Item) -> Bool { item.data["target_amount"]?.double != nil }
    static func target(_ item: Item) -> Double { item.data["target_amount"]?.double ?? 0 }
    static func saved(_ item: Item) -> Double { item.data["saved_amount"]?.double ?? 0 }
    static func progress(_ item: Item) -> Double { target(item) > 0 ? min(1, saved(item) / target(item)) : 0 }

    /// Fields to save after adding `amount` (also keeps the item's progress in step).
    static func adding(_ amount: Double, to item: Item) -> Row {
        let saved = max(0, Self.saved(item) + amount)
        // Rounded down, and done only once the whole target is saved (99.6 of 100 isn't done).
        let reached = target(item) > 0 && saved >= target(item)
        let pct = reached ? 100 : target(item) > 0 ? min(99, Int((saved / target(item) * 100).rounded(.down))) : 0
        var fields: Row = ["data": item.data.setting("saved_amount", .number(saved)), "progress": .int(pct)]
        if reached, !item.isDone { fields["status"] = .string("done"); fields["completed_at"] = .of(Date()) }
        if !reached, item.isDone { fields["status"] = .string("in_progress"); fields["completed_at"] = .null }   // money taken back out
        return fields
    }
}

extension String {
    var nilIfBlank: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
    /// A typed amount ("12,50", "12.5", "$1,200") when it is a real number above zero (no "nan", "inf" or negatives).
    var positiveNumber: Double? {
        guard let v = AmountText.number(self), v > 0 else { return nil }
        return v
    }
    /// A typed non-zero real number, negatives allowed (savings withdrawals). No "nan" or "inf".
    var nonZeroNumber: Double? {
        guard let v = AmountText.number(self), v != 0 else { return nil }
        return v
    }
}

/// Reads a typed amount the way people type it: "$12.50", "12,50", "1,200", "1,200.50", "1.200,50", "-20".
enum AmountText {
    static func number(_ raw: String) -> Double? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for sym in ["$", "€", "£", "USD", "usd", " ", "\u{00A0}", "\u{202F}"] { s = s.replacingOccurrences(of: sym, with: "") }
        guard !s.isEmpty else { return nil }
        var negative = false
        if s.hasPrefix("-") || s.hasPrefix("−") { negative = true; s.removeFirst() }
        guard !s.isEmpty, s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }) else { return nil }
        let lastComma = s.lastIndex(of: ","), lastDot = s.lastIndex(of: ".")
        let normalized: String
        switch (lastComma, lastDot) {
        case let (c?, d?):
            // Both: the one that comes last is the decimal mark.
            normalized = c > d ? s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
                               : s.replacingOccurrences(of: ",", with: "")
        case let (c?, nil):
            let groups = s.split(separator: ",", omittingEmptySubsequences: false)
            let after = s[s.index(after: c)...]
            let thousands = groups.count > 2 || (after.count == 3 && !(groups.first ?? "").isEmpty && groups.first != "0")
            normalized = thousands ? s.replacingOccurrences(of: ",", with: "") : s.replacingOccurrences(of: ",", with: ".")
        case (nil, .some):
            // "1.200.000" (dots as thousands): only when every group after the first has three digits.
            let groups = s.split(separator: ".", omittingEmptySubsequences: false)
            if groups.count > 2, !(groups.first ?? "").isEmpty, groups.dropFirst().allSatisfy({ $0.count == 3 }) {
                normalized = s.replacingOccurrences(of: ".", with: "")
            } else {
                normalized = s
            }
        default:
            normalized = s
        }
        guard let v = Double(normalized), v.isFinite else { return nil }
        return negative ? -v : v
    }
}

/// Pure helpers for expenses saved without signal.
enum MoneyOffline {
    /// Whether the budget status's month ("2026-12" or "2026-12-01") is the current one.
    static func isThisMonth(_ month: String, now: Date, calendar: Calendar = .current) -> Bool {
        month.hasPrefix(WidgetSnapshot.Money.monthKey(now, calendar: calendar))
    }

    /// "1 expense waiting to sync", nil when nothing waits.
    static func waitingLine(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return (count == 1 ? "1 expense" : "\(count) expenses") + " saved offline · syncs when you're back online"
    }
}

/// Pure: only the newest reload may write what the Money page shows.
enum MoneyReloadOrder {
    static func accepts(_ generation: Int, latest: Int) -> Bool { generation == latest }
}

extension LifeStore {
    /// The first finance area (expenses land here), created as "Money" on first use.
    func financeArea() async -> Area? {
        if let a = areas.first(where: { $0.kind == "finance" }) { return a }
        return await createArea(name: "Money", kind: "finance", icon: "creditcard", color: "#F2A93B")
    }
}
