import Foundation

/// "Export my data": everything the dashboard has loaded, as one JSON file to share or save.
/// Read-only; API keys are never included (they live in the Keychain, not in these stores).
enum DataExport {
    private struct Payload: Encodable {
        var exported: Date
        var areas: [Area]
        var items: [Item]
        var logs: [LogEntry]
        var metrics: [Metric]
        var reminders: [Reminder]
        var checkins: [Checkin]
        var people: [Person]
    }

    @MainActor static func write(store: LifeStore, everyday: EverydayStore, admin: AdminStore, now: Date = Date()) -> URL? {
        let payload = Payload(exported: now, areas: store.areas, items: store.items, logs: store.logs, metrics: store.metrics,
                              reminders: store.reminders, checkins: everyday.checkins, people: admin.people)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return nil }
        let name = "Forge export \(LifeCoding.dayString(now)).json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do { try data.write(to: url, options: .atomic) } catch { return nil }
        return url
    }
}
