import Foundation

/// The last loaded dashboard, saved on device so a launch without signal still shows your day
/// (replaced by fresh data as soon as it loads). Tied to the account that saved it; removed on sign-out.
enum LifeCache {
    struct Snapshot: Codable, Sendable {
        var userId: String
        var saved: Date
        var areas: [Area]
        var items: [Item]
        var logs: [LogEntry]
        var metrics: [Metric]
        var reminders: [Reminder]
        var settings: UserSettings?
    }

    private static var url: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("life-cache.json")
    }

    /// The saved dashboard, only if it belongs to this account.
    static func load(userId: String) -> Snapshot? {
        guard let url, let data = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(Snapshot.self, from: data), s.userId == userId else { return nil }
        return s
    }

    static func save(_ s: Snapshot) {
        guard let url, let data = try? JSONEncoder().encode(s) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func clear() {
        if let url { try? FileManager.default.removeItem(at: url) }
    }
}
