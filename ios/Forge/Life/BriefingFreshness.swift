import SwiftUI

/// Keeps the AI briefing from going stale during the day. The briefing is fetched once a day; by
/// 10 AM it could still say tasks were waiting "before the 8:00 Learn and Play". It's regenerated
/// when what it was written from changes: an event today starts or ends, a to-do or reminder is
/// completed, or the time of day moves (morning → afternoon → evening). Debounced and rate-limited.
enum BriefingFreshness {
    /// Minimum time between automatic regenerations.
    static let cooldown: TimeInterval = 5 * 60
    private static let keyKey = "life.briefing.freshnessKey"
    private static let lastAutoKey = "life.briefing.lastAutoRefresh"

    /// Same buckets as the greeting: late night, morning, afternoon, evening.
    static func bucket(_ now: Date, calendar: Calendar = .current) -> Int {
        switch calendar.component(.hour, from: now) {
        case 0..<5: return 0
        case 5..<12: return 1
        case 12..<17: return 2
        default: return 3
        }
    }

    /// What the briefing depends on, as one string: changes exactly when it should be rewritten.
    /// `events` nil = no calendar data (then only time of day and completions count). Pure.
    /// `workouts`: how many workouts are logged (a saved workout changes the gym line). Open reminders count by
    /// id + due time + status, so adding, rescheduling or snoozing one rewrites the briefing too.
    static func key(now: Date, events: [CalEvent]?, items: [Item], reminders: [Reminder], workouts: Int = 0,
                    calendar: Calendar = .current) -> String {
        let dayStart = calendar.startOfDay(for: now)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? now.addingTimeInterval(86_400)
        let timed = (events ?? []).filter { !$0.isAllDay && $0.start < dayEnd && $0.end > dayStart }
        let started = timed.filter { $0.start <= now }.count
        let ended = timed.filter { $0.end <= now }.count
        let doneItems = items.filter { item in item.completedAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false }.count
        let doneReminders = reminders.filter { r in r.completedAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false }.count
        return "\(LifeCoding.dayString(now, calendar: calendar))|t\(bucket(now, calendar: calendar))|e\(started).\(ended)|d\(doneItems).\(doneReminders)"
            + "|w\(workouts)|r\(openRemindersHash(reminders))"
    }

    /// A stable hash (FNV-1a, same on every launch, unlike `Hasher`) of the open reminders' id, due time and status.
    static func openRemindersHash(_ reminders: [Reminder]) -> String {
        let parts = reminders.filter { !$0.isDone }
            .map { r in "\(r.id.uuidString)@\(r.remindAt.map { Int($0.timeIntervalSince1970) } ?? -1)#\(r.syncStatus == "pending_delete" ? "x" : "o")" }
            .sorted()
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in parts.joined(separator: ",").utf8 {
            h ^= UInt64(byte)
            h = h &* 0x0000_0100_0000_01b3
        }
        return String(h, radix: 16)
    }

    /// Whether a briefing written at `stored` is out of date now. A missing key (first run of this build)
    /// isn't treated as stale: the caller records the current key instead of refetching.
    static func isStale(stored: String?, current: String) -> Bool {
        guard let stored else { return false }
        return stored != current
    }

    /// A key from an earlier day: the daily fetch makes today's briefing, so it's only re-recorded.
    static func isFromAnotherDay(stored: String?, current: String) -> Bool {
        guard let stored else { return false }
        return stored.split(separator: "|").first != current.split(separator: "|").first
    }

    /// A briefing written in an earlier part of the day (morning vs evening), or before one of today's events
    /// started or ended, talks about the past ("before your 8 AM"). One with no write time counts as outdated.
    static func isOutdated(createdAt: Date?, now: Date, events: [CalEvent]?, calendar: Calendar = .current) -> Bool {
        guard let createdAt else { return true }
        if !calendar.isDate(createdAt, inSameDayAs: now) || bucket(createdAt, calendar: calendar) != bucket(now, calendar: calendar) { return true }
        return (events ?? []).contains { e in
            !e.isAllDay && ((e.start > createdAt && e.start <= now) || (e.end > createdAt && e.end <= now))
        }
    }

