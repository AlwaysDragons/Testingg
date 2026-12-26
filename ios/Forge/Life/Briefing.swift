import BackgroundTasks
import Foundation
import Observation

/// The AI daily briefing: one line on Home (tap for detail), refreshed once a day, and a local
/// notification at your briefing time. A background refresh tries to prepare it shortly before then
/// (the same refresh also writes the nightly journal; see `NightlyJournal`).
/// (Remote push via APNs needs a paid developer account and a server key; local notifications cover this.)
@Observable
@MainActor
final class BriefingService {
    static let taskId = "com.forge.briefing"
    static let notificationId = "briefing.next"

    struct Result: Decodable { let line: String; let detail: String? }

    private(set) var today: BriefingCache.Entry? = BriefingCache.today()
    private(set) var isLoading = false
    /// When the last fetch failed (cleared by the next success). Home then says "couldn't refresh" next to the
    /// time the shown briefing was written, so old text is never presented as current.
    private(set) var lastFailure: Date?
    /// The load in progress: a manual pull waits for it instead of being dropped.
    @ObservationIgnored private var inFlight: (token: UUID, task: Task<Void, Never>)?

    /// Fetches today's briefing once per day (no-op if already cached). `force` (pull to refresh, a stale
    /// briefing) always fetches: if a load is already running it waits for that one, then runs its own.
    func refreshIfNeeded(_ client: SupabaseClient?, deviceContext: String? = nil, force: Bool = false) async {
        today = BriefingCache.today()
        guard let client else { return }
        if let running = inFlight {
            guard force else { return }   // an automatic check while loading: that load covers it
            await running.task.value
        }
        guard force || today == nil else { return }
        let token = UUID()
        let task = Task { @MainActor in await self.load(client, deviceContext: deviceContext) }
        inFlight = (token, task)
        await task.value
        if inFlight?.token == token { inFlight = nil }
    }

    private func load(_ client: SupabaseClient, deviceContext: String?) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let r = try await Self.fetchOrThrow(client, deviceContext: deviceContext)
            BriefingCache.save(r.line, detail: r.detail, withPhoneContext: deviceContext != nil)
            today = BriefingCache.today()
            lastFailure = nil
        } catch {
            lastFailure = Date()
        }
    }

    nonisolated static func fetchOrThrow(_ client: SupabaseClient, deviceContext: String?) async throws -> Result {
        var params: [String: JSONValue] = [:]
        if let deviceContext { params["device_context"] = .string(deviceContext) }
        return try await AgentClient(supabase: client).task("briefing", params: params, as: Result.self).result
    }

    nonisolated static func fetch(_ client: SupabaseClient, deviceContext: String?) async -> Result? {
        try? await fetchOrThrow(client, deviceContext: deviceContext)
    }

    /// "Updated 9:12 AM", or "Updated 9:12 AM · couldn't refresh" after a failed fetch. Nil when the briefing has no
    /// write time and nothing failed. Pure.
    nonisolated static func statusLine(createdAt: Date?, failedAt: Date?, calendar: Calendar = .current) -> String? {
        let failed = failedAt != nil
        guard let createdAt else { return failed ? "Couldn't refresh" : nil }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a"
        return "Updated \(f.string(from: createdAt))" + (failed ? " · couldn't refresh" : "")
    }

    /// Schedules the next briefing notification, the nightly journal's notifications, and one background refresh.
    /// iOS keeps one pending request per identifier, so the briefing and the nightly journal share `taskId` and
    /// this asks for whichever needs to start first (~45 min before the briefing, ~10 min before the journal).
    static func schedule(settings: UserSettings?, now: Date = Date()) async {
        let scheduler = NotificationScheduler.shared
        var begin = NightlyJournal.refreshBeginDate(settings: settings, now: now)
        if let s = settings, s.notificationsEnabled, let time = s.briefingTime, let minutes = QuietHours.minutes(time) {
            let cal = Calendar.current
            // Wall-clock time, so a daylight-saving day doesn't move it by an hour.
            var fire = cal.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: now) ?? cal.startOfDay(for: now).addingTimeInterval(Double(minutes) * 60)
            if fire <= now { fire = cal.date(byAdding: .day, value: 1, to: fire) ?? fire }
            let cached = BriefingCache.today(now: fire)
            await scheduler.schedule(id: notificationId, title: "Your day", body: cached?.text ?? "Your briefing is ready.",
                                     at: cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire), repeats: false)
            let briefingBegin = fire.addingTimeInterval(-45 * 60)
            begin = min(begin ?? briefingBegin, briefingBegin)
        } else {
            scheduler.cancel(ids: [notificationId])
        }
        await NightlyJournal.scheduleNotifications(settings: settings, now: now)
        if let begin {
            let request = BGAppRefreshTaskRequest(identifier: taskId)
            request.earliestBeginDate = begin
            try? BGTaskScheduler.shared.submit(request)
        }
    }

    /// Background app refresh: prepare today's briefing and put it in the notification.
    static func backgroundRefresh() async {
        let cloud = CloudSync()
        guard let client = cloud.supabase else { return }
        let repo = LifeRepository(client: client)
        let settings = try? await repo.settings()
        if NightlyJournal.backgroundWakeIsJournal(settings: settings) {
            await NightlyJournal.backgroundRun(client, settings: settings)   // tonight's journal entry + summary
        } else if BriefingCache.today() == nil, let r = await fetch(client, deviceContext: nil) {
            BriefingCache.save(r.line, detail: r.detail, withPhoneContext: false)
        }
        await schedule(settings: settings)
        LiveActivityHub.backgroundTick()   // shift pay so far, route day, next event
    }
}
