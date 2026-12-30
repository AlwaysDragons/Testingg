import Foundation

// Round 8 money helpers (pure, no UI): editing the budget in the app, the recent expenses list,
// one-tap "again" expenses and category symbols. Only numbers the user typed or logged are used.

/// The finance area's budget config: {"monthly_budget": 2000, "budgets": {"food": 400}}.
enum BudgetPlan {
    /// Category budgets from an area config, lowercased names, positive amounts only.
    static func categoryBudgets(_ config: JSONValue) -> [String: Double] {
        var out: [String: Double] = [:]
        for (k, v) in config["budgets"]?.object ?? [:] {
            let name = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !name.isEmpty, let d = v.double, d > 0, d.isFinite { out[name] = d }
        }
        return out
    }

    static func monthly(_ config: JSONValue) -> Double? {
        guard let d = config["monthly_budget"]?.double, d > 0, d.isFinite else { return nil }
        return d
    }

    /// A copy of `base` with the monthly budget and category budgets replaced. A nil or non-positive amount
    /// removes that budget. Every other config key (currency, hero metric, lock, ...) is kept as it was.
    static func config(_ base: JSONValue, monthly: Double?, categories: [String: Double?]) -> JSONValue {
        var o = base.object
        if let m = monthly, m > 0, m.isFinite { o["monthly_budget"] = .number(m) } else { o.removeValue(forKey: "monthly_budget") }
        var budgets: [String: JSONValue] = [:]
        for (k, v) in categories {
            let name = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !name.isEmpty, let v, v > 0, v.isFinite else { continue }
            budgets[name] = .number(v)
        }
        if budgets.isEmpty { o.removeValue(forKey: "budgets") } else { o["budgets"] = .object(budgets) }
        return .object(o)
    }

    /// How much the category budgets add up to past the monthly budget (nil when they fit or either is missing).
    static func overAllocated(monthly: Double?, categories: [String: Double]) -> Double? {
        guard let monthly, monthly > 0 else { return nil }
        let sum = categories.values.filter { $0 > 0 && $0.isFinite }.reduce(0, +)
        return sum > monthly + 0.005 ? sum - monthly : nil
    }

    /// "Set a budget" when none is set, "Edit budget" otherwise.
    static func buttonTitle(monthly: Double?, categories: [String: Double]) -> String {
        monthly == nil && categories.isEmpty ? "Set a budget" : "Edit budget"
    }
}

/// An expense as the Money page lists it (built from an "expense" metric).
struct RecentExpense: Identifiable, Equatable, Sendable {
    var id: UUID
    var amount: Double
    var category: String
    var note: String?
    var date: Date
}

/// A past expense offered as one tap in the Add expense sheet ("Coffee · $5.50").
struct ExpenseAgain: Identifiable, Equatable, Sendable {
    var amount: Double
    var category: String
    var note: String?
    var uses: Int
    var id: String { "\(category)|\(note?.lowercased() ?? "")|\(amount)" }
    /// The chip's words: the note when there is one, else the category.
    var title: String { (note?.nilIfBlank ?? category).prefix(1).uppercased() + String((note?.nilIfBlank ?? category).dropFirst()) }
}

enum RecentExpenses {
    /// This month's expenses, newest first, at most `limit`. Non-finite or non-positive amounts are left out.
    static func thisMonth(_ all: [RecentExpense], now: Date, calendar: Calendar = .current, limit: Int = 6) -> [RecentExpense] {
        all.filter { $0.amount > 0 && $0.amount.isFinite && calendar.isDate($0.date, equalTo: now, toGranularity: .month) && $0.date <= now.addingTimeInterval(60) }
            .sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date }
            .prefix(limit).map { $0 }
    }

    /// How many expenses this month in all (for "See all 14").
    static func countThisMonth(_ all: [RecentExpense], now: Date, calendar: Calendar = .current) -> Int {
        all.filter { $0.amount > 0 && $0.amount.isFinite && calendar.isDate($0.date, equalTo: now, toGranularity: .month) }.count
    }

    /// "Today 9:14 AM", "Yesterday", "Mon", "Dec 3".
    static func dayLabel(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return "Today " + date.formatted(.dateTime.hour().minute())
        }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) { return "Yesterday" }
        let start = calendar.startOfDay(for: now)
        if let weekAgo = calendar.date(byAdding: .day, value: -6, to: start), date >= weekAgo {
            return date.formatted(.dateTime.weekday(.abbreviated))
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// The expenses logged most often in the last `days` days (same category, note and amount), at least twice,
    /// most used first, then most recent. These become one-tap chips; nothing is saved until Save.
    static func again(_ all: [RecentExpense], now: Date, days: Int = 60, limit: Int = 4) -> [ExpenseAgain] {
        let since = now.addingTimeInterval(-Double(days) * 86_400)
        var groups: [String: (again: ExpenseAgain, last: Date)] = [:]
        for e in all where e.date >= since && e.date <= now.addingTimeInterval(60) && e.amount > 0 && e.amount.isFinite {
            let rounded = (e.amount * 100).rounded() / 100
            let note = e.note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
            let key = "\(e.category.lowercased())|\(note?.lowercased() ?? "")|\(rounded)"
            if var g = groups[key] {
                g.again.uses += 1
                if e.date > g.last { g.last = e.date; g.again.note = note }
                groups[key] = g
            } else {
                groups[key] = (ExpenseAgain(amount: rounded, category: e.category.lowercased(), note: note, uses: 1), e.date)
            }
        }
        return groups.values.filter { $0.again.uses >= 2 }
            .sorted { $0.again.uses != $1.again.uses ? $0.again.uses > $1.again.uses : $0.last > $1.last }
            .prefix(limit).map(\.again)
    }

    /// A typed amount back in the field: "5.5" → "5.50", "12" → "12".
    static func amountText(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.2f", v)
    }
}

/// SF Symbols for expense categories (anything unknown gets a tag).
enum ExpenseCategory {
    static func symbol(_ category: String) -> String {
        switch category.lowercased() {
        case "food", "eating out", "restaurants", "dining": return "fork.knife"
        case "coffee": return "cup.and.saucer"
        case "groceries", "grocery": return "cart"
        case "transport", "gas", "fuel", "car": return "car"
        case "fun", "entertainment": return "sparkles"
        case "home", "rent": return "house"
        case "bills", "utilities": return "doc.text"
        case "health", "gym", "fitness": return "heart"
        case "shopping", "clothes": return "bag"
        case "school", "books", "education": return "book"
        case "gifts", "gift": return "gift"
        case "subscriptions": return "repeat"
        case "lawn bros", "business", "work": return "briefcase"
        default: return "tag"
        }
    }
}
