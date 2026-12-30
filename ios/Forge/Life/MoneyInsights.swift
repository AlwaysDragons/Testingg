import Foundation

/// Month-to-date money math from numbers the app already has (never guessed): spending pace,
/// what's left per day, where the money went, and what subscriptions cost a year.
enum MoneyInsights {
    // MARK: Pace

    /// Days into the month before a projection shows (two days of spending says little).
    static let minDaysForPace = 3

    /// Spending at this rate for the whole month: spent ÷ days so far × days in the month.
    /// Nil early in the month or when nothing is spent.
    static func projected(spent: Double, now: Date, calendar: Calendar = .current) -> Double? {
        let day = calendar.component(.day, from: now)
        guard spent > 0, spent.isFinite, day >= minDaysForPace,
              let days = calendar.range(of: .day, in: .month, for: now)?.count else { return nil }
        return spent / Double(day) * Double(days)
    }

    /// What's left of the budget per remaining day (today counts). Nil without a budget or once it's used up.
    static func perDayLeft(budget: Double?, spent: Double, daysLeft: Int?) -> Double? {
        guard let budget, budget > 0, spent < budget else { return nil }
        return (budget - spent) / Double(max(1, daysLeft ?? 1))
    }

    /// One calm line under the month's total: "On pace for $1,240 · $32 a day left".
    static func paceLine(spent: Double, budget: Double?, daysLeft: Int?, now: Date, calendar: Calendar = .current,
                         money: (Double) -> String) -> String? {
        var parts: [String] = []
        if let p = projected(spent: spent, now: now, calendar: calendar) {
            parts.append("On pace for " + money(p))
        }
        if let d = perDayLeft(budget: budget, spent: spent, daysLeft: daysLeft) {
            parts.append(money(d) + " a day left")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// True when the projection runs past the budget (and the month isn't already over it).
    static func onPaceToOverspend(spent: Double, budget: Double?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let budget, budget > 0, spent <= budget, let p = projected(spent: spent, now: now, calendar: calendar) else { return false }
        return p > budget
    }

    // MARK: Where it went

    struct Slice: Identifiable, Equatable, Sendable {
        var category: String
        var spent: Double
        /// Share of the month's spending, 0...1.
        var share: Double
        var id: String { category }
    }

    /// Categories by spend, biggest first. Past `limit`, the rest fold into "other" (merged with an
    /// existing "other" category), so the list never runs long. Categories with nothing spent are left out.
    static func breakdown(_ categories: [BudgetStatus.Category], limit: Int = 5) -> [Slice] {
        var byName: [String: Double] = [:]
        for c in categories where c.spent > 0 && c.spent.isFinite {
            byName[c.category.lowercased(), default: 0] += c.spent
        }
        let total = byName.values.reduce(0, +)
        guard total > 0 else { return [] }
        var sorted = byName.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        if sorted.count > limit {
            let keep = max(1, limit - 1)
            var head = Array(sorted.prefix(keep))
            let restTotal = sorted.dropFirst(keep).reduce(0) { $0 + $1.value }
            if let i = head.firstIndex(where: { $0.key == "other" }) {
                head[i] = (key: "other", value: head[i].value + restTotal)
            } else {
                head.append((key: "other", value: restTotal))
            }
            sorted = head.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        }
        return sorted.map { Slice(category: $0.key, spent: $0.value, share: $0.value / total) }
    }

    // MARK: Subscriptions

    /// Cost per year across subscriptions in one currency (others are left out, never converted).
    static func yearly(_ subs: [Subscription], currency: String) -> Double {
        subs.filter { $0.currency.caseInsensitiveCompare(currency) == .orderedSame }.reduce(0) { $0 + $1.monthly * 12 }
    }

    /// Subscriptions renewing from today through `days` ahead, soonest first.
    static func renewingSoon(_ subs: [Subscription], within days: Int = 7, now: Date, calendar: Calendar = .current) -> [Subscription] {
        let start = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: days, to: start) else { return [] }
        return subs.compactMap { s -> (Subscription, Date)? in
            guard let d = s.renewsOn.flatMap(LifeCoding.parse) else { return nil }
            let day = calendar.startOfDay(for: d)
            return day >= start && day <= end ? (s, day) : nil
        }
        .sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.name < $1.0.name }
        .map { $0.0 }
    }
}
