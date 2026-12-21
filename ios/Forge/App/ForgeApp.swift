import SwiftUI

@main
struct ForgeApp: App {
    @UIApplicationDelegateAdaptor(ForgeAppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            // Life dashboard is the root; the original RootView tabs open from the Gym area (LegacyForgeView).
            LifeRootView()
                .environment(model)
        }
        // Prepares the daily briefing shortly before its notification (Phase 6).
        .backgroundTask(.appRefresh(BriefingService.taskId)) { await BriefingService.backgroundRefresh() }
    }
}

/// Registers the notification delegate at launch: a reminder's Done / Snooze button can launch the app
/// in the background with no window, and iOS only delivers the action to a delegate set by then.
final class ForgeAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MainActor.assumeIsolated { NotificationScheduler.shared.install() }
        return true
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView {
            DashboardView().tabItem { Label("Today", systemImage: "bolt.heart.fill") }
            TrainingView().tabItem { Label("Training", systemImage: "dumbbell.fill") }
            RecoveryView().tabItem { Label("Recovery", systemImage: "drop.fill") }
            CoachView().tabItem { Label("Coach", systemImage: "sparkles") }
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
        .task { if model.hasHevy { await model.refreshAll() } }
        .onChange(of: phase) { _, new in
            if new == .active, model.hasHevy { Task { await model.refreshAll() } }
        }
        .cloudSync()
    }
}
