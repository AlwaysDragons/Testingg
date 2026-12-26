import AppIntents
import Foundation

// Buttons on the route day Live Activity. Both the app and the widget extension compile this file; as a
// LiveActivityIntent it runs in the app's process, so the app's perform() does the work. In the
// extension (WIDGET) perform() does nothing.

/// "Done": marks exactly the job the banner showed as completed. By job id, and only while that job is
/// still open on the route, so tapping twice (or tapping an old banner) never completes a different job.
struct CompleteRouteJobIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Complete route job"
    static let isDiscoverable = false

    @Parameter(title: "Job") var jobId: String

    init() {}
    init(jobId: String) { self.jobId = jobId }

    func perform() async throws -> some IntentResult {
        #if !WIDGET
        await RouteDayActivityController.shared.complete(jobId: jobId)
        #endif
        return .result()
    }
}
