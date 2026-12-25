import SwiftUI

/// Re-reads Apple Health when the app comes to the foreground, at most every 15 minutes, and reloads
/// the time-in-bed sleep fallback after every Apple Health read (whoever started it).
///
/// With Hevy connected the root view already runs `refreshAll` (Hevy + Health) on every foreground;
/// this covers Health without Hevy, and is harmless alongside (`refreshAll` ignores a second call while syncing).
/// Background delivery (HKObserverQuery) is not used: the app has no
/// `com.apple.developer.healthkit.background-delivery` entitlement.
enum HealthAutoRefresh {
    static let interval: TimeInterval = 15 * 60

    /// Due when neither the last attempt nor the last successful Health read is within `interval`.
    static func isDue(lastAttempt: Date?, lastRead: Date?, now: Date = Date(), interval: TimeInterval = interval) -> Bool {
        let last = [lastAttempt, lastRead].compactMap { $0 }.max()
        guard let last else { return true }
        return now.timeIntervalSince(last) >= interval
    }

    /// In memory: a failed read (no access) shouldn't retry on every foreground.
    @MainActor static var lastAttempt: Date?
}

@MainActor
private struct HealthAutoRefreshModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .task { await SleepInBedStore.shared.reload() }
            .onChange(of: phase) { _, new in
                if new == .active { refreshIfDue() }
            }
            .onChange(of: model.health.lastUpdated) { _, _ in
                Task { await SleepInBedStore.shared.reload() }
            }
    }

    private func refreshIfDue() {
        // Hevy users already refresh on foreground; demo data stays until the user syncs; and Health
        // access is never asked for out of context (only once Apple Health has been read before).
        guard !model.hasHevy, !model.demoMode, model.health.lastUpdated != nil, !model.isSyncing,
              HealthAutoRefresh.isDue(lastAttempt: HealthAutoRefresh.lastAttempt, lastRead: model.health.lastUpdated) else { return }
        HealthAutoRefresh.lastAttempt = Date()
        Task { await model.refreshAll() }
    }
}

extension View {
    /// Foreground Apple Health refresh (15-minute throttle) and the sleep time-in-bed fallback.
    func healthAutoRefresh() -> some View { modifier(HealthAutoRefreshModifier()) }
}
