import Foundation

/// What the workout Live Activity shows for the next open set, worked out from the in-progress workout.
/// Pure (unit tested); the app passes the result to `ForgeLiveActivity.updateWorkout(...)`.
struct WorkoutLiveActivityContent: Equatable {
    /// Exercise of the next open set (nil when every set is done).
    var exercise: String?
    /// "140 × 10" as typed, nil when nothing is typed for that set yet (never made up).
    var setText: String?
    /// "Set 2 of 3" (position within its exercise).
    var setLabel: String?
    var nextSetId: UUID?
    var setsDone: Int
    var totalSets: Int

    /// The next set to log, the same one the app's big button would log: the current exercise's first open set,
    /// then the exercises after it, then before it (`LiveWorkoutEngine.nextOpenSetId`).
    static func next(in w: LoggedWorkout) -> WorkoutLiveActivityContent {
        let done = WorkoutLogMath.doneSets(w)
        let total = WorkoutLogMath.totalSets(w)
        if let id = LiveWorkoutEngine.nextOpenSetId(w), let loc = LiveWorkoutEngine.locate(w, setId: id) {
            let e = w.exercises[loc.exercise]
            let i = loc.set
            let s = e.sets[i]
            return WorkoutLiveActivityContent(
                exercise: e.title,
                setText: LiveActivityFormat.setText(weight: s.weightText, reps: s.repsText),
                setLabel: LiveActivityFormat.setLabel(position: i + 1, of: e.sets.count),
                nextSetId: s.id, setsDone: done, totalSets: total)
        }
        return WorkoutLiveActivityContent(exercise: nil, setText: nil, setLabel: nil, nextSetId: nil,
                                          setsDone: done, totalSets: total)
    }

    /// True when `id` is a set in `w` that isn't checked yet: the Lock Screen button logs only such a set,
    /// so a double tap (or a tap on an old banner) never logs twice.
    static func isOpenSet(_ id: UUID, in w: LoggedWorkout?) -> Bool {
        guard let w else { return false }
        return w.exercises.contains { e in e.sets.contains { $0.id == id && !$0.done } }
    }
}

extension ForgeLiveActivity {
    /// Pushes the whole workout state (next open set, counts, rest) to the Live Activity.
    /// `exercise` is the fallback exercise line once every set is done (e.g. the one you're resting after).
    static func updateWorkout(from w: LoggedWorkout, restEndsAt: Date?, exercise: String? = nil) {
        let c = WorkoutLiveActivityContent.next(in: w)
        updateWorkout(exercise: c.exercise ?? exercise, setsDone: c.setsDone, totalSets: c.totalSets,
                      restEndsAt: restEndsAt, setText: c.setText, setLabel: c.setLabel, nextSetId: c.nextSetId)
    }
}

/// App-side work behind the Lock Screen buttons (LogWorkoutSetIntent / AddRestTimeIntent).
@MainActor
enum WorkoutLiveActivityActions {
    /// Logs the set with this id if it's still open; otherwise does nothing (idempotent by set id).
    static func logSet(_ idString: String) {
        guard let id = UUID(uuidString: idString) else { return }
        let session = WorkoutSession.shared
        guard WorkoutLiveActivityContent.isOpenSet(id, in: session.workout) else { return }
        session.logSet(id: id)
    }

    /// Adds (or with a negative value removes) rest time; nothing happens when no rest is running.
    static func addRest(_ seconds: Int) {
        WorkoutSession.shared.adjustRest(by: min(600, max(-600, seconds)))
    }
}
