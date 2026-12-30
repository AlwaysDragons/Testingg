import Foundation
import Network
import Observation

/// Whether the phone is online, for one quiet "Offline" line on Home and a reload when the connection
/// comes back. Starts as online; going offline only shows after a short wait (Wi-Fi → cellular blips).
@Observable
@MainActor
final class NetworkStatus {
    static let shared = NetworkStatus()

    private(set) var isOnline = true

    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var pendingOffline: Task<Void, Never>?
    /// Seconds offline before it's shown.
    static let offlineDelay: Double = 2

    private init() {}

    /// Starts watching (once). Called from the app root.
    func start() {
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.update(online: online) }
        }
        m.start(queue: DispatchQueue(label: "forge.network-status", qos: .utility))
        monitor = m
    }

    private func update(online: Bool) {
        pendingOffline?.cancel()
        pendingOffline = nil
        if online {
            if !isOnline { isOnline = true }
            return
        }
        guard isOnline else { return }
        pendingOffline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.offlineDelay))
            guard !Task.isCancelled else { return }
            self?.isOnline = false
        }
    }

    /// Home's line while offline: "Offline · showing what was saved 2 hours ago".
    nonisolated static func offlineLine(lastSynced: Date?, now: Date = Date()) -> String {
        guard let lastSynced else { return "Offline · changes sync when you're back online" }
        if now.timeIntervalSince(lastSynced) < 60 { return "Offline · showing what was saved just now" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return "Offline · showing what was saved " + f.localizedString(for: lastSynced, relativeTo: now)
    }

    /// A reload is worth doing only when the connection comes back (offline → online).
    nonisolated static func shouldReload(wasOnline: Bool, isOnline: Bool) -> Bool { !wasOnline && isOnline }
}
