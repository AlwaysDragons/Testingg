import Foundation
import Observation
import UserNotifications

/// A change waiting to reach the sheet. Saved on device so an offline edit survives a relaunch,
/// then replayed in order on the next load (read-modify-write, like the web admin's `saveState`).
enum LBOp: Codable, Hashable, Sendable {
    case upsertJob(LBJob)
    case addJobs([LBJob])
    case deleteJob(String)
    case setOneTime(jobId: String, value: Bool)
    case markDone([String])
    case quoteUpdate(id: String, fields: [String: JSONValue])
    case leadStatus(postId: String, status: String)

    var isJobChange: Bool {
        switch self {
        case .quoteUpdate, .leadStatus: return false
        default: return true
        }
    }

    /// Applies a job change to the raw `jobs` array, keeping every field it doesn't touch.
    static func apply(_ op: LBOp, to jobs: [JSONValue]) -> [JSONValue] {
        func id(_ v: JSONValue) -> String { v.object["id"]?.lbText ?? "" }
        switch op {
        case .upsertJob(let j):
            var out = jobs
            if let i = out.firstIndex(where: { id($0) == j.id }) {
                // Merge onto the stored copy so fields added elsewhere meanwhile stay.
                var merged = out[i].object
                for (k, v) in j.raw { merged[k] = v }
                out[i] = .object(merged)
            } else {
                out.append(.object(j.raw))
            }
            return out
        case .addJobs(let js):
            let have = Set(jobs.map(id))
            return jobs + js.filter { !have.contains($0.id) }.map { JSONValue.object($0.raw) }
        case .deleteJob(let jid):
            return jobs.filter { id($0) != jid }
        case .setOneTime(let jid, let value):
            return jobs.map { id($0) == jid ? $0.setting("oneTime", .bool(value)) : $0 }
        case .markDone(let ids):
            let set = Set(ids)
            return jobs.map { set.contains(id($0)) ? $0.setting("status", .string("completed")) : $0 }
        case .quoteUpdate, .leadStatus:
            return jobs
        }
    }
}

/// The Lawn Bros section: session, last loaded data (cached on device), queued saves and the
/// "Saving… / Offline / Synced" state. One shared instance so Today, Search and Home read the same data.
@Observable
@MainActor
final class LawnBrosStore {
    static let shared = LawnBrosStore()

    enum Sync: Equatable { case idle, loading, saving, offline }

    private(set) var token: String = ""
    private(set) var who: String = ""
    private(set) var data = LBAdminData()
    private(set) var quotes: [LBQuote] = []
    private(set) var leads: [LBNextdoorLead] = []
    private(set) var runs: [LBScraperRun] = []
    private(set) var sync: Sync = .idle
    private(set) var lastSync: Date?
    private(set) var hasData = false
    /// Last problem to show once (e.g. "Couldn't save"), cleared by the view.
    var notice: String?
    private(set) var pending: [LBOp] = []
    /// Nextdoor leads handled on this phone (web admin's `lb2_nd_done`).
    private(set) var localDone: Set<String> = []
    /// Season tasks ticked off on this phone (web admin's `lb2_tasks_done`).
    private(set) var tasksDone: Set<String> = []
    /// Lead alerts (new Nextdoor leads, unreplied 20+ hours). On after sign-in; off in the section's menu.
    var alertsOn: Bool = true {
        didSet { UserDefaults.standard.set(alertsOn, forKey: Keys.alerts) }
    }

    var isSignedIn: Bool { !token.isEmpty }
    var jobs: [LBJob] { data.jobs }
    var today: String { LawnBrosLogic.day(Date()) }
    var customers: [LBCustomer] { LawnBrosLogic.customers(jobs, today: today) }
    var openLeads: [LBNextdoorLead] { LawnBrosLogic.openLeads(leads, localDone: localDone) }
    var newQuotes: [LBQuote] { quotes.filter { $0.status == "new" } }

