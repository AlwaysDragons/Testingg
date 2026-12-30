import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit

// More Live Activities started by the app and drawn by the widget extension (both compile this file):
// a package on its way, a Lawn Bros route day and the next calendar event. Everything shown is worked
// out in the app (LiveActivityText / the controllers in Life/LiveActivity); the widget only draws it.

/// The most urgent package (out for delivery, or shipped and due today). One at a time; `moreCount`
/// says how many others are arriving today too.
struct PackageActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// "Out for delivery", "Shipped", "Delivered".
        var headline: String
        /// "Arriving today", "Expected by 8:00 PM", "Arrives between 10:00 AM–2:00 PM"; nil when unknown.
        var etaText: String?
        /// The carrier's latest line, e.g. "Out for Delivery, Expected Delivery by 9:00pm" (may be nil).
        var detail: String?
        /// 0 Ordered, 1 Shipped, 2 Out for delivery, 3 Delivered.
        var step: Int
        /// Other packages arriving today (shown as "+2 more").
        var moreCount: Int
        var updatedAt: Date
    }
    var orderId: String
    /// Merchant or carrier, e.g. "Amazon" or "USPS".
    var title: String
    /// "AirPods Pro +1", or the tracking tail when no items are known.
    var items: String
    /// "USPS", "UPS", ... ("" when unknown).
    var carrier: String
}

/// A Lawn Bros route day in progress: the next stop, "Job 2 of 5", earned today and a progress bar.
struct RouteDayActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Next stop's customer (first name only) and short address; nil once every job is done.
        var stopName: String?
        var stopAddress: String?
        var service: String?
        /// The job the "Done" button completes (nil when every job is done).
        var currentJobId: String?
        /// 1-based position of the next job and the route's job count.
        var position: Int
        var total: Int
        var done: Int
        /// Price of the jobs completed so far (0 when prices are unknown).
        var earned: Double
        /// Price of every job on the route.
        var expected: Double
        var finished: Bool
    }
    /// "YYYY-MM-DD".
    var day: String
    var startedAt: Date
}

/// "Next up": the next calendar event or timed reminder, from up to an hour before it until it starts.
/// (Named for the older event-only card; a reminder sets `isReminder` and has `end == start`.)
struct EventActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var start: Date
        var end: Date
        var location: String?
    }
    var eventId: String
    var title: String
    var calendarTitle: String
    /// The calendar's color as "#RRGGBB" (nil = Forge blue).
    var colorHex: String?
    /// A Forge reminder rather than a calendar event (nil on activities started by older builds).
    var isReminder: Bool? = nil
}
#endif

/// Pure words and numbers for the Live Activities (unit tested; no ActivityKit needed).
enum LiveActivityText {
    /// The four package steps, in order.
    static let packageSteps = ["Ordered", "Shipped", "Out for delivery", "Delivered"]

    /// "Job 2 of 5"; "5 jobs done" once finished; "No jobs" for an empty route.
    static func jobLine(position: Int, total: Int, finished: Bool) -> String {
        guard total > 0 else { return "No jobs" }
        if finished { return total == 1 ? "1 job done" : "\(total) jobs done" }
        return "Job \(min(max(1, position), total)) of \(total)"
    }

    /// 0...1 through the route's jobs.
    static func routeProgress(done: Int, total: Int) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(done) / Double(total)))
    }

    /// "$120 earned" / "$120 of $300"; nil when nothing on the route has a price (never shows "$0 of $0").
    static func earnedLine(earned: Double, expected: Double) -> String? {
        guard expected.isFinite, expected > 0 else { return earned > 0 ? "\(money(earned)) earned" : nil }
        return "\(money(max(0, earned))) of \(money(expected))"
    }

    /// Whole dollars when round ("$45"), else cents ("$45.50").
    static func money(_ v: Double) -> String {
        let value = v.isFinite ? v : 0
        if value.rounded() == value { return "$" + String(Int(value)) }
        return String(format: "$%.2f", value)
    }

    /// "$33.23 of $47.40" for the shift (cents always; matches the pay screen).
    static func shiftMoney(earned: Double, pay: Double) -> String {
        String(format: "$%.2f of $%.2f", max(0, earned.isFinite ? earned : 0), max(0, pay.isFinite ? pay : 0))
    }

    /// "+2 more" for other packages arriving today; nil for none.
    static func moreLine(_ n: Int) -> String? { n > 0 ? "+\(n) more" : nil }

    /// Clamped step for the 4-step bar.
    static func clampedStep(_ step: Int) -> Int { min(max(0, step), packageSteps.count - 1) }

    /// "h:mm a" in the phone's time zone.
    static func time(_ d: Date, calendar: Calendar = .current) -> String {
        timeFormatter(calendar).string(from: d)
    }

    /// One formatter per calendar + time zone: Live Activity and widget renders call `time` several times
    /// each, and building a DateFormatter every time is slow. Formatting with a shared DateFormatter is
    /// thread-safe; the cache itself is guarded by a lock.
    private static let formatterLock = NSLock()
    private static var formatters: [String: DateFormatter] = [:]
    private static func timeFormatter(_ calendar: Calendar) -> DateFormatter {
        let key = "\(calendar.identifier)|\(calendar.timeZone.identifier)"
        formatterLock.lock()
        defer { formatterLock.unlock() }
        if let f = formatters[key] { return f }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a"
        if formatters.count > 8 { formatters.removeAll() }
        formatters[key] = f
        return f
    }

    /// The event's subtitle: "Room 204 · 10:00–10:50 AM" style, without the location when there is none.
    static func eventSubtitle(location: String?, start: Date, end: Date, calendar: Calendar = .current) -> String {
        let range = timeRange(start, end, calendar: calendar)
        let loc = location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return loc.isEmpty ? range : "\(loc) · \(range)"
    }

    /// "10:00–10:50 AM" (same half of the day) or "11:30 AM–12:20 PM".
    static func timeRange(_ start: Date, _ end: Date, calendar: Calendar = .current) -> String {
        let a = time(start, calendar: calendar), b = time(max(start, end), calendar: calendar)
        let aParts = a.split(separator: " "), bParts = b.split(separator: " ")
        if aParts.count == 2, bParts.count == 2, aParts[1] == bParts[1] { return "\(aParts[0])–\(b)" }
        return "\(a)–\(b)"
    }

    /// Which phase the shift card shows at `now`.
    enum ShiftPhase: Equatable { case upcoming, running, over }
    static func shiftPhase(start: Date, end: Date, now: Date) -> ShiftPhase {
        if now < start { return .upcoming }
        return now < end ? .running : .over
    }
}
