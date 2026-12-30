import Foundation

/// Round 8: today's date under Home's greeting ("Wednesday, December 30"), like the iPhone Lock Screen.
/// The late-night "First up" line takes its place when there is one.
enum HomeDateLine {
    static func text(_ now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        return f.string(from: now)
    }
}
