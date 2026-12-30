import Foundation
import Observation

struct Checkin: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var type: String            // morning | evening
    var mood: Int?
    var energy: Int?
    var wins: String?
    var notes: String?
    var date: String            // yyyy-MM-dd
}

struct JournalEntry: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var date: String
    var content: String
    var source: String          // ai | manual
}

struct WeeklyReview: Codable, Equatable, Sendable {
    struct Suggestion: Codable, Equatable, Sendable, Hashable { var area: String; var title: String }
    var summary: String
    var wins: [String]
    var misses: [String]
    var focus: String
    var suggestions: [Suggestion]
    /// Wins, misses and one next step per area (newer ai-agent only; nil from older servers and saved reviews).
    var areas: [AreaReview]? = nil

    struct AreaReview: Codable, Equatable, Sendable, Hashable {
        var area: String
        var wins: [String]
        var misses: [String]
        var next: String

        init(area: String, wins: [String] = [], misses: [String] = [], next: String = "") {
            self.area = area; self.wins = wins; self.misses = misses; self.next = next
        }

        // Lenient: a missing list or next step reads as empty.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            area = try c.decode(String.self, forKey: .area)
            wins = try c.decodeIfPresent([String].self, forKey: .wins) ?? []
            misses = try c.decodeIfPresent([String].self, forKey: .misses) ?? []
            next = try c.decodeIfPresent(String.self, forKey: .next) ?? ""
        }

        var isEmpty: Bool { wins.isEmpty && misses.isEmpty && next.isEmpty }
    }

    /// Area groups worth showing (empty when the server sent none).
    var areaGroups: [AreaReview] { (areas ?? []).filter { !$0.area.isEmpty && !$0.isEmpty } }
}

/// Check-ins, weekly review and the daily journal.
@Observable
@MainActor
final class EverydayStore {
    private(set) var checkins: [Checkin] = []
    private(set) var journal: [JournalEntry] = []
    private(set) var review: WeeklyReview?
    private(set) var isGenerating = false
    /// The day ("yyyy-MM-dd") whose journal entry is being written, so Journal's Today shows a skeleton only for
    /// today's entry (yesterday's backfill used to make Today look like it was loading).
    private(set) var journalGeneratingDay: String?
    /// The weekly review is being written (not a journal entry).
    var isWritingReview: Bool { isGenerating && journalGeneratingDay == nil }
    var showCheckin = false
    var showReview = false
    var lastError: String?
    /// Journal opened from the nightly notification (a sheet over any tab), and the day it was for.
    var showJournal = false
    var pendingJournalDay: Date?
    /// Weekly reviews saved to your account, by week start ("yyyy-MM-dd", Monday). See WeeklyReviewSaved.swift.
    var savedReviews: [String: SavedWeeklyReview] = [:]
    /// Weeks being written right now (past weeks generate without touching `isGenerating`).
    var generatingWeeks: Set<String> = []
    private(set) var client: SupabaseClient?
    var isConnected: Bool { client != nil }

    /// The app's store, so readiness (`AppModel.todayCheckIn`) reads the morning check-in's energy from this one record.
    static weak var active: EverydayStore?

    func connect(_ client: SupabaseClient?) async {
        self.client = client
        Self.active = self
        await reload()
    }

    func reload() async {
        guard let client else {
            // Signed out: the cached weekly review is that account's; don't show it to the next one.
            checkins = []; journal = []; review = nil; savedReviews = [:]
            UserDefaults.standard.removeObject(forKey: Self.reviewKey)
            UserDefaults.standard.removeObject(forKey: "life.weeklyReview.archive")   // WeeklyReviewArchive (edited past weeks)
            return
        }
        let repo = LifeRepository(client: client)
        let doneBefore = todaysDoneTypes
        let since = LifeCoding.dayString(Date().addingTimeInterval(-60 * 86_400))
        // A failed fetch (offline) keeps what's shown instead of blanking it; it also keeps
        // backfillYesterday from regenerating a journal entry it just couldn't load.
        if let c: [Checkin] = try? await repo.get("checkins", ["select": "id,type,mood,energy,wins,notes,date", "date": "gte.\(since)", "order": "date.desc"]), self.client === client { checkins = c }
        if let j: [JournalEntry] = try? await repo.get("journal_entries", ["select": "id,date,content,source", "order": "date.desc", "limit": "90"]), self.client === client { journal = j }
        review = Self.cachedReview()
        // A check-in saved here, from the Watch or the connector: today's alert for it is no longer needed.
        if todaysDoneTypes != doneBefore, let last = Self.lastSchedule {
            await Self.scheduleNotifications(settings: last.settings, checkins: last.checkins, review: last.review)
        }
    }

