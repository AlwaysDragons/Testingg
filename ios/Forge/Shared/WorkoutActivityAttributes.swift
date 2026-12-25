import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit

// The in-progress workout Live Activity: started by the app (ForgeLiveActivity), drawn by the widget
// extension (WorkoutLiveActivity). Both targets compile this file (Forge/Shared).

struct WorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Exercise being worked on now, if any.
        var exercise: String?
        var setsDone: Int
        var totalSets: Int
        /// When the current rest timer runs out; nil while not resting.
        var restEndsAt: Date?
    }
    /// Routine / workout name, e.g. "Push day".
    var title: String
    var startedAt: Date
}
#endif

/// Pure formatting for the workout and job Live Activities (unit tested; no ActivityKit needed).
enum LiveActivityFormat {
    /// "3/12 sets", clamped so done never shows above total or below zero. "No sets" with nothing planned.
    static func setsLabel(done: Int, total: Int) -> String {
        let t = max(0, total)
        guard t > 0 else { return done > 0 ? "\(max(0, done)) sets" : "No sets" }
        return "\(min(max(0, done), t))/\(t) sets"
    }

    /// 0...1 progress through the planned sets (0 when none are planned).
    static func setsProgress(done: Int, total: Int) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(done) / Double(total)))
    }

    /// True while a rest timer is still running at `now`.
    static func isResting(restEndsAt: Date?, now: Date = Date()) -> Bool {
        guard let end = restEndsAt else { return false }
        return end > now
    }

    /// Seconds of rest left at `now` (0 when not resting or already over).
    static func restRemaining(restEndsAt: Date?, now: Date = Date()) -> TimeInterval {
        guard let end = restEndsAt else { return 0 }
        return max(0, end.timeIntervalSince(now))
    }

    /// The exercise line: trimmed name, or a fallback when none is set.
    static func exerciseLine(_ exercise: String?) -> String {
        let s = exercise?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return s.isEmpty ? "Workout in progress" : s
    }

    /// A positive job price for the Lawn Bros timer, or nil when unknown / zero (never shows "$0").
    static func jobPrice(_ price: Double?) -> Double? {
        guard let p = price, p.isFinite, p > 0 else { return nil }
        return p
    }

    /// A safe countdown range: `now...end`, collapsed to `now...now` once `end` is past (a reversed range traps).
    static func countdownRange(to end: Date, now: Date = Date()) -> ClosedRange<Date> {
        now...max(now, end)
    }
}
