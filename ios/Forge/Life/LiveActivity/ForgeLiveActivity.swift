import ActivityKit
import Foundation

/// The in-progress workout Live Activity (Lock Screen + Dynamic Island), drawn by WorkoutLiveActivity in the
/// widget extension. Started from the app only (no push server). In the phone-only build there is no widget
/// extension, so the system simply shows nothing; these calls stay safe no-ops in effect.
@MainActor
enum ForgeLiveActivity {
    /// Bumped on every update so a stale "rest over" clean-up never overwrites a newer state.
    private static var revision = 0
    /// Bumped by start and end only (updates leave it alone), so a start still ending older activities
    /// requests its own only if no newer start or end came meanwhile.
    private static var lifecycle = 0

    /// Whether a workout Live Activity is showing.
    static var isWorkoutRunning: Bool { current != nil }

    private static var current: Activity<WorkoutActivityAttributes>? {
        Activity<WorkoutActivityAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale }
    }

    /// Starts the workout activity, ending any earlier one (e.g. left over from a killed app).
    static func startWorkout(title: String, startedAt: Date) {
        revision += 1
        lifecycle += 1
        let mine = lifecycle
        lastRestStart = nil
        lastRestEnd = nil
        lastSetsDone = nil
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let attrs = WorkoutActivityAttributes(title: name.isEmpty ? "Workout" : name, startedAt: startedAt)
        let state = WorkoutActivityAttributes.ContentState(exercise: nil, setsDone: 0, totalSets: 0, restEndsAt: nil)
        Task { @MainActor in
            // Read the list here, not before the Task: a second start (or an end) in between must see the
            // activity an earlier start requested, or two banners show and one never ends.
            for a in Activity<WorkoutActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            // A newer start or an end came while the old ones were ending: that call wins.
            guard lifecycle == mine else { return }
            guard ActivityAuthorizationInfo().areActivitiesEnabled, LiveActivityPrefs.isOn(.workout) else { return }
            _ = try? Activity.request(attributes: attrs, content: ActivityContent(state: state, staleDate: nil))
        }
    }

    /// When the rest on screen began, and the state it belonged to (for the rest progress bar).
    private static var lastRestStart: Date?
    private static var lastRestEnd: Date?
    private static var lastSetsDone: Int?

    /// Updates exercise, set count and rest timer. Pass `restEndsAt` while resting, nil otherwise.
    /// Kept for older callers: the Lock Screen then shows no weight × reps and no Log set button.
    static func updateWorkout(exercise: String?, setsDone: Int, totalSets: Int, restEndsAt: Date?) {
        updateWorkout(exercise: exercise, setsDone: setsDone, totalSets: totalSets, restEndsAt: restEndsAt,
                      setText: nil, setLabel: nil, nextSetId: nil)
    }

    /// Full update for the interactive Lock Screen: `setText` ("140 × 10"), `setLabel` ("Set 2 of 3") and
    /// `nextSetId` (the set the Log set button logs) describe the next open set; nil hides each.
    static func updateWorkout(exercise: String?, setsDone: Int, totalSets: Int, restEndsAt: Date?,
                              setText: String?, setLabel: String?, nextSetId: UUID?) {
        let now = Date()
        let rest = LiveActivityFormat.isResting(restEndsAt: restEndsAt, now: now) ? restEndsAt : nil
        let done = max(0, setsDone)
        let restStart = LiveActivityFormat.restStart(previousStart: lastRestStart, previousEnd: lastRestEnd,
                                                     previousSetsDone: lastSetsDone, newEnd: rest,
                                                     newSetsDone: done, now: now)
        lastRestStart = restStart
        lastRestEnd = rest
        lastSetsDone = done
        guard let activity = current else { return }
        revision += 1
        let mine = revision
        let state = WorkoutActivityAttributes.ContentState(
            exercise: exercise, setsDone: done, totalSets: max(0, totalSets), restEndsAt: rest,
            setLabel: setLabel, setText: setText, nextSetId: nextSetId?.uuidString, restStartedAt: restStart)
        // staleDate = rest end makes the system redraw when the rest is over, even with Forge suspended.
        Task { await activity.update(ActivityContent(state: state, staleDate: rest)) }
        // Best effort: if Forge is still running when the rest ends, clear the countdown.
        if let end = rest {
            let wait = UInt64(max(0, end.timeIntervalSinceNow) * 1_000_000_000)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: wait)
                guard revision == mine, let a = current else { return }
                var cleared = state
                cleared.restEndsAt = nil
                cleared.restStartedAt = nil
                await a.update(ActivityContent(state: cleared, staleDate: nil))
            }
        }
    }

    /// Ends a workout banner left behind with no workout being logged (Forge was killed between finishing
    /// and ending it, or the workout was finished on another path). Called on every widget snapshot write.
    static func endOrphan(workoutActive: Bool) {
        guard !workoutActive, isWorkoutRunning else { return }
        endWorkout()
    }

    /// Ends every workout activity (finish or discard). Bumping `revision` also stops a start that is
    /// still ending older activities from requesting a new one afterwards (`lifecycle`).
    static func endWorkout() {
        revision += 1
        lifecycle += 1
        lastRestStart = nil
        lastRestEnd = nil
        lastSetsDone = nil
        Task { @MainActor in
            for a in Activity<WorkoutActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