    /// Whether enough time passed since the last automatic regeneration.
    static func cooledDown(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= cooldown
    }

    static func storedKey(_ defaults: UserDefaults = .standard) -> String? { defaults.string(forKey: keyKey) }
    static func setStoredKey(_ key: String, _ defaults: UserDefaults = .standard) { defaults.set(key, forKey: keyKey) }
    static func lastAuto(_ defaults: UserDefaults = .standard) -> Date? { defaults.object(forKey: lastAutoKey) as? Date }
    static func setLastAuto(_ date: Date, _ defaults: UserDefaults = .standard) { defaults.set(date, forKey: lastAutoKey) }
}

extension BriefingService {
    /// Regenerates today's briefing when its inputs changed since it was written (see `BriefingFreshness`).
    /// No-op without a briefing for today (the daily `refreshIfNeeded` covers that), while one is loading,
    /// or within the cooldown (the next check after it picks the change up).
    func refreshIfStale(key: String, client: SupabaseClient?, deviceContext: String?, events: [CalEvent]? = nil, now: Date = Date()) async {
        guard client != nil, let entry = today, !isLoading else { return }
        let stored = BriefingFreshness.storedKey()
        let outdated = BriefingFreshness.isOutdated(createdAt: entry.createdAt, now: now, events: events)
        let keyChanged = stored != nil && !BriefingFreshness.isFromAnotherDay(stored: stored, current: key)
            && BriefingFreshness.isStale(stored: stored, current: key)
        guard outdated || keyChanged else { BriefingFreshness.setStoredKey(key); return }
        guard BriefingFreshness.cooledDown(last: BriefingFreshness.lastAuto(), now: now) else { return }
        BriefingFreshness.setLastAuto(now)
        await refreshIfNeeded(client, deviceContext: deviceContext, force: true)
        // Record the key only once a briefing exists for it; a failed fetch is retried after the cooldown.
        // (`today` still holds the older briefing after a failure, so check the failure, not just `today`.)
        if today != nil, lastFailure == nil { BriefingFreshness.setStoredKey(key) }
    }
}

/// Attach to Home: checks the briefing's freshness every minute and right after data changes.
struct BriefingAutoRefresh: ViewModifier {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(CloudSync.self) private var cloud
    @Environment(BriefingService.self) private var briefing
    @Environment(CalendarService.self) private var calendar
    @Environment(AdminStore.self) private var admin
    @Environment(AreaLock.self) private var areaLock
    @Environment(\.scenePhase) private var phase
    @State private var tick = Date()

    private var key: String {
        let events = store.isEnabled(.calendar) && calendar.authorized ? calendar.today : nil
        return BriefingFreshness.key(now: tick, events: events, items: store.items, reminders: store.reminders, workouts: model.workouts.count)
    }

    func body(content: Content) -> some View {
        content
            // Minute ticker: event starts/ends and time-of-day changes have no data change to react to.
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    if phase == .active { tick = Date() }
                }
            }
            // Debounced: a burst of changes (sync, several check-offs) leads to one check.
            .task(id: key) {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, phase == .active else { return }
                let context = LifeTabs.deviceContext(store: store, calendar: calendar, model: model, admin: admin, areaLock: areaLock)
                let events = store.isEnabled(.calendar) && calendar.authorized ? calendar.today : nil
                await briefing.refreshIfStale(key: key, client: cloud.supabase, deviceContext: context, events: events)
            }
    }
}

extension View {
    /// Regenerates the AI briefing when today's events start or end, something is completed, or the time of day changes.
    func briefingAutoRefresh() -> some View { modifier(BriefingAutoRefresh()) }
}
