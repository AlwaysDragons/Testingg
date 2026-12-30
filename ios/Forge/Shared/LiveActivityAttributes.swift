import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit

// Live Activities started by the app and drawn by the widget extension (both compile this file).

/// A YMCA shift in progress: time left and pay earned so far. Started by the app when a shift from the
/// YMCA pay settings is running; pay is the app's estimate for the shift, spread evenly over its length.
struct ShiftActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Earned so far at `asOf` (the app refreshes it whenever it runs).
        var earned: Double
        var asOf: Date
    }
    var shiftId: String
    var jobName: String
    var start: Date
    var end: Date
    /// Estimated gross pay for the whole shift.
    var pay: Double
}

/// A Lawn Bros job timer, started and stopped from the job screen (or stopped from the Live Activity).
struct LawnJobActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var startedAt: Date
        /// "Next: Sarah · 10:30 AM" / "Last job today"; nil when unknown (older states decode without it).
        var nextJob: String? = nil
    }
    var jobId: String
    /// First name only (customer details stay off the Lock Screen when locked).
    var customer: String
    var service: String
    /// Job price, shown privacy-sensitive; nil when unknown (older activities decode without it).
    var price: Double? = nil
}
#endif
