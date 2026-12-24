import Foundation

/// Money coming in this month, from what the app already knows (never guessed):
/// YMCA paychecks whose payday has come this month (gross, estimated from Calendar shifts; see
/// Life/Paycheck) and Lawn Bros jobs marked completed this month (read-only, from LawnBrosStore).
/// Net = income − expenses, only when expenses are known.
enum MoneyIncome {
    struct Line: Identifiable, Equatable, Sendable {
        var id: String
        var label: String
        var amount: Double
        /// Where the number comes from, shown under it.
        var source: String
        /// Extra context ("Next $412.50 on Dec 31").
        var detail: String?
    }

    struct Month: Equatable, Sendable {
        var lines: [Line] = []
        var income: Double { lines.reduce(0) { $0 + $1.amount } }
        /// Expenses this month; nil when not tracked.
        var expenses: Double?
        var net: Double? { expenses.map { income - $0 } }
        var isEmpty: Bool { lines.isEmpty }
    }

    /// YMCA paychecks paid this month (payday this month, on or before today) and the next one still
    /// to come this month. Each period counts once. Nil when no paycheck falls in this month.
    static func ymcaLine(_ estimates: [PaycheckEstimate], now: Date, calendar: Calendar = .current) -> Line? {
        let today = calendar.startOfDay(for: now)
        var seen: Set<PayPeriod> = []
        let inMonth = estimates.filter { e in
            guard calendar.isDate(e.payday, equalTo: now, toGranularity: .month), !seen.contains(e.period) else { return false }
            seen.insert(e.period)
            return true
        }
        guard !inMonth.isEmpty else { return nil }
        let paid = inMonth.filter { calendar.startOfDay(for: $0.payday) <= today }.sorted { $0.payday < $1.payday }
        let upcoming = inMonth.filter { calendar.startOfDay(for: $0.payday) > today }.min { $0.payday < $1.payday }
        let day: (Date) -> String = { NextWorkout.shortDate($0, calendar: calendar) }
        let paidText = paid.isEmpty ? "No payday yet this month" : "Paid " + paid.map { day($0.payday) }.joined(separator: ", ")
        return Line(id: "ymca", label: "YMCA pay", amount: paid.reduce(0) { $0 + $1.gross },
                    source: paidText + " · gross, estimated from Calendar shifts",
                    detail: upcoming.map { "Next \(PaycheckLogic.money($0.gross)) on \(day($0.payday))" })
    }

    /// Lawn Bros jobs marked completed with a date in this month (`month` is "YYYY-MM").
    static func lawnBrosLine(_ jobs: [LBJob], month: String) -> Line {
        let done = jobs.filter { $0.status == "completed" && $0.date.hasPrefix(month) }
        return Line(id: "lawnbros", label: "Lawn Bros", amount: done.reduce(0) { $0 + $1.price },
                    source: "\(done.count) completed \(done.count == 1 ? "job" : "jobs") · from Lawn Bros")
    }

    /// The month's income lines. `paychecks` nil = no Calendar access; `lawnJobs` nil = not signed in to Lawn Bros.
    static func month(paychecks: [PaycheckEstimate]?, lawnJobs: [LBJob]?, expenses: Double?,
                      now: Date = Date(), calendar: Calendar = .current) -> Month {
        var m = Month(expenses: expenses)
        if let paychecks, let y = ymcaLine(paychecks, now: now, calendar: calendar) { m.lines.append(y) }
        if let lawnJobs { m.lines.append(lawnBrosLine(lawnJobs, month: String(LawnBrosLogic.day(now, calendar: calendar).prefix(7)))) }
        return m
    }

    /// This month from the live stores (YMCA only with Calendar access, Lawn Bros only when signed in).
    @MainActor
    static func current(expenses: Double?, now: Date = Date()) -> Month {
        let pay = PaycheckStore.shared
        let paychecks: [PaycheckEstimate]? = pay.authorized ? ([pay.next, pay.following].compactMap { $0 } + pay.recent) : nil
        let lb = LawnBrosStore.shared
        return month(paychecks: paychecks, lawnJobs: lb.isSignedIn ? lb.jobs : nil, expenses: expenses, now: now)
    }
}
