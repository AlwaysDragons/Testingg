import Foundation

/// Reused fixed-format (en_US_POSIX) date formatters. Creating a DateFormatter is slow, and labels like
/// "Today 4 PM" are built for every row on every redraw, so each format/calendar/time zone is made once.
/// DateFormatter is thread safe for formatting; the lock only guards the dictionary.
enum FormatterCache {
    private static let lock = NSLock()
    private static var cache: [String: DateFormatter] = [:]

    static func posix(_ format: String, calendar: Calendar = .current) -> DateFormatter {
        let key = "\(format)|\(calendar.identifier)|\(calendar.timeZone.identifier)"
        lock.lock()
        defer { lock.unlock() }
        if let f = cache[key] { return f }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = format
        cache[key] = f
        return f
    }
}