    /// Check-in types already done for today ("morning", "evening").
    /// By calendar day (not `checkin(type:)`, which reads last night's evening check-in until 4 AM): it decides
    /// whether today's alerts are still needed.
    var todaysDoneTypes: Set<String> {
        let today = LifeCoding.dayString(Date())
        return Set(checkins.filter { $0.date == today }.map(\.type))
    }

    // MARK: Check-ins

    /// Hours after midnight that still belong to the previous evening (a 1 AM check-in is last night's).
    nonisolated static let lateNightHours = 0..<4

    /// Morning from 4 AM until 15:00, evening after (and until 4 AM, as last night's).
    nonisolated static func currentType(now: Date = Date(), calendar: Calendar = .current) -> String {
        let h = calendar.component(.hour, from: now)
        return lateNightHours.contains(h) || h >= 15 ? "evening" : "morning"
    }

    /// The day a check-in counts for: an evening check-in after midnight is the previous day's.
    nonisolated static func checkinDay(type: String, now: Date = Date(), calendar: Calendar = .current) -> Date {
        guard type == "evening", lateNightHours.contains(calendar.component(.hour, from: now)),
              let y = calendar.date(byAdding: .day, value: -1, to: now) else { return now }
        return y
    }

    func checkin(type: String, on day: Date = Date()) -> Checkin? {
        let d = LifeCoding.dayString(Self.checkinDay(type: type, now: day))
        return checkins.first { $0.date == d && $0.type == type }
    }

    @discardableResult
    func submitCheckin(type: String, mood: Int?, energy: Int?, wins: String?, notes: String?) async -> Bool {
        guard let client else { lastError = "Sign in (Settings → Cloud sync) to save this."; return false }
        var p: [String: JSONValue] = ["type": .string(type), "date": .string(LifeCoding.dayString(Self.checkinDay(type: type)))]
        if let mood { p["mood"] = .int(mood) }
        if let energy { p["energy"] = .int(energy) }
        if let wins, !wins.isEmpty { p["wins"] = .string(wins) }
        if let notes, !notes.isEmpty { p["notes"] = .string(notes) }
        do {
            let _: JSONValue = try await LifeRepository(client: client).rpc("ai_submit_checkin", ["p": .object(p)])
            lastError = nil
        } catch {
            lastError = "Couldn't save your check-in. Check your connection."
            return false
        }
        await reload()   // also reschedules check-in alerts (today's for this one is no longer needed)
        await NotificationScheduler.shared.removeDelivered(prefix: "checkin.\(type)")
        return true
    }

    /// The last arguments `scheduleNotifications` ran with, so a new check-in can reschedule its alerts.
    private static var lastSchedule: (settings: UserSettings?, checkins: Bool, review: Bool)?
    /// A notification tap asks for a specific check-in (the morning banner opened in the afternoon is still the morning one).
    var requestedCheckinType: String?

    func openCheckin(fromNotification id: String) {
        requestedCheckinType = CheckinAlertPlan.type(fromNotificationId: id)
        showCheckin = true
    }

    // MARK: Weekly review (cached per week)

    nonisolated static func weekStart(_ date: Date = Date()) -> Date {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        return cal.dateInterval(of: .weekOfYear, for: date)?.start ?? cal.startOfDay(for: date)
    }

    private static let reviewKey = "life.weeklyReview"

