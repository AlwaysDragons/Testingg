import Foundation

/// The next push / pull / legs day, chosen from your actual Hevy history (read-only).
/// The existing planner (`RecoveryPlanner`) prefers a weekday pattern and only looks back 21 days,
/// so it can keep saying "Push day" while legs haven't been trained for a month. This picks the
/// split trained least recently, flags anything skipped 7+ days, and says why in one line.
/// Pure: the caller passes how an exercise maps to a muscle group (`MuscleResolver.primary`).
enum NextWorkout {
    static let splits: [TrainingCategory] = [.push, .pull, .legs]
    /// Days without a split after which it counts as skipped.
    static let skipDays = 7

    struct Suggestion: Equatable, Sendable {
        var focus: TrainingCategory
        /// When this split was last trained; nil when it's not in the history at all.
        var lastTrained: Date?
        var daysSince: Int?
        /// Not trained for `skipDays` or more (or never).
        var skipped: Bool
        /// "Last trained Nov 18 · 36 days ago" / "Last trained Dec 20" / "Not in your Hevy history".
        var detail: String
        /// Last date of each split that appears in the history.
        var lastByCategory: [TrainingCategory: Date]

        /// "Legs: last trained Nov 18 · 36 days ago".
        var reason: String { "\(focus.display): " + detail.prefix(1).lowercased() + detail.dropFirst() }
    }

    /// The splits one session trained: its main one (most working sets) plus any other split with at
    /// least half as many sets (an upper or full-body day counts for each). Core, cardio and
    /// unknown exercises don't count. A session with no recognised exercises falls back to its title
    /// ("Leg day", "Pull A").
    static func categories(of w: HevyWorkout, primary: (HevyExercise) -> MuscleGroup) -> Set<TrainingCategory> {
        var counts: [TrainingCategory: Int] = [:]
        for e in w.exercises {
            let c = primary(e).category
            guard splits.contains(c) else { continue }
            counts[c, default: 0] += max(1, e.workingSets.count)
        }
        if let top = counts.values.max(), top > 0 {
            return Set(counts.filter { $0.value * 2 >= top }.keys)
        }
        let t = w.title.lowercased()
        if t.contains("leg") || t.contains("lower") { return [.legs] }
        if t.contains("push") { return [.push] }
        if t.contains("pull") { return [.pull] }
        return []
    }

    /// When each split was last trained, over the whole history (no look-back limit), up to `now`.
    static func lastTrained(_ workouts: [HevyWorkout], primary: (HevyExercise) -> MuscleGroup, now: Date) -> [TrainingCategory: Date] {
        var out: [TrainingCategory: Date] = [:]
        for w in workouts where w.startTime <= now {
            for c in categories(of: w, primary: primary) where (out[c] ?? .distantPast) < w.startTime {
                out[c] = w.startTime
            }
        }
        return out
    }

    /// The split to train next: the one trained least recently (a split missing from the history
    /// comes first). Ties go push, pull, legs. Nil when the history has no push/pull/legs sessions.
    static func suggest(workouts: [HevyWorkout], primary: (HevyExercise) -> MuscleGroup,
                        now: Date = Date(), calendar: Calendar = .current) -> Suggestion? {
        let last = lastTrained(workouts, primary: primary, now: now)
        guard !last.isEmpty else { return nil }
        guard let focus = splits.min(by: { (last[$0] ?? .distantPast) < (last[$1] ?? .distantPast) }) else { return nil }
        guard let date = last[focus] else {
            return Suggestion(focus: focus, lastTrained: nil, daysSince: nil, skipped: true,
                              detail: "Not in your Hevy history", lastByCategory: last)
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        let skipped = days >= skipDays
        let detail = "Last trained " + shortDate(date, calendar: calendar) + (skipped ? " · \(days) days ago" : "")
        return Suggestion(focus: focus, lastTrained: date, daysSince: days, skipped: skipped, detail: detail, lastByCategory: last)
    }

    /// "Nov 18" in the calendar's time zone.
    static func shortDate(_ d: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d"
        return f.string(from: d)
    }
}

extension AppModel {
    /// Next push / pull / legs day from the Hevy history (see `NextWorkout`). Nil without such sessions.
    var nextWorkout: NextWorkout.Suggestion? {
        let resolver = self.resolver
        return NextWorkout.suggest(workouts: countedWorkouts, primary: { resolver.primary($0) })
    }
}
