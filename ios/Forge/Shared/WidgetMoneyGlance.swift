import Foundation

// This month's spending for the Budget widget, Siri and Home: copied from the budget status the app
// already loads (`ai_budget_status`), never estimated. Shared by the app and the widget extension.

extension WidgetSnapshot {
    struct Money: Codable, Equatable, Sendable {
        /// "2026-12": the month these numbers are for, in the phone's calendar when they were loaded.
        var month: String
        var currency: String
        var spent: Double
        /// Monthly budget from the Money area; nil when none is set.
        var budget: Double?
        /// Ids of queued expenses (Siri, Shortcuts) already counted in `spent`, so one is never added twice.
        /// Nil in numbers straight from the server.
        var queued: [String]? = nil

        static func monthKey(_ date: Date, calendar: Calendar = .current) -> String {
            let c = calendar.dateComponents([.year, .month], from: date)
            return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
        }

        /// From the loaded budget status. Nil for junk (negative or non-finite spending).
        static func make(spent: Double, budget: Double?, currency: String?, now: Date, calendar: Calendar = .current) -> Money? {
            guard spent.isFinite, spent >= 0 else { return nil }
            let b = budget.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let code = currency?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return Money(month: monthKey(now, calendar: calendar), currency: (code?.count == 3 ? code : nil) ?? "USD", spent: spent, budget: b)
        }

        /// Last month's numbers are not this month's: widgets and Siri say so instead of showing them.
        func isCurrent(at date: Date, calendar: Calendar = .current) -> Bool { month == Self.monthKey(date, calendar: calendar) }

        /// Budget minus spent (negative when over). Nil without a budget.
        var left: Double? { budget.map { $0 - spent } }
        var isOver: Bool { (left ?? 0) < 0 }

        /// Share of the budget used, 0...1 (capped so a gauge never overflows). Nil without a budget.
        var used: Double? { budget.map { min(1, max(0, spent / $0)) } }

        /// Days left in the month, today included.
        static func daysLeft(at date: Date, calendar: Calendar = .current) -> Int {
            let day = calendar.component(.day, from: date)
            let days = calendar.range(of: .day, in: .month, for: date)?.count ?? 30
            return max(1, days - day + 1)
        }

        /// What's left per remaining day; nil without a budget or once it's used up.
        func perDay(at date: Date, calendar: Calendar = .current) -> Double? {
            guard let left, left > 0 else { return nil }
            return left / Double(Self.daysLeft(at: date, calendar: calendar))
        }
    }
}

/// Words for the money glance (widget lines, Siri, Home). Whole units on small surfaces.
enum MoneyGlanceText {
    static func amount(_ v: Double, _ currency: String, cents: Bool = false, locale: Locale = .current) -> String {
        v.formatted(.currency(code: currency).precision(.fractionLength(cents ? 2 : 0)).locale(locale))
    }

    /// "$412 left", "$38 over", or "$1,088 spent" without a budget.
    static func headline(_ m: WidgetSnapshot.Money, locale: Locale = .current) -> String {
        guard let left = m.left else { return amount(m.spent, m.currency, locale: locale) + " spent" }
        return left < 0 ? amount(-left, m.currency, locale: locale) + " over" : amount(left, m.currency, locale: locale) + " left"
    }

    /// "$29 a day · 14 days left", "of $1,500 · 14 days left", "this month".
    static func detail(_ m: WidgetSnapshot.Money, at date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let days = WidgetSnapshot.Money.daysLeft(at: date, calendar: calendar)
        let daysText = days == 1 ? "last day" : "\(days) days left"
        guard let budget = m.budget else { return "this month" }
        if let d = m.perDay(at: date, calendar: calendar) { return amount(d, m.currency, locale: locale) + " a day · " + daysText }
        return "of " + amount(budget, m.currency, locale: locale) + " · " + daysText
    }

    /// One short Home fact: "$29/day left", "Budget: $38 over". Nil without a budget.
    static func homeFact(_ m: WidgetSnapshot.Money?, at date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard let m, m.isCurrent(at: date, calendar: calendar), let left = m.left else { return nil }
        if left < 0 { return "Budget: " + amount(-left, m.currency, locale: locale) + " over" }
        guard let d = m.perDay(at: date, calendar: calendar) else { return "Budget used up" }
        return amount(d, m.currency, locale: locale) + "/day left"
    }

    static let stale = "Open Forge once so it can load this month's spending."

    /// What Siri says for "How's my budget".
    static func siri(_ m: WidgetSnapshot.Money?, at date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let m, m.isCurrent(at: date, calendar: calendar) else { return stale }
        let spent = amount(m.spent, m.currency, locale: locale)
        guard let budget = m.budget, let left = m.left else { return "You've spent \(spent) so far this month. No monthly budget is set." }
        let head = "You've spent \(spent) of your \(amount(budget, m.currency, locale: locale)) budget this month."
        if left < 0 { return head + " That's \(amount(-left, m.currency, locale: locale)) over." }
        let days = WidgetSnapshot.Money.daysLeft(at: date, calendar: calendar)
        guard let d = m.perDay(at: date, calendar: calendar) else { return head + " The budget is used up." }
        let forDays = days == 1 ? "for today" : "a day for \(days) days"
        return head + " \(amount(left, m.currency, locale: locale)) left, about \(amount(d, m.currency, locale: locale)) \(forDays)."
    }
}

