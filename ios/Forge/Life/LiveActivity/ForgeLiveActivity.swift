import Foundation

/// STUB (workout logger branch): the "live-activity" agent owns the real implementation of this file.
/// At merge, keep theirs and drop this one. Signatures match the shared contract.
@MainActor enum ForgeLiveActivity {
    static func startWorkout(title: String, startedAt: Date) {}
    static func updateWorkout(exercise: String?, setsDone: Int, totalSets: Int, restEndsAt: Date?) {}
    static func endWorkout() {}
}
