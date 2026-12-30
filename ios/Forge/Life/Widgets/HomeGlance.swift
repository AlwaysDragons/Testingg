import Foundation

/// Extra live numbers for Home's top card, so "how am I doing?" covers money and pay too
/// ("$29/day left", "Payday Fri ~$412"). Same numbers as the Money area and YMCA pay; never guessed.
enum HomeGlance {
    /// Paydays this many days ahead (or today) get a fact.
    static let paydayWindow = 3

    /// "Payday today ~$412", "Payday tomorrow ~$412", "Payday Fri ~$412". Nil when payday is further off,
    /// already past, or the estimate is $0.
    static func paydayFact(payday: Date, gross: Double, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard gross > 0, gross.isFinite else { return nil }
        let today = calendar.startOfDay(for: now)
        guard let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: payday)).day,
              (0...paydayWindow).contains(days) else { return nil }
        let when: String
        switch days {
        case 0: when = "today"
        case 1: when = "tomorrow"
        default:
            let f = DateFormatter()
            f.locale = locale
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.setLocalizedDateFormatFromTemplate("EEE")
            when = f.string(from: payday)
        }
        return "Payday \(when) ~" + MoneyGlanceText.amount(gross, "USD", locale: locale)
    }

    /// The facts line: the existing gym/task facts first, then money, then payday; at most `limit`
    /// so the line stays one glance long.
    static func facts(base: [String], money: String?, payday: String?, limit: Int = 4) -> [String] {
        Array((base + [money, payday].compactMap { $0 }).prefix(limit))
    }
}