    private static func cachedReview() -> WeeklyReview? {
        guard let d = UserDefaults.standard.dictionary(forKey: reviewKey), d["week"] as? String == LifeCoding.dayString(weekStart()),
              let data = d["json"] as? Data else { return nil }
        return try? JSONDecoder().decode(WeeklyReview.self, from: data)
    }

    func generateReview() async {
        guard let client, !isGenerating else { return }
        isGenerating = true
        defer { isGenerating = false }
        let week = LifeCoding.dayString(Self.weekStart())
        do {
            let r = try await AgentClient(supabase: client).task("weekly_review", params: ["week_start": .string(week)], as: WeeklyReview.self).result
            review = r
            if let data = try? JSONEncoder().encode(r) { UserDefaults.standard.set(["week": week, "json": data], forKey: Self.reviewKey) }
            lastError = nil
            await saveReview(r, week: week, edited: false)   // kept in your account too, so past weeks stay browsable
        } catch { lastError = ChatStore.friendly(error) }
    }

    // MARK: Journal

    func entry(for day: Date) -> JournalEntry? { journal.first { $0.date == LifeCoding.dayString(day) } }

    func generateJournal(for day: Date) async {
        guard let client, !isGenerating else { return }
        isGenerating = true
        journalGeneratingDay = LifeCoding.dayString(day)
        defer { isGenerating = false; journalGeneratingDay = nil }
        struct R: Decodable { let content: String; let saved: Bool }
        do {
            _ = try await AgentClient(supabase: client).task("journal", params: ["date": .string(LifeCoding.dayString(day))], as: R.self)
            lastError = nil
        } catch { lastError = ChatStore.friendly(error) }
        await reload()
    }

    /// Your own edit: saved as source "manual", so the AI never overwrites it.
    @discardableResult
    func saveJournal(_ content: String, for day: Date) async -> Bool {
        guard let client else { lastError = "Sign in (Settings → Cloud sync) to save this."; return false }
        let row: Row = ["date": .string(LifeCoding.dayString(day)), "content": .string(content), "source": .string("manual")]
        do {
            try await client.rest("POST", "journal_entries", query: [.init(name: "on_conflict", value: "user_id,date")],
                                  body: try JSONEncoder().encode([row]), prefer: "resolution=merge-duplicates,return=minimal")
            lastError = nil
        } catch {
            lastError = "Couldn't save your edit. Check your connection."   // never lose an edit silently
            return false
        }
        await reload()
        return true
    }

    /// Writes yesterday's journal once, if the feature is on and it's missing.
    func backfillYesterday() async {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()), entry(for: yesterday) == nil else { return }
        await generateJournal(for: yesterday)
    }

    // MARK: Notifications

    /// Daily check-in reminders and the Sunday review, when enabled.
    /// Check-ins are one-shot alerts for the next few days (`CheckinAlertPlan`), skipping today's once it's done.
    static func scheduleNotifications(settings: UserSettings?, checkins: Bool, review: Bool) async {
        lastSchedule = (settings, checkins, review)
        let n = NotificationScheduler.shared
        let on = settings?.notificationsEnabled ?? false
        for (type, time, title) in [("morning", settings?.checkinMorningTime, "Morning check-in"),
                                    ("evening", settings?.checkinEveningTime, "Evening check-in")] {
            var ids: Set<String> = []
            if on, checkins, let m = QuietHours.minutes(time) {
                let done = active?.todaysDoneTypes.contains(type) ?? false
                for at in CheckinAlertPlan.fireDates(minutes: m, doneToday: done) {
                    let id = CheckinAlertPlan.id(type: type, at: at)
                    ids.insert(id)
                    let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                    await n.schedule(id: id, title: title, body: "Two taps: mood and energy.", at: comps, repeats: false)
                }
            }
            // Also clears the old daily repeating "checkin.morning" alert and days that moved or were done.
            await n.cancel(prefixes: ["checkin.\(type)"], keep: ids)
        }
        if on, review {
            await n.schedule(id: "review.weekly", title: "Weekly review", body: "See how your week went.",
                             at: DateComponents(hour: 18, minute: 0, weekday: 1), repeats: true)
        } else {
            n.cancel(ids: ["review.weekly"])
        }
    }
}