/// What Siri says after "Log an expense": the amount in the budget's currency, then what's left this month
/// (from the snapshot, which already counts this expense). Never a guessed total.
enum ExpenseSiriText {
    static func logged(amount: Double, category: String, money m: WidgetSnapshot.Money?, at date: Date,
                       calendar: Calendar = .current, locale: Locale = .current) -> String {
        let current = m.flatMap { $0.isCurrent(at: date, calendar: calendar) ? $0 : nil }
        let shown = current.map { MoneyGlanceText.amount(amount, $0.currency, cents: amount.rounded() != amount, locale: locale) }
            ?? amount.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
        let head = "Logged \(shown) for \(category)."
        guard let current, let left = current.left else { return head }
        if left < 0 { return head + " That's " + MoneyGlanceText.amount(-left, current.currency, locale: locale) + " over budget this month." }
        return head + " " + MoneyGlanceText.amount(left, current.currency, locale: locale) + " left this month."
    }
}

/// What Siri says for "When's my next paycheck" (from the snapshot's YMCA estimate; gross, never guessed taxes).
enum PaycheckSiriText {
    static let noCalendar = "Allow Calendar in Forge, under YMCA pay, so I can estimate your paycheck."
    static let stale = "Open Forge once so it can update your paycheck estimate."

    static func next(_ p: WidgetSnapshot.Paycheck?, updated: Date?, at date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let updated else { return stale }
        guard let p else { return noCalendar }
        let today = calendar.startOfDay(for: date)
        guard calendar.startOfDay(for: p.date) >= today, date.timeIntervalSince(updated) <= 24 * 60 * 60 else { return stale }
        let gross = MoneyGlanceText.amount(p.gross, "USD", cents: true, locale: locale)
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: p.date)).day ?? 0
        let dayText: String
        switch days {
        case 0: dayText = "today"
        case 1: dayText = "tomorrow"
        default:
            let f = DateFormatter()
            f.locale = locale
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.setLocalizedDateFormatFromTemplate(days < 7 ? "EEEE" : "EEEEMMMMd")
            dayText = "on " + f.string(from: p.date)
        }
        let left = p.remaining(at: date) ?? 0
        if left > 0, let earned = p.earned(at: date) {
            let shifts = left == 1 ? "1 shift" : "\(left) shifts"
            return "About \(gross) gross \(dayText), if you work your \(shifts) left. \(MoneyGlanceText.amount(earned, "USD", cents: true, locale: locale)) earned so far."
        }
        var line = "About \(gross) gross \(dayText), from \(p.shifts == 1 ? "1 shift" : "\(p.shifts) shifts")."
        if let take = p.takeHome { line += " Take-home about \(MoneyGlanceText.amount(take, "USD", cents: true, locale: locale))." }
        return line
    }
}

/// The Apple Watch's money and freshness lines, from the same snapshot as the widgets. Pure.
enum WatchGlanceText {
    /// "Budget: $412 left" for this month only (nil without a budget, while Money is locked, or last month's).
    static func budget(_ m: WidgetSnapshot.Money?, at date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard let m, m.isCurrent(at: date, calendar: calendar), m.budget != nil else { return nil }
        return "Budget: " + MoneyGlanceText.headline(m, locale: locale)
    }

    /// "Payday today ~$413", "Payday Fri ~$413", "Payday Jan 15 ~$413". Nil once the payday is past,
    /// with nothing to pay, or from a day-old snapshot.
    static func payday(_ p: WidgetSnapshot.Paycheck?, updated: Date, at date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard let p, p.gross > 0, date.timeIntervalSince(updated) <= 24 * 60 * 60 else { return nil }
        let today = calendar.startOfDay(for: date)
        let day = calendar.startOfDay(for: p.date)
        guard day >= today, let days = calendar.dateComponents([.day], from: today, to: day).day else { return nil }
        let when: String
        switch days {
        case 0: when = "today"
        case 1: when = "tomorrow"
        default:
            let f = DateFormatter()
            f.locale = locale
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.setLocalizedDateFormatFromTemplate(days < 7 ? "EEE" : "MMMd")
            when = f.string(from: p.date)
        }
        return "Payday \(when) ~" + MoneyGlanceText.amount(p.gross, "USD", locale: locale)
    }

    /// "Updated 3 hr ago" once the snapshot is an hour old (the phone hasn't sent a newer one); nil before.
    static func updated(_ updated: Date, at date: Date) -> String? {
        let age = date.timeIntervalSince(updated)
        guard age >= 60 * 60 else { return nil }
        let hours = Int(age / 3600)
        if hours < 24 { return "Updated \(hours) hr ago" }
        let days = hours / 24
        return days == 1 ? "Updated yesterday" : "Updated \(days) days ago"
    }
}
