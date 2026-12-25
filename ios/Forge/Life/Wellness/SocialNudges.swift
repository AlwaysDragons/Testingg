import Foundation
import Observation

/// "Haven't seen Jake in 23 days (usually every 10)". For each person: how often you usually see
/// them (median gap between logged hangouts), or their own "keep in touch every N days" setting,
/// else 21 days; flags people well past it. Pure math here; `SocialNudgeStore` loads the data.
enum SocialNudges {
    static let defaultEvery = 21
    /// History-based rhythm needs at least this many hangouts (two gaps), else it's noise.
    static let minHangoutsForRhythm = 3
    static let snoozeDays = 7

    enum Source: Equatable { case history, setting, fallback }

    struct Nudge: Identifiable, Equatable {
        var id: UUID { personId }
        let personId: UUID
        let name: String
        let daysSince: Int
        let every: Int
        let source: Source
        let phone: String?

        /// "Haven't seen Jake in 23 days (usually every 10)"
        var line: String {
            let why: String
            switch source {
            case .history: why = "usually every \(every)"
            case .setting: why = "you wanted every \(every)"
            case .fallback: why = "default every \(every)"
            }
            return "Haven't seen \(name) in \(daysSince) days (\(why))"
        }

        /// Prefilled text for Messages. Never sent by the app.
        var draft: String { "Hey \(name.components(separatedBy: " ").first ?? name), been a while. Want to hang out this week?" }
    }

    /// Whole days between two dates by calendar day.
    static func days(from a: Date, to b: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: b)).day ?? 0
    }

    /// Median gap in days between distinct hangout days; nil with fewer than `minHangoutsForRhythm` days.
    static func medianGap(_ dates: [Date], calendar: Calendar = .current) -> Double? {
        let ds = Array(Set(dates.map { calendar.startOfDay(for: $0) })).sorted()
        guard ds.count >= minHangoutsForRhythm else { return nil }
        let gaps = zip(ds, ds.dropFirst()).map { Double(days(from: $0, to: $1, calendar: calendar)) }.sorted()
        let n = gaps.count
        return n % 2 == 1 ? gaps[n / 2] : (gaps[n / 2 - 1] + gaps[n / 2]) / 2
    }

    /// How often you see someone: history beats the setting beats the default.
    static func expectedEvery(hangouts: [Date], setting: Int?, calendar: Calendar = .current) -> (days: Int, source: Source) {
        if let m = medianGap(hangouts, calendar: calendar) { return (max(1, Int(m.rounded())), .history) }
        if let s = setting, s > 0 { return (s, .setting) }
        return (defaultEvery, .fallback)
    }

    /// Overdue? A setting or default is a hard line. A history rhythm needs 1.5× and at least 3 extra
    /// days, so someone you see every 2 days isn't flagged on day 3.
    static func isOverdue(daysSince: Int, every: Int, source: Source) -> Bool {
        switch source {
        case .history: return Double(daysSince) >= Double(every) * 1.5 && daysSince >= every + 3
        case .setting, .fallback: return daysSince > every
        }
    }

    /// One person. Needs at least one hangout (we can't say "haven't seen" without a last time).
    static func nudge(personId: UUID, name: String, phone: String?, hangouts: [Date], setting: Int?, snoozedUntil: Date?,
                      now: Date = Date(), calendar: Calendar = .current) -> Nudge? {
        if let until = snoozedUntil, until > now { return nil }
        guard let last = hangouts.max() else { return nil }
        let since = days(from: last, to: now, calendar: calendar)
        let e = expectedEvery(hangouts: hangouts, setting: setting, calendar: calendar)
        guard isOverdue(daysSince: since, every: e.days, source: e.source) else { return nil }
        return Nudge(personId: personId, name: name, daysSince: since, every: e.days, source: e.source, phone: phone)
    }

    /// Everyone overdue, most overdue (relative to their rhythm) first.
    static func nudges(people: [Person], hangouts: [UUID: [Date]], snoozes: [UUID: Date], now: Date = Date(), calendar: Calendar = .current) -> [Nudge] {
        people.compactMap { p in
            nudge(personId: p.id, name: p.name, phone: p.phone, hangouts: hangouts[p.id] ?? [], setting: p.contactEveryDays,
                  snoozedUntil: snoozes[p.id], now: now, calendar: calendar)
        }
        .sorted { Double($0.daysSince) / Double(max(1, $0.every)) > Double($1.daysSince) / Double(max(1, $1.every)) }
    }

    /// sms: URL that opens Messages with the text filled in. The user presses send, never the app.
    static func messagesURL(phone: String?, body: String) -> URL? {
        let digits = (phone ?? "").filter { $0.isNumber || $0 == "+" }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: " .,?-'")
        let encoded = (body.addingPercentEncoding(withAllowedCharacters: allowed) ?? "").replacingOccurrences(of: " ", with: "%20")
        return URL(string: "sms:\(digits)&body=\(encoded)")
    }

    // MARK: Snooze (this device)

    private static let snoozeKey = "social.catchup.snoozed"

    static func loadSnoozes(defaults: UserDefaults = .standard) -> [UUID: Date] {
        let raw = defaults.dictionary(forKey: snoozeKey) as? [String: Double] ?? [:]
        var out: [UUID: Date] = [:]
        for (k, v) in raw { if let id = UUID(uuidString: k) { out[id] = Date(timeIntervalSince1970: v) } }
        return out
    }

    static func snooze(_ id: UUID, now: Date = Date(), defaults: UserDefaults = .standard) {
        var raw = defaults.dictionary(forKey: snoozeKey) as? [String: Double] ?? [:]
        raw = raw.filter { $0.value > now.timeIntervalSince1970 }   // drop expired ones
        raw[id.uuidString] = now.addingTimeInterval(Double(snoozeDays) * 86_400).timeIntervalSince1970
        defaults.set(raw, forKey: snoozeKey)
    }
}

