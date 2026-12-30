import Foundation

/// The YMCA pay line in the chat's phone context, so "when do I get paid / how much is my next check" is answered
/// with the same estimate Home and the pay screen show (PaycheckStore: shifts from the iPhone Calendar × your rate).
/// Gross only, plus take-home when you entered a %; never a guessed tax. Pure, so it's unit-tested.
enum ChatPayContext {
    /// "YMCA pay (estimate from the shifts calendar, same as Home): next payday Fri, Jan 2: $412.50 gross, 30 h,
    /// 7 shifts, take-home $350; then Fri, Jan 16: $120 so far (8 h, 2 shifts)". Nil without an estimate.
    static func line(next: PaycheckEstimate?, following: PaycheckEstimate?, now: Date, calendar: Calendar = .current) -> String? {
        guard let next, next.gross > 0 || !next.shifts.isEmpty else { return nil }
        var s = "YMCA pay (estimate from the shifts calendar, same as Home): next payday \(day(next.payday, now: now, calendar: calendar)): "
            + "\(money(next.gross)) gross, \(hours(next.hours)), \(shifts(next.shifts.count))"
        if let t = next.takeHome, t > 0 { s += ", take-home \(money(t))" }
        if let f = following, f.payday > next.payday, f.gross > 0 {
            s += "; then \(day(f.payday, now: now, calendar: calendar)): \(money(f.gross)) so far (\(hours(f.hours)), \(shifts(f.shifts.count)))"
        }
        return s
    }

    /// "today", "tomorrow", "Fri, Jan 2".
    static func day(_ d: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: d)).day ?? 99
        if days == 0 { return "today" }
        if days == 1 { return "tomorrow" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "EEE, MMM d"
        return f.string(from: d)
    }

    /// "$412.50", "$400" (whole dollars without cents).
    static func money(_ v: Double) -> String {
        let cents = (v * 100).rounded()
        if cents.truncatingRemainder(dividingBy: 100) == 0 { return "$" + String(Int(cents / 100)) }
        return String(format: "$%.2f", cents / 100)
    }

    static func hours(_ h: Double) -> String {
        let r = (h * 10).rounded() / 10
        return (r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)) + " h"
    }

    static func shifts(_ n: Int) -> String { n == 1 ? "1 shift" : "\(n) shifts" }
}

extension LifeTabs {
    /// The pay line, unless Money is locked with Face ID (the same rule Home uses for its pay row).
    @MainActor
    static func payContextLine(store: LifeStore, areaLock: AreaLock?) -> String? {
        let locked = store.areas.first(where: { $0.kind == "finance" }).map { !(areaLock?.isOpen($0) ?? !AreaLock.isLocked($0)) } ?? false
        guard !locked else { return nil }
        let pay = PaycheckStore.shared
        return ChatPayContext.line(next: pay.next, following: pay.following, now: Date())
    }
}
