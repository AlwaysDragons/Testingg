import AppIntents
import Foundation

// Buttons on the workout Live Activity (Lock Screen and Dynamic Island). Both the app and the widget
// extension compile this file. As LiveActivityIntents they run in the app's process, so the app's
// perform() does the work; in the extension (WIDGET) perform() does nothing.

/// "Log set 2": checks off exactly the set the banner showed. Logging is by set id, so tapping twice,
/// or tapping an out-of-date banner, never logs a set twice.
struct LogWorkoutSetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log workout set"
    static let isDiscoverable = false

    @Parameter(title: "Set") var setId: String

    init() {}
    init(setId: String) { self.setId = setId }

    func perform() async throws -> some IntentResult {
        #if !WIDGET
        await WorkoutLiveActivityActions.logSet(setId)
        #endif
        return .result()
    }
}

/// "+15": adds rest time to the running rest timer.
struct AddRestTimeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add rest time"
    static let isDiscoverable = false

    @Parameter(title: "Seconds", default: 15) var seconds: Int

    init() {}
    init(seconds: Int) { self.seconds = seconds }

    func perform() async throws -> some IntentResult {
        #if !WIDGET
        await WorkoutLiveActivityActions.addRest(seconds)
        #endif
        return .result()
    }
}