    /// "Saving…", "Syncing…", "Offline", "Synced 3:41 PM".
    var syncLabel: String {
        switch sync {
        case .saving: return "Saving…"
        case .loading: return "Syncing…"
        case .offline: return pending.isEmpty ? "Offline" : "Offline · \(pending.count) to save"
        case .idle: return lastSync.map { "Synced " + $0.formatted(date: .omitted, time: .shortened) } ?? ""
        }
    }

    private enum Keys {
        static let token = "lawnbros.session"   // Keychain account
        static let who = "lawnbros.who"
        static let alerts = "lawnbros.alerts"
        static let ndDone = "lawnbros.nd_done"
        static let tasksDone = "lawnbros.tasks_done"
        static let seenLeads = "lawnbros.seen_leads"
        static let lastNewAlert = "lawnbros.last_new_alert"
    }

    private var lastLoad: Date?
    private var flushing = false
    private var loadTask: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
        token = Keychain.get(Keys.token)
        who = d.string(forKey: Keys.who) ?? ""
        alertsOn = d.object(forKey: Keys.alerts) as? Bool ?? true
        localDone = Set(d.stringArray(forKey: Keys.ndDone) ?? [])
        tasksDone = Set(d.stringArray(forKey: Keys.tasksDone) ?? [])
        if isSignedIn { restoreCache() }
    }

    private var client: LawnBrosClient { LawnBrosClient(token: token) }

    // MARK: Session

    /// PIN sign-in. Returns an error message, or nil when signed in. The PIN is never stored or logged.
    func signIn(who pickWho: String, pin: String) async -> String? {
        guard !pin.filter(\.isNumber).isEmpty else { return "Enter your PIN" }
        do {
            let s = try await LawnBrosClient.signIn(who: pickWho, pin: pin)
            token = s.token
            who = s.who
            Keychain.set(s.token, for: Keys.token)
            UserDefaults.standard.set(s.who, forKey: Keys.who)
            await refresh(force: true)
            if alertsOn { await NotificationScheduler.shared.requestPermission() }   // in context: lead alerts
            return nil
        } catch LawnBrosClient.Failure.server(let e) {
            return e == "locked" ? "Too many wrong PINs. Wait 15 minutes and try again." : "Incorrect PIN"
        } catch {
            return "Can't reach the server. Check your connection."
        }
    }

    /// Ends the session here and on the server; clears cached data and pending alerts.
    func signOut(callServer: Bool = true) async {
        if callServer, isSignedIn { await client.signOut() }
        token = ""; who = ""
        Keychain.set("", for: Keys.token)
        UserDefaults.standard.removeObject(forKey: Keys.who)
        data = LBAdminData(); quotes = []; leads = []; runs = []; pending = []
        hasData = false; lastSync = nil; sync = .idle
        LBCache.clear()
        let ids = await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("lawnbros.") }
        NotificationScheduler.shared.cancel(ids: ids)
    }

    // MARK: Loading

    /// Loads everything (queued saves go first). Skips when loaded in the last 90 s unless forced.
    func refresh(force: Bool = false) async {
        guard isSignedIn else { return }
        if !force, let l = lastLoad, Date().timeIntervalSince(l) < 90 { return }
        if let running = loadTask { await running.value; return }
        let task = Task { await self.load() }
        loadTask = task
        await task.value
        loadTask = nil
    }

    private func load() async {
        lastLoad = Date()
        if !pending.isEmpty { await flush() }
        guard isSignedIn else { return }
        sync = .loading
        let c = client
        do {
            async let admin = c.loadAdmin()
            async let q = c.loadQuotes()
            async let l = try? c.loadLeads()   // newer handler: a failure here never blocks the rest
            var fresh = try await admin
            let freshQuotes = try await q
            let freshLeads = await l
            // Offline edits not yet saved stay visible on top of the server copy.
            for op in pending where op.isJobChange { fresh.raw["jobs"] = .array(LBOp.apply(op, to: fresh.rawJobs)) }
            data = fresh
            quotes = freshQuotes
            if let freshLeads { leads = freshLeads.leads; runs = freshLeads.runs }
            applyPendingLeadChanges()
            hasData = true
            lastSync = Date()
            sync = pending.isEmpty ? .idle : .offline
            saveCache()
        } catch LawnBrosClient.Failure.loginRequired {
            await signOut(callServer: false)
            notice = "Your Lawn Bros session ended. Enter your PIN again."
        } catch {
            sync = .offline
        }
    }

    private func applyPendingLeadChanges() {
        for op in pending {
            switch op {
            case .quoteUpdate(let id, let fields):
                if let i = quotes.firstIndex(where: { $0.id == id }) { Self.patch(&quotes[i], fields) }
            case .leadStatus(let pid, let st):
                if let i = leads.firstIndex(where: { $0.postId == pid }) { leads[i].status = st }
            default: break
            }
        }
    }

    private static func patch(_ q: inout LBQuote, _ fields: [String: JSONValue]) {
        if let s = fields["status"]?.string { q.status = s }
        if let n = fields["adminNotes"]?.string { q.adminNotes = n }
    }

    // MARK: Saving (optimistic, queued when offline)

    private func enqueue(_ op: LBOp) async {
        if op.isJobChange { data.raw["jobs"] = .array(LBOp.apply(op, to: data.rawJobs)) }
        pending.append(op)
        LBCache.savePending(pending)
        saveCache()
        await flush()
    }

    /// Sends queued changes in order. Stops at the first network failure (kept for next time).
    func flush() async {
        guard !flushing, isSignedIn else { return }
        flushing = true
        defer { flushing = false }
        while let op = pending.first {
            sync = .saving
            do {
                try await send(op)
                pending.removeFirst()
                LBCache.savePending(pending)
                lastSync = Date()
            } catch LawnBrosClient.Failure.loginRequired {
                await signOut(callServer: false)
                notice = "Your Lawn Bros session ended. Enter your PIN again."
                return
            } catch LawnBrosClient.Failure.server(let e) {
                // The server refused this change: drop it so the queue doesn't stick forever.
                pending.removeFirst()
                LBCache.savePending(pending)
                notice = "Couldn't save a change" + (e.isEmpty ? "." : ": \(e)")
            } catch {
                sync = .offline
                notice = "Offline. Your change is saved on this phone and will sync later."
                return
            }
        }
        sync = .idle
        saveCache()
    }

    private func send(_ op: LBOp) async throws {
        let c = client
        switch op {
        case .quoteUpdate(let id, let fields):
            var body = fields
            body["id"] = .string(id)
            _ = try await c.post("quote_update", body)
        case .leadStatus(let pid, let status):
            _ = try await c.post("lead_status", ["postId": .string(pid), "status": .string(status)])
        default:
            let fresh = try await c.save("jobs", user: who) { latest in .array(LBOp.apply(op, to: latest.rawJobs)) }
            var shown = fresh
            for later in pending.dropFirst() where later.isJobChange { shown.raw["jobs"] = .array(LBOp.apply(later, to: shown.rawJobs)) }
            data = shown
        }
    }

    // MARK: Jobs

    func saveJob(_ j: LBJob) async { await enqueue(.upsertJob(j)) }
    func addJobs(_ js: [LBJob]) async { await enqueue(.addJobs(js)) }
    func deleteJob(_ id: String) async { await enqueue(.deleteJob(id)) }
    func setStatus(_ j: LBJob, _ status: String) async {
        var n = j
        n.status = status
        if status == "completed" { DS.Haptics.success() }
        await enqueue(.upsertJob(n))
    }
    func markPastDone() async {
        let ids = LawnBrosLogic.overdueOpen(jobs, today: today).map(\.id)
        guard !ids.isEmpty else { return }
        await enqueue(.markDone(ids))
    }
    /// One-time / rebook flag on the customer's latest finished job (same as the web admin).
    func setOneTime(_ c: LBCustomer, _ value: Bool) async {
        guard let latest = c.jobs.first(where: { $0.status == "completed" }) else { return }
        await enqueue(.setOneTime(jobId: latest.id, value: value))
    }

    func job(_ id: String) -> LBJob? { jobs.first { $0.id == id } }
    func customer(_ key: String) -> LBCustomer? { customers.first { $0.key == key } }

    // MARK: Website leads

    func updateQuote(_ q: LBQuote, status: String? = nil, adminNotes: String? = nil) async {
        var fields: [String: JSONValue] = [:]
        if let status { fields["status"] = .string(status) }
        if let adminNotes { fields["adminNotes"] = .string(adminNotes) }
        guard !fields.isEmpty else { return }
        if let i = quotes.firstIndex(where: { $0.id == q.id }) { Self.patch(&quotes[i], fields) }
        await enqueue(.quoteUpdate(id: q.id, fields: fields))
    }

    /// Needs a connection (removes the row from the Quotes sheet).
    func deleteQuote(_ q: LBQuote) async -> Bool {
        do {
            _ = try await client.post("quote_delete", ["id": .string(q.id)])
            quotes.removeAll { $0.id == q.id }
            saveCache()
            return true
        } catch { notice = "Couldn't delete the lead."; return false }
    }

    /// Adds a lead to the Quotes sheet (same `quote` post the web admin and website use).
    func addLead(name: String, phone: String, address: String, services: String, notes: String) async -> Bool {
        do {
            _ = try await client.post("quote", ["name": .string(name), "phone": .string(phone), "address": .string(address),
                                                "services": .string(services), "notes": .string(notes)])
            await refresh(force: true)
            return true
        } catch { notice = "Couldn't save the lead."; return false }
    }

    func quote(_ id: String) -> LBQuote? { quotes.first { $0.id == id } }

    // MARK: Nextdoor leads

    /// Records the status locally and on the sheet (`lead_status`); queued when offline.
    func setLeadStatus(_ l: LBNextdoorLead, _ status: String) async {
        if status.isEmpty { localDone.remove(l.key) } else { localDone.insert(l.key) }
        UserDefaults.standard.set(Array(localDone), forKey: Keys.ndDone)
        if let i = leads.firstIndex(where: { $0.key == l.key }) {
            leads[i].status = status
            leads[i].statusAt = status.isEmpty ? "" : String(ISO8601DateFormatter().string(from: Date()).prefix(16))
        }
        NotificationScheduler.shared.cancel(ids: ["lawnbros.nudge." + l.key])
        if !l.postId.isEmpty { await enqueue(.leadStatus(postId: l.postId, status: status)) } else { saveCache() }
    }

    func deleteLead(_ l: LBNextdoorLead) async -> Bool {
        guard !l.postId.isEmpty else { return false }
        do {
            _ = try await client.post("leads_delete", ["postId": .string(l.postId)])
            leads.removeAll { $0.key == l.key }
            saveCache()
            return true
        } catch { notice = "Couldn't delete the lead."; return false }
    }

    func lead(_ key: String) -> LBNextdoorLead? { leads.first { $0.key == key } }

    // MARK: Season plan

    func toggleTask(_ t: LBSeasonTask) {
        if tasksDone.contains(t.key) { tasksDone.remove(t.key) } else { tasksDone.insert(t.key); DS.Haptics.success() }
        UserDefaults.standard.set(Array(tasksDone), forKey: Keys.tasksDone)
    }

    // MARK: Cache

    private func saveCache() {
        LBCache.save(.init(saved: Date(), data: data, quotes: quotes, leads: leads, runs: runs, lastSync: lastSync))
    }

    private func restoreCache() {
        pending = LBCache.loadPending()
        guard let c = LBCache.load() else { return }
        data = c.data; quotes = c.quotes; leads = c.leads; runs = c.runs; lastSync = c.lastSync
        hasData = true
        if !pending.isEmpty { sync = .offline }
    }

    // MARK: Lead alerts (local notifications; nothing is ever sent to a customer)

    /// New Nextdoor leads → one grouped alert (at most every 15 min); each open lead gets one
    /// reminder 20 hours after it was found. Quiet hours move alerts to the window's end.
    func scheduleAlerts(settings: UserSettings?, now: Date = Date()) async {
        let center = UNUserNotificationCenter.current()
        let ours = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("lawnbros.nudge.") }
        guard isSignedIn, alertsOn, settings?.notificationsEnabled ?? false, await NotificationScheduler.shared.isAuthorized() else {
            NotificationScheduler.shared.cancel(ids: ours)
            return
        }
        let open = openLeads
        let d = UserDefaults.standard

        // New since last time (the first load only records what's there).
        let keys = Set(open.map(\.key))
        let seenRaw = d.stringArray(forKey: Keys.seenLeads)
        let fresh = seenRaw.map { keys.subtracting($0) } ?? []
        d.set(Array(keys.union(seenRaw ?? []).prefix(500)), forKey: Keys.seenLeads)
        let last = d.object(forKey: Keys.lastNewAlert) as? Date ?? .distantPast
        if !fresh.isEmpty, now.timeIntervalSince(last) > 15 * 60 {
            d.set(now, forKey: Keys.lastNewAlert)
            let first = open.first { fresh.contains($0.key) }
            let title = fresh.count == 1 ? "New Nextdoor lead" : "\(fresh.count) new Nextdoor leads"
            let body = fresh.count == 1 ? [first?.author, first?.services].compactMap { $0?.nilIfEmpty }.joined(separator: " · ") : "Open Lawn Bros to reply."
            let fire = QuietHours.adjust(now.addingTimeInterval(5), start: settings?.quietHoursStart, end: settings?.quietHoursEnd)
            await NotificationScheduler.shared.schedule(id: "lawnbros.new", title: title, body: body,
                                                       at: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire), repeats: false)
        }

        // 20-hour reminders: one per open lead, the next few only.
        var wanted: [String] = []
        let due = open.compactMap { l -> (LBNextdoorLead, Date)? in LawnBrosLogic.nudgeTime(l).map { (l, $0) } }
            .filter { $0.1 > now }
            .sorted { $0.1 < $1.1 }
            .prefix(5)
        for (l, at) in due {
            let id = "lawnbros.nudge." + l.key
            wanted.append(id)
            let fire = QuietHours.adjust(at, start: settings?.quietHoursStart, end: settings?.quietHoursEnd)
            await NotificationScheduler.shared.schedule(id: id, title: "Lead waiting 20 hours", body: "\(l.author.isEmpty ? "A neighbor" : l.author) hasn't had a reply yet.",
                                                       at: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire), repeats: false)
        }
        NotificationScheduler.shared.cancel(ids: ours.filter { !wanted.contains($0) })
    }
}

/// The last loaded Lawn Bros data and the queue of unsaved changes, in Application Support.
enum LBCache {
    struct Snapshot: Codable, Sendable {
        var saved: Date
        var data: LBAdminData
        var quotes: [LBQuote]
        var leads: [LBNextdoorLead]
        var runs: [LBScraperRun]
        var lastSync: Date?
    }

    private static func url(_ name: String) -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent(name)
    }

    private static func write<T: Encodable>(_ value: T, _ name: String) {
        guard let url = url(name), let d = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let url = url(name), let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: d)
    }

    static func save(_ s: Snapshot) { write(s, "lawnbros-cache.json") }
    static func load() -> Snapshot? { read(Snapshot.self, "lawnbros-cache.json") }
    static func savePending(_ ops: [LBOp]) { write(ops, "lawnbros-pending.json") }
    static func loadPending() -> [LBOp] { read([LBOp].self, "lawnbros-pending.json") ?? [] }

    static func clear() {
        for n in ["lawnbros-cache.json", "lawnbros-pending.json"] { if let u = url(n) { try? FileManager.default.removeItem(at: u) } }
    }
}
