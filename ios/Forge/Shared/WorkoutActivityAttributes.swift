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
        // Added for the interactive Lock Screen (G-4). Optional so states saved by older builds still
        // decode (a missing key decodes as nil).
        /// "Set 2 of 3" for the next open set.
        var setLabel: String?
        /// "140 × 10" for the next open set, as typed; nil when nothing is typed yet.
        var setText: String?
        /// The next open set's id (UUID string): the "Log set" button logs exactly this set.
        var nextSetId: String?
        /// When the current rest began, for the rest progress bar.
        var restStartedAt: Date?

        init(exercise: String?, setsDone: Int, totalSets: Int, restEndsAt: Date?,
             setLabel: String? = nil, setText: String? = nil, nextSetId: String? = nil, restStartedAt: Date? = nil) {
            self.exercise = exercise
            self.setsDone = setsDone
            self.totalSets = totalSets
            self.restEndsAt = restEndsAt
            self.setLabel = setLabel
            self.setText = setText
            self.nextSetId = nextSetId
            self.restStartedAt = restStartedAt
        }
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
        guard t > 0 else { return done > 0 ? (done == 1 ? "1 set" : "\(done) sets") : "No sets" }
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

    /// "Set 2 of 3" for the set at 1-based `position` among `count`; nil when either is out of range.
    static func setLabel(position: Int, of count: Int) -> String? {
        guard count > 0, position >= 1, position <= count else { return nil }
        return "Set \(position) of \(count)"
    }

    /// "140 × 10" from what's typed; "140" or "10 reps" when only one is typed; nil when neither is.
    static func setText(weight: String, reps: String) -> String? {
        let w = weight.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = reps.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (w.isEmpty, r.isEmpty) {
        case (false, false): return "\(w) × \(r)"
        case (false, true): return w
        case (true, false): return r == "1" ? "1 rep" : "\(r) reps"
        case (true, true): return nil
        }
    }

    /// The whole numbers in a label, in order ("Set 2 of 3" → [2, 3]).
    static func numbers(in label: String?) -> [Int] {
        guard let label else { return [] }
        return label.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    }

    /// Dynamic Island compact form: "Set 2 of 3" → "Set 2/3"; nil when the label has no number.
    static func compactSetLabel(_ label: String?) -> String? {
        let n = numbers(in: label)
        if n.count >= 2 { return "Set \(n[0])/\(n[1])" }
        if let first = n.first { return "Set \(first)" }
        return nil
    }

    /// Title of the log button: "Set 2 of 3" → "Log set 2"; "Log set" without a number.
    static func logButtonTitle(_ label: String?) -> String {
        if let first = numbers(in: label).first { return "Log set \(first)" }
        return "Log set"
    }

    /// When the current rest started. Keeps the earlier start while the same rest is only being
    /// lengthened or shortened (+15 s: same sets done, earlier rest still running); a new rest starts now.
    static func restStart(previousStart: Date?, previousEnd: Date?, previousSetsDone: Int?,
                          newEnd: Date?, newSetsDone: Int, now: Date = Date()) -> Date? {
        guard let end = newEnd, end > now else { return nil }
        if let start = previousStart, let prevEnd = previousEnd, prevEnd > now,
           previousSetsDone == newSetsDone, start <= now {
            return start
        }
        return now
    }

    /// A valid rest range for the progress bar, or nil when it can't be drawn (missing or reversed).
    static func restRange(start: Date?, end: Date?) -> ClosedRange<Date>? {
        guard let s = start, let e = end, e > s else { return nil }
        return s...e
    }

    /// A safe countdown range: `now...end`, collapsed to `now...now` once `end` is past (a reversed range traps).
    static func countdownRange(to end: Date, now: Date = Date()) -> ClosedRange<Date> {
        now...max(now, end)
    }
}