/// One row of `interactions` (hangouts only).
private struct SocialHangoutRow: Decodable, Sendable { var personId: UUID; var happenedAt: Date }

/// Loads hangouts (table `interactions`, kind = hangout) and computes catch-up nudges.
@Observable
@MainActor
final class SocialNudgeStore {
    private(set) var nudges: [SocialNudges.Nudge] = []
    private(set) var loaded = false

    nonisolated static func hangouts(client: SupabaseClient) async -> [UUID: [Date]]? {
        let since = Calendar.current.date(byAdding: .day, value: -400, to: Date()) ?? Date()
        let rows: [SocialHangoutRow]? = try? await LifeRepository(client: client).getAll("interactions", [
            "select": "person_id,happened_at", "kind": "eq.hangout",
            "happened_at": "gte." + ISO8601DateFormatter().string(from: since), "order": "happened_at.desc,id.asc",
        ], max: 5000)
        guard let rows else { return nil }
        return Dictionary(grouping: rows, by: \.personId).mapValues { $0.map(\.happenedAt) }
    }

    /// One shared list: refreshed at launch (LifeRootView) and after logging from the Catch up card.
    static let shared = SocialNudgeStore()

    /// Reload nudges; with `settings`, also (re)schedule the weekly notification from the same data.
    func reload(client: SupabaseClient?, people: [Person], settings: UserSettings? = nil, scheduleNotification: Bool = false) async {
        guard let client else { nudges = []; return }
        guard let map = await Self.hangouts(client: client) else { return }   // offline: keep what's shown
        nudges = SocialNudges.nudges(people: people, hangouts: map, snoozes: SocialNudges.loadSnoozes())
        loaded = true
        if scheduleNotification { await Self.scheduleWeekly(nudges, settings: settings) }
    }

    func snooze(_ n: SocialNudges.Nudge) {
        SocialNudges.snooze(n.personId)
        nudges.removeAll { $0.personId == n.personId }
    }

    static let notificationId = "social.catchup"

    /// One local notification on Sunday 5 pm naming who's most overdue. It's a single non-repeating
    /// request that each launch replaces, so it fires at most once a week. Only when notifications
    /// are on and already allowed (never asks for permission here).
    static func scheduleWeekly(_ list: [SocialNudges.Nudge], settings: UserSettings?) async {
        let n = NotificationScheduler.shared
        guard settings?.notificationsEnabled ?? false, let first = list.first else { n.cancel(ids: [notificationId]); return }
        guard await n.isAuthorized() else { return }
        let more = list.count > 1 ? " and \(list.count - 1) more" : ""
        await n.schedule(id: notificationId, title: "Catch up", body: first.line + more + ".",
                         at: DateComponents(hour: 17, minute: 0, weekday: 1), repeats: false)
    }
}
