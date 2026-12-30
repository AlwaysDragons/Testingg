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
    /// Only the status of one job: a stale copy on screen never overwrites fields changed elsewhere.
    case setJobStatus(jobId: String, status: String)
    case quoteUpdate(id: String, fields: [String: JSONValue])
    case leadStatus(postId: String, status: String)
    /// A new Quotes-sheet lead (`quote` post), shown under a temporary "local_" id until the server answers.
    case addQuote(localId: String, fields: [String: JSONValue])
    case deleteQuote(String)
    /// A Nextdoor lead (`leads_delete`).
    case deleteNextdoor(postId: String)
    /// Adds or updates a website review (merged onto the stored copy).
    case saveReview(LBReview)
    case deleteReview(String)
    /// One crew member's status on one day ("" clears it).
    case setAvailability(date: String, member: String, value: String)

    var isJobChange: Bool {
        switch self {
        case .upsertJob, .addJobs, .deleteJob, .setOneTime, .markDone, .setJobStatus: return true
        default: return false
        }
    }

    /// Changes saved inside the admin state (jobs, reviews, availability).
    var isStateChange: Bool {
        switch self {
        case .saveReview, .deleteReview, .setAvailability: return true
        default: return isJobChange
        }
    }

    /// The website lead this change is about, if any.
    var quoteId: String? {
        switch self {
        case .addQuote(let id, _), .deleteQuote(let id), .quoteUpdate(let id, _): return id
        default: return nil
        }
    }

    /// The same change pointed at the lead's real id once the server has given one.
    func remappingQuote(from old: String, to new: String) -> LBOp {
        switch self {
        case .quoteUpdate(let id, let f) where id == old: return .quoteUpdate(id: new, fields: f)
        case .deleteQuote(let id) where id == old: return .deleteQuote(new)
        default: return self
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
        case .setJobStatus(let jid, let status):
            return jobs.map { id($0) == jid ? $0.setting("status", .string(status)) : $0 }
        default:
            return jobs
        }
    }

    /// Applies a review change to the raw `reviews` array (merge on save, like app.js `Object.assign`).
    static func applyReviews(_ op: LBOp, to reviews: [JSONValue]) -> [JSONValue] {
        func id(_ v: JSONValue) -> String { v.object["id"]?.lbText ?? "" }
        switch op {
        case .saveReview(let r):
            var out = reviews
            if let i = out.firstIndex(where: { id($0) == r.id }) {
                var merged = out[i].object
                for (k, v) in r.raw { merged[k] = v }
                out[i] = .object(merged)
            } else {
                out.append(.object(r.raw))
            }
            return out
        case .deleteReview(let rid):
            return reviews.filter { id($0) != rid }
        default:
            return reviews
        }
    }

    /// Applies an availability change to one day's `{member: status}` object (other members and keys stay).
    static func applyAvailability(_ op: LBOp, to day: [String: JSONValue]) -> [String: JSONValue] {
        guard case .setAvailability(_, let member, let value) = op else { return day }
        var out = day
        if value.isEmpty { out.removeValue(forKey: member) } else { out[member] = .string(value) }
        return out
    }

    /// Applies any admin-state change to a local copy (jobs, reviews or availability).
    static func applyState(_ op: LBOp, to data: LBAdminData) -> LBAdminData {
        var d = data
        switch op {
        case .saveReview, .deleteReview:
            d.raw["reviews"] = .array(applyReviews(op, to: d.rawReviews))
        case .setAvailability(let date, _, _):
            var all = d.raw["availability"]?.object ?? [:]
            let day = applyAvailability(op, to: all[date]?.object ?? [:])
            if day.isEmpty { all.removeValue(forKey: date) } else { all[date] = .object(day) }
            d.raw["availability"] = .object(all)
        default:
            if op.isJobChange { d.raw["jobs"] = .array(apply(op, to: d.rawJobs)) }
        }
        return d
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
    /// Leads marked as tests on this phone are left out here, so counts, Home, alerts and the assistant skip them.
    var openLeads: [LBNextdoorLead] { LBLeadLogic.withoutTests(LawnBrosLogic.openLeads(leads, localDone: localDone), testIds: LBLocalLeads.shared.testIds) }
    var newQuotes: [LBQuote] { LBLeadLogic.withoutTests(quotes.filter { $0.status == "new" }, testIds: LBLocalLeads.shared.testIds) }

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
        static let singleNewLead = "lawnbros.single_new_lead"
        static let goal = "lawnbros.goal."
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
            // Changes made before the session ended are still on this phone: send them now.
            if pending.isEmpty { pending = LBCache.loadPending() }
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
    /// `keepPending`: the session expired on its own, so unsaved changes stay queued (on this phone)
    /// and go out after the PIN is entered again instead of being lost.
    func signOut(callServer: Bool = true, keepPending: Bool = false) async {
        if callServer, isSignedIn { await client.signOut() }
        token = ""; who = ""
        Keychain.set("", for: Keys.token)
        UserDefaults.standard.removeObject(forKey: Keys.who)
        let kept = keepPending ? pending : []
        data = LBAdminData(); quotes = []; leads = []; runs = []; pending = kept
        hasData = false; lastSync = nil; sync = .idle
        LBCache.clear()
        if !kept.isEmpty { LBCache.savePending(kept) } else { uncertainQuotes = [] }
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
            for op in pending where op.isStateChange { fresh = LBOp.applyState(op, to: fresh) }
            data = fresh
            quotes = freshQuotes
            if let freshLeads { leads = freshLeads.leads; runs = freshLeads.runs }
            applyPendingLeadChanges()
            hasData = true
            lastSync = Date()
            sync = pending.isEmpty ? .idle : .offline
            saveCache()
        } catch LawnBrosClient.Failure.loginRequired {
            await signOut(callServer: false, keepPending: true)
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
            case .addQuote(let localId, let fields):
                if !quotes.contains(where: { $0.id == localId }) { quotes.insert(Self.localQuote(localId, fields), at: 0) }
            case .deleteQuote(let id):
                quotes.removeAll { $0.id == id }
            case .deleteNextdoor(let pid):
                leads.removeAll { $0.postId == pid }
            default: break
            }
        }
    }

    /// The lead as it shows before the server has it (status New, stamped now).
    nonisolated static func localQuote(_ id: String, _ fields: [String: JSONValue], now: Date = Date()) -> LBQuote {
        var o = fields
        o["id"] = .string(id)
        o["status"] = .string("new")
        o["timestamp"] = .string(ISO8601DateFormatter().string(from: now))
        return LBQuote(json: o)
    }

    private static func patch(_ q: inout LBQuote, _ fields: [String: JSONValue]) {
        if let s = fields["status"]?.string { q.status = s }
        if let n = fields["adminNotes"]?.string { q.adminNotes = n }
    }

    // MARK: Saving (optimistic, queued when offline)

    private func enqueue(_ op: LBOp) async {
        if op.isStateChange { data = LBOp.applyState(op, to: data) }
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
                let realId = try await sendOnce(op)
                // The queue can change while a change is in flight (a new lead deleted before it landed):
                // drop exactly the change that was sent, never whatever happens to be first now.
                let stillQueued = Self.removeSent(op, from: &pending)
                if case .addQuote(let localId, _) = op, let realId, !realId.isEmpty {
                    uncertainQuotes.remove(localId)
                    if stillQueued {
                        // Later changes to the new lead now go to its real row.
                        pending = pending.map { $0.remappingQuote(from: localId, to: realId) }
                        if let i = quotes.firstIndex(where: { $0.id == localId }) { quotes[i].id = realId }
                        quoteAlias[localId] = realId
                    } else {
                        // Deleted on this phone while it was being saved: remove the row it just made.
                        pending.append(.deleteQuote(realId))
                    }
                }
                LBCache.savePending(pending)
                lastSync = Date()
            } catch LawnBrosClient.Failure.loginRequired {
                await signOut(callServer: false, keepPending: true)
                notice = "Your Lawn Bros session ended. Enter your PIN again — your unsaved changes are kept on this phone."
                return
            } catch LawnBrosClient.Failure.server(let e) {
                // The server refused this change: drop it so the queue doesn't stick forever.
                _ = Self.removeSent(op, from: &pending)
                if case .addQuote(let localId, _) = op {
                    uncertainQuotes.remove(localId)
                    // The lead never made it: its follow-up changes can't either.
                    pending.removeAll { $0.quoteId == localId }
                    quotes.removeAll { $0.id == localId }
                }
                LBCache.savePending(pending)
                notice = "Couldn't save a change" + (e.isEmpty ? "." : ": \(e)")
            } catch {
                // A weak signal can drop the reply after the sheet already saved a new lead: remember that,
                // so the retry checks the sheet first instead of adding the lead twice.
                if case .addQuote(let localId, _) = op { uncertainQuotes.insert(localId) }
                sync = .offline
                notice = "Offline. Your change is saved on this phone and will sync later."
                return
            }
        }
        sync = .idle
        saveCache()
    }

    /// Removes the change that was just sent (the first equal one). False when it was already taken out.
    nonisolated static func removeSent(_ op: LBOp, from queue: inout [LBOp]) -> Bool {
        guard let i = queue.firstIndex(of: op) else { return false }
        queue.remove(at: i)
        return true
    }

    /// New leads whose save may have reached the sheet even though no reply came back (kept across launches).
    private var uncertainQuotes: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "lawnbros.uncertain_quotes") ?? []) {
        didSet { UserDefaults.standard.set(Array(uncertainQuotes), forKey: "lawnbros.uncertain_quotes") }
    }

    /// Like `send`, but a new lead that may already be on the sheet is looked up first (no duplicate row).
    private func sendOnce(_ op: LBOp) async throws -> String? {
        if case .addQuote(let localId, let fields) = op, uncertainQuotes.contains(localId) {
            let sheet = try await client.loadQuotes()
            if let existing = Self.alreadySaved(localId: localId, fields: fields, in: sheet) { return existing.id }
        }
        return try await send(op)
    }

    /// Pure: the sheet row a new lead already made (same name, phone digits and address, added around the
    /// time it was entered here). Nil when it isn't there, so it's sent again.
    nonisolated static func alreadySaved(localId: String, fields: [String: JSONValue], in sheet: [LBQuote]) -> LBQuote? {
        func norm(_ s: String) -> String { s.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "." }).joined(separator: " ") }
        let name = norm(fields["name"]?.lbText ?? "")
        let phone = (fields["phone"]?.lbText ?? "").filter(\.isNumber)
        let address = norm(fields["address"]?.lbText ?? "")
        guard !name.isEmpty || !phone.isEmpty else { return nil }
        let made = Double(localId.replacingOccurrences(of: "local_", with: "")).map { Date(timeIntervalSince1970: $0 / 1000) }
        let iso = ISO8601DateFormatter()
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return sheet.first { q in
            guard !q.id.hasPrefix("local_"), norm(q.name) == name, q.phone.filter(\.isNumber) == phone, norm(q.address) == address else { return false }
            guard let made, let at = iso.date(from: q.timestamp) ?? isoFrac.date(from: q.timestamp) else { return true }
            return abs(at.timeIntervalSince(made)) < 2 * 86_400
        }
    }

    /// Sends one change. Returns the server's id for a new lead.
    private func send(_ op: LBOp) async throws -> String? {
        let c = client
        switch op {
        case .quoteUpdate(let id, let fields):
            var body = fields
            body["id"] = .string(id)
            _ = try await c.post("quote_update", body)
        case .leadStatus(let pid, let status):
            _ = try await c.post("lead_status", ["postId": .string(pid), "status": .string(status)])
        case .addQuote(_, let fields):
            let r = try await c.post("quote", fields)
            return r["id"]?.lbText
        case .deleteQuote(let id):
            _ = try await c.post("quote_delete", ["id": .string(id)])
        case .deleteNextdoor(let pid):
            _ = try await c.post("leads_delete", ["postId": .string(pid)])
        case .saveReview, .deleteReview:
            let fresh = try await c.save("reviews", user: who) { latest in .array(LBOp.applyReviews(op, to: latest.rawReviews)) }
            show(fresh)
        case .setAvailability(let date, let member, let value):
            // Read-modify-write on that day only; the backend merges days and members, so a clear is
            // also sent as `_availabilityDeletes` (same as app.js `availSave`).
            let fresh = try await c.saveData(user: who) { latest in
                let day = LBOp.applyAvailability(op, to: latest.raw["availability"]?[date]?.object ?? [:])
                var out: [String: JSONValue] = ["availability": .object([date: .object(day)])]
                if value.isEmpty { out["_availabilityDeletes"] = .array([.object(["date": .string(date), "member": .string(member)])]) }
                return out
            }
            show(fresh)
        default:
            let fresh = try await c.save("jobs", user: who) { latest in .array(LBOp.apply(op, to: latest.rawJobs)) }
            show(fresh)
        }
        return nil
    }

    /// The server copy plus the changes still waiting behind the one just saved.
    private func show(_ fresh: LBAdminData) {
        var shown = fresh
        for later in pending.dropFirst() where later.isStateChange { shown = LBOp.applyState(later, to: shown) }
        data = shown
    }

    // MARK: Jobs

    func saveJob(_ j: LBJob) async { await enqueue(.upsertJob(j)) }
    func addJobs(_ js: [LBJob]) async { await enqueue(.addJobs(js)) }
    func deleteJob(_ id: String) async { await enqueue(.deleteJob(id)) }
    /// `askPaid`: after completing, ask "Paid?" on the screen showing `.lbPaidPrompt()` (off for chat actions).
    func setStatus(_ j: LBJob, _ status: String, askPaid: Bool = true) async {
        let current = job(j.id) ?? j   // the row on screen may be an older copy
        guard current.status != status else { return }   // a second tap (or a slow list) never saves twice
        if status == "completed" { DS.Haptics.success() }
        if askPaid && LBPaidLogic.shouldAsk(from: current.status, to: status) { LBPaidPrompt.shared.ask(j.id) }
        await enqueue(.setJobStatus(jobId: j.id, status: status))
        RouteDayActivityController.shared.refresh()   // route day Live Activity moves to the next stop
        await LawnJobTimer.shared.statusChanged(current, to: status)   // job card: auto-start / stop / next job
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

    /// Removes the lead from the Quotes sheet (queued when offline). Always true: the change is kept.
    @discardableResult
    func deleteQuote(_ q: LBQuote) async -> Bool {
        await deleteQuotes([q.id])
        return true
    }

    /// Bulk delete (Clean up leads). A lead not yet sent is just dropped from the queue.
    func deleteQuotes(_ ids: [String]) async {
        let set = Set(ids)
        guard !set.isEmpty else { return }
        quotes.removeAll { set.contains($0.id) }
        let unsent = Set(pending.compactMap { op -> String? in if case .addQuote(let id, _) = op { return id } else { return nil } }).intersection(set)
        if !unsent.isEmpty {
            pending.removeAll { $0.quoteId.map(unsent.contains) ?? false }
            LBCache.savePending(pending)
        }
        let toSend = ids.filter { !unsent.contains($0) }
        if toSend.isEmpty { saveCache(); return }
        for id in toSend {
            pending.append(.deleteQuote(id))
        }
        LBCache.savePending(pending)
        saveCache()
        await flush()
    }

    /// Adds a lead to the Quotes sheet (same `quote` post the web admin and website use).
    /// Shows right away and is queued when offline.
    @discardableResult
    /// `status`: a stage to set right after it's saved (e.g. "quoted" for a quote texted to someone new), sent as
    /// the same status change the lead sheet makes, so the Quotes sheet layout is untouched.
    func addLead(name: String, phone: String, address: String, services: String, notes: String, status: String? = nil) async -> Bool {
        let localId = "local_\(Int(Date().timeIntervalSince1970 * 1000))"
        let fields: [String: JSONValue] = ["name": .string(name), "phone": .string(LawnBrosLogic.formatPhone(phone.trimmingCharacters(in: .whitespaces))),
                                           "address": .string(address.trimmingCharacters(in: .whitespaces)),
                                           "services": .string(services), "notes": .string(notes)]
        quotes.insert(Self.localQuote(localId, fields), at: 0)
        if let status, !status.isEmpty, status != "new", let i = quotes.firstIndex(where: { $0.id == localId }) {
            quotes[i].status = status   // shows right away; the queued update below saves it
        }
        await enqueue(.addQuote(localId: localId, fields: fields))
        if let status, !status.isEmpty, status != "new", let q = quote(localId) {
            await updateQuote(q, status: status)
        }
        return true
    }

    /// A lead saved here keeps answering to its first (local) id after the server renames it.
    private var quoteAlias: [String: String] = [:]

    func quote(_ id: String) -> LBQuote? {
        let real = quoteAlias[id] ?? id
        return quotes.first { $0.id == real }
    }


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

    /// Removes a Nextdoor lead from the sheet (queued when offline).
    @discardableResult
    func deleteLead(_ l: LBNextdoorLead) async -> Bool {
        guard !l.postId.isEmpty else { return false }
        leads.removeAll { $0.key == l.key }
        NotificationScheduler.shared.cancel(ids: ["lawnbros.nudge." + l.key])
        await enqueue(.deleteNextdoor(postId: l.postId))
        return true
    }

    func lead(_ key: String) -> LBNextdoorLead? { leads.first { $0.key == key } }

    // MARK: Reviews and availability (admin state, queued like jobs)

    var reviews: [LBReview] { data.reviews }
    func review(_ id: String) -> LBReview? { reviews.first { $0.id == id } }
    func saveReview(_ r: LBReview) async { await enqueue(.saveReview(r)) }
    func deleteReview(_ id: String) async { await enqueue(.deleteReview(id)) }

    /// The signed-in crew member (the web admin falls back to Raoul).
    var me: String { who.isEmpty ? "raoul" : who }

    /// Tap a day: Available → Maybe → Busy → Off → not set.
    func cycleAvailability(_ day: String) async {
        let next = LBAvail.next(after: data.availability(on: day, member: me))
        DS.Haptics.tap()
        await enqueue(.setAvailability(date: day, member: me, value: next))
    }

    // MARK: Money goal (this phone only, like the web admin's `lb2_goal_<year>`)

    private(set) var goals: [String: Double] = [:]

    func goal(_ year: String) -> Double {
        if let g = goals[year] { return g }
        return UserDefaults.standard.double(forKey: Keys.goal + year)
    }

    /// 0 clears the goal.
    func setGoal(_ year: String, _ value: Double) {
        let v = max(0, value)
        goals[year] = v
        UserDefaults.standard.set(v, forKey: Keys.goal + year)
    }

    // MARK: Opening from a notification

    /// What a tapped lead alert asked to open (presented over the app by `lawnBrosRefresh()`).
    var openRequest: LBSheet?

    /// Tap on a "lawnbros." notification: opens that lead, or the open-leads list.
    func handleNotificationTap(_ requestId: String) {
        guard isSignedIn, let target = LawnBrosLogic.notificationTarget(requestId, singleNewLead: UserDefaults.standard.string(forKey: Keys.singleNewLead)) else { return }
        switch target {
        case .lead(let key): openRequest = .nextdoor(key)
        case .leads: openRequest = .openLeads
        }
    }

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
            // Tapping the alert opens this lead when it's the only new one.
            if fresh.count == 1, let k = first?.key { d.set(k, forKey: Keys.singleNewLead) } else { d.removeObject(forKey: Keys.singleNewLead) }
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
