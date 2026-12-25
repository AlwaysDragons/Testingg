import Foundation

/// Per-signal status for anywhere a health value is shown: "as of Oct 29" when a reading is old, and
/// what most likely fixes a missing or stale signal. Pure: no HealthKit, no UI.
enum HealthSignalAdvice {
    enum Action: Hashable {
        case openHealth     // x-apple-health://
        case openSettings   // UIApplication.openSettingsURLString (Forge's own page, which links to Health access)
        case logWeighIn     // the existing weigh-in sheet
    }

    struct Advice: Hashable {
        let message: String
        let actions: [Action]
    }

    /// "Oct 29", or "Oct 29, 2025" when the date is in another year than `now`.
    static func shortDate(_ date: Date, now: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = calendar.component(.year, from: date) == calendar.component(.year, from: now) ? "MMM d" : "MMM d, yyyy"
        return f.string(from: date)
    }

    /// "as of Oct 29" for a reading that isn't current; nil for a current reading or no reading.
    static func asOf(_ s: HealthStatus.Signal, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard !s.isFresh, let d = s.latestDate else { return nil }
        return "as of " + shortDate(d, now: now, calendar: calendar)
    }

    /// The age line for any reading: nil when current, "as of Oct 29" when old, "No data" when never received.
    static func ageLabel(_ s: HealthStatus.Signal, now: Date = Date(), calendar: Calendar = .current) -> String? {
        if s.isFresh && s.latestValue != nil { return nil }
        return asOf(s, now: now, calendar: calendar) ?? "No data"
    }

    /// Same as `ageLabel` for a bare date (readiness inputs): "as of Oct 29" or "never".
    static func lastReading(_ date: Date?, isFresh: Bool, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date else { return "never" }
        return (isFresh ? "last reading " : "as of ") + shortDate(date, now: now, calendar: calendar)
    }

    static let watchMessage = "These come from Apple Watch. Wear it and open the Health app to sync."
    static let sleepFix = "Turn on Sleep in the Health app or allow Sleep for Forge in Settings › Health › Data Access › Forge."

    /// What to do about a signal with no current reading; nil when the reading is current.
    static func advice(_ s: HealthStatus.Signal, now: Date = Date(), calendar: Calendar = .current) -> Advice? {
        if s.isFresh && s.latestValue != nil { return nil }
        let since = s.latestDate.map { shortDate($0, now: now, calendar: calendar) }
        switch s.metric {
        case "hrv", "resting_hr":
            return Advice(message: watchMessage, actions: [.openHealth])
        case "sleep_hours":
            let lead = since.map { "No sleep data since \($0)." } ?? "No sleep data."
            return Advice(message: lead + " " + sleepFix, actions: [.openHealth, .openSettings])
        case "bodyweight":
            return Advice(message: since.map { "Last weigh-in \($0) — log one" } ?? "No weigh-ins yet — log one", actions: [.logWeighIn])
        default:
            let lead = since.map { "No \(s.name.lowercased()) since \($0)." } ?? "No \(s.name.lowercased()) yet."
            return Advice(message: lead + " This comes from iPhone or Apple Watch. Open the Health app to sync, or allow it for Forge in Settings › Health › Data Access › Forge.",
                          actions: [.openHealth, .openSettings])
        }
    }

    struct Group: Identifiable, Hashable {
        var id: String { signals.map(\.metric).joined(separator: ",") }
        let advice: Advice
        let signals: [HealthStatus.Signal]
    }

    /// Missing or stale signals grouped by identical advice (HRV and resting HR share one line), in first-seen order.
    static func groups(_ signals: [HealthStatus.Signal], now: Date = Date(), calendar: Calendar = .current) -> [Group] {
        var order: [Advice] = []
        var bySame: [Advice: [HealthStatus.Signal]] = [:]
        for s in signals {
            guard let a = advice(s, now: now, calendar: calendar) else { continue }
            if bySame[a] == nil { order.append(a) }
            bySame[a, default: []].append(s)
        }
        return order.map { Group(advice: $0, signals: bySame[$0] ?? []) }
    }
}
