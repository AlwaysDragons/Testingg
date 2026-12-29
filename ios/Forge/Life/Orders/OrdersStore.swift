import Foundation
import Observation

/// Orders and packages, live. The orders themselves are items in the "Orders" area (LifeStore loads and
/// syncs them, so other devices and the assistant see the same list); this adds Gmail scanning, USPS
/// tracking and the arrival alerts. What's only on this phone: which emails were already read, scan times,
/// the alerts and auto-scan switches, and the USPS keys (Keychain).
@Observable
@MainActor
final class OrdersStore {
    static let shared = OrdersStore()
    static let areaName = "Orders"
    static let areaIcon = "shippingbox"

    enum Keys {
        static let seen = "orders.seenMessages"
        static let lastScan = "orders.lastScan"
        /// When a scan last finished (even one that couldn't move `lastScan` on): only used to throttle auto-scans.
        static let lastScanAttempt = "orders.lastScanAttempt"
        static let lastTrack = "orders.lastTrack"
        static let alerts = "orders.alerts"
        static let autoScan = "orders.autoScan"
    }

    private(set) var isScanning = false
    private(set) var isTracking = false
    /// "Read 24 emails · 3 orders updated", or why the last scan failed.
    private(set) var lastScanNote: String?
    private(set) var lastTrackingError: String?
    /// The Gmail watermark: every order email up to here has been read. Only moves when a scan read everything it found.
    var lastScan: Date? { UserDefaults.standard.object(forKey: Keys.lastScan) as? Date }
    var lastScanAttempt: Date? { UserDefaults.standard.object(forKey: Keys.lastScanAttempt) as? Date }
    var lastTrack: Date? { UserDefaults.standard.object(forKey: Keys.lastTrack) as? Date }

    /// Alerts when a package is out for delivery or delivered (on by default; the app's notification switch still applies).
    var alertsOn: Bool {
        didSet { UserDefaults.standard.set(alertsOn, forKey: Keys.alerts) }
    }
    /// Scan Gmail when the app opens (at most every 30 minutes) once Gmail is connected.
    var autoScan: Bool {
        didSet { UserDefaults.standard.set(autoScan, forKey: Keys.autoScan) }
    }

    static let throttle: TimeInterval = 30 * 60
    static let firstScanDays = 45
    private static let maxEmailsPerScan = 120
    private static let maxAICallsPerScan = 30
    /// Pages of 100 ids per Gmail search (ids are cheap; bodies are capped by `maxEmailsPerScan`).
    static let maxListPages = 10
    static let seenCap = 3000

    @ObservationIgnored private var areaTask: Task<Area?, Never>?

    private init() {
        let d = UserDefaults.standard
        alertsOn = d.object(forKey: Keys.alerts) as? Bool ?? true
        autoScan = d.object(forKey: Keys.autoScan) as? Bool ?? true
    }

    // MARK: Reading

    func area(_ store: LifeStore) -> Area? { store.area(named: Self.areaName) }

    /// Every saved order (archived included).
    func orders(_ store: LifeStore) -> [TrackedOrder] {
        guard let a = area(store) else { return [] }
        return store.items(in: a).compactMap { TrackedOrder(id: $0.id, json: $0.data, fallbackDate: $0.updatedAt) }
    }

    func summary(_ store: LifeStore, now: Date = Date()) -> PackagesSummary { PackagesSummary.build(orders(store), now: now) }

    /// The Orders area, created (not pinned to Home) the first time an order is saved.
    func ensureArea(_ store: LifeStore) async -> Area? {
        if let a = area(store) { return a }
        if let running = areaTask { return await running.value }
        let t = Task { await store.adminArea(named: Self.areaName, icon: Self.areaIcon) }
        areaTask = t
        let a = await t.value
        areaTask = nil
        return a
    }

    // MARK: Writing

    /// Creates or updates the orders' items, then reloads once. False (with `store.lastError`) on failure.
    @discardableResult
    func save(_ orders: [TrackedOrder], store: LifeStore) async -> Bool {
        guard !orders.isEmpty else { return true }
        guard let area = await ensureArea(store) else { return false }
        let existing = Set(store.items(in: area).map(\.id))
        let writes: [(id: UUID, fields: Row, isNew: Bool)] = orders.map { o in
            var f = Self.fields(o)
            let isNew = !existing.contains(o.id)
            if isNew {
                f["id"] = .of(o.id)
                f["area_id"] = .of(area.id)
            }
            return (o.id, f, isNew)
        }
        let ok = await store.perform { repo in
            for w in writes {
                if w.isNew {
                    let _: Item = try await repo.insert("items", w.fields)
                } else {
                    try await repo.updateItem(w.id, w.fields)
                }
            }
        }
        await store.reload(["items"])
        return ok
    }

    /// The item columns for an order: open orders stay "in progress"; delivered, cancelled and archived are done.
    static func fields(_ o: TrackedOrder, now: Date = Date()) -> Row {
        let done = o.archived || o.status.isFinal
        return [
            "title": .string(PackagesSummary.name(o)),
            "status": .string(done ? "done" : "in_progress"),
            "progress": .int(done ? 100 : min(90, o.status.rank * 25)),
            "completed_at": done ? .of(o.deliveredAt ?? now) : .null,
            "data": o.json,
        ]
    }

    func delete(_ order: TrackedOrder, store: LifeStore) async {
        guard let item = store.items.first(where: { $0.id == order.id }) else { return }
        await store.delete(item)
    }

    /// Manual entry: a tracking number (carrier from its format unless chosen) or an order number + merchant.
    @discardableResult
    func addManual(input: String, merchant: String, items: String, carrier: PackageCarrier?, store: LifeStore, now: Date = Date()) async -> Bool {
        guard let o = Self.manualOrder(input: input, merchant: merchant, items: items, carrier: carrier, now: now) else { return false }
        let ok = await save([o], store: store)
        if ok, o.carrier == .usps, USPSTracker.shared.isConfigured { await refreshTracking(store: store, force: true, only: [o.id]) }
        return ok
    }

    /// Pure: the order a manual entry makes (nil when there's neither a tracking number nor an order number + merchant).
    static func manualOrder(input: String, merchant: String, items: String, carrier: PackageCarrier?, now: Date) -> TrackedOrder? {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let m = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = items.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var o = TrackedOrder(id: UUID(), merchant: m, items: list, lastUpdated: now)
        o.source = .manual
        let detected = TrackingNumbers.carrier(for: raw)
        var found: TrackingNumbers.Match? = TrackingNumbers.find(in: raw).first
        if found == nil, detected != .unknown {
            found = TrackingNumbers.Match(number: TrackingNumbers.stripZipPrefix(TrackingNumbers.normalize(raw)), carrier: detected)
        }
        if let found {
            o.trackingNumber = found.number
            o.carrier = carrier ?? found.carrier
            o.status = .shipped
            o.addEvent(.init(date: now, status: .shipped, text: "Added tracking number"))
        } else {
            guard !raw.isEmpty, !m.isEmpty else { return nil }
            o.orderNumber = raw
            o.carrier = carrier ?? (m.lowercased().contains("amazon") ? .amazon : .unknown)
            o.status = .ordered
            o.orderedAt = now
            o.addEvent(.init(date: now, status: .ordered, text: "Added order number"))
        }
        return o
    }

    func markDelivered(_ order: TrackedOrder, store: LifeStore, now: Date = Date()) async {
        var o = order
        o.apply(status: .delivered, at: now, text: "Marked delivered")
        o.deliveredAt = o.deliveredAt ?? now
        o.lastUpdated = now
        await save([o], store: store)
    }

    func setArchived(_ order: TrackedOrder, _ archived: Bool, store: LifeStore) async {
        var o = order
        o.archived = archived
        o.lastUpdated = Date()
        await save([o], store: store)
    }

    // MARK: Foreground

    /// On app open: Gmail scan and USPS refresh, each at most every 30 minutes.
    func foreground(store: LifeStore, model: AppModel, now: Date = Date()) async {
        guard store.isConnected else { return }
        if autoScan, GmailAuth.shared.isConnected, Self.isDue(lastScanAttempt ?? lastScan, now: now) {
            await scanGmail(store: store, model: model)
        }
        if Self.isDue(lastTrack, now: now) { await refreshTracking(store: store) }
    }

    static func isDue(_ last: Date?, now: Date = Date()) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= throttle || now < last
    }

    // MARK: Gmail

    /// The Gmail searches: the last 45 days the first time, then since the last scan (a day of overlap).
    static func gmailQueries(since: Date?, now: Date = Date()) -> [String] {
        let window: String
        if let since {
            window = "after:\(Int(since.addingTimeInterval(-86_400).timeIntervalSince1970))"
        } else {
            window = "newer_than:\(firstScanDays)d"
        }
        return [
            window + " (order OR shipped OR shipping OR delivered OR \"out for delivery\" OR tracking OR \"order confirmation\" OR receipt) -category:promotions",
            window + " from:(usps OR ups OR fedex OR amazon OR auto-reply@usps.com OR USPSInformeddelivery)",
        ]
    }

    /// Reads new order and shipping emails and folds them into the orders. Emails are only read, never changed.
    func scanGmail(store: LifeStore, model: AppModel, now: Date = Date()) async {
        guard !isScanning else { return }
        guard GmailAuth.shared.isConnected else { lastScanNote = GmailError.notConnected.errorDescription; return }
        guard store.isConnected else { lastScanNote = "Sign in to save orders."; return }
        guard store.hasLoaded else { return }   // never merge into a list that hasn't loaded yet (duplicates)
        isScanning = true
        defer { isScanning = false }
        let client = GmailClient(auth: GmailAuth.shared)
        let existing = orders(store)
        let known = Set(existing.flatMap(\.gmailMessageIds))
        let seenList = UserDefaults.standard.stringArray(forKey: Keys.seen) ?? []
        let seen = Set(seenList)
        var newlySeen: [String] = []
        let previousWatermark = lastScan
        defer { UserDefaults.standard.set(Date(), forKey: Keys.lastScanAttempt) }
        do {
            // Follow every page of each search (Gmail returns at most a page at a time), deduped across searches.
            var refs: [GmailClient.MessageRef] = []
            var listedIds = Set<String>()
            var listComplete = true
            for q in Self.gmailQueries(since: previousWatermark, now: now) {
                let page = try await client.listAllMessages(query: q, pageSize: 100, maxPages: Self.maxListPages)
                if !page.complete { listComplete = false }
                for r in page.refs where listedIds.insert(r.id).inserted { refs.append(r) }
            }
            let unread = refs.filter { !seen.contains($0.id) && !known.contains($0.id) }
            let fresh = Array(unread.prefix(Self.maxEmailsPerScan))
            var messages: [GmailClient.Message] = []
            var start = 0
            while start < fresh.count {
                let chunk = Array(fresh[start..<min(fresh.count, start + 15)])
                messages += await client.messages(chunk, full: true)
                start += 15
            }
            let fetchFailures = fresh.count - messages.count
            let key = model.claudeKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let aiModel = OrderAI.model(fallback: model.aiModel)
            var aiCalls = 0
            var parsed: [ParsedOrderEmail] = []
            for m in messages {
                newlySeen.append(m.id)
                let input = OrderEmailInput(id: m.id, from: m.header("From") ?? "", subject: m.header("Subject") ?? "",
                                            date: m.date ?? now, snippet: m.snippet ?? "",
                                            body: String((m.plainText ?? "").prefix(8000)), labels: m.labelIds ?? [])
                let local = OrderEmailParser.parse(input)
                guard local != nil else { continue }   // marketing or nothing order-like: no AI call either
                var ai: ParsedOrderEmail?
                if !key.isEmpty, aiCalls < Self.maxAICallsPerScan {
                    aiCalls += 1
                    let answer = await OrderAI.ask(input, apiKey: key, model: aiModel)
                    ai = answer.parsed
                    // Claude read it and said it isn't an order email: trust that unless the text has a tracking number.
                    if answer.replied, ai == nil, local?.trackingNumber == nil { continue }
                }
                if let p = OrderAI.combine(local: local, ai: ai) { parsed.append(p) }
            }
            // Merge into the list as it is now: the Gmail and Claude calls above take a while, and an order
            // edited meanwhile (archived, marked delivered) must not be overwritten by the copy read at the start.
            let result = OrderMerge.merge(parsed, into: orders(store), now: now)
            let changed = result.orders.filter { result.changed.contains($0.id) }
            let saved = await save(changed, store: store)
            if saved {
                UserDefaults.standard.set(Self.mergeSeen(seenList, adding: newlySeen), forKey: Keys.seen)
                let backlog = unread.count - fresh.count
                if let mark = Self.scanWatermark(previous: previousWatermark, listComplete: listComplete,
                                                 fetchFailures: fetchFailures, backlog: backlog, now: now) {
                    UserDefaults.standard.set(mark, forKey: Keys.lastScan)
                }
                await notify(result.arrivals, orders: result.orders, settings: store.settings)
                lastScanNote = Self.scanNote(read: messages.count, updated: changed.count,
                                             unreadLeft: backlog + fetchFailures, listComplete: listComplete)
            } else {
                lastScanNote = store.lastError ?? "Couldn't save orders."
            }
        } catch let e as GmailError {
            lastScanNote = e.errorDescription
        } catch {
            lastScanNote = error.localizedDescription
        }
    }

    /// Pure: where the Gmail watermark goes after a scan. It only moves on (to `now`) when every email the
    /// searches matched was listed, fetched and read; otherwise it stays, and the remembered message ids keep
    /// the next scan from reading the same emails twice. Never moves backwards.
    static func scanWatermark(previous: Date?, listComplete: Bool, fetchFailures: Int, backlog: Int, now: Date) -> Date? {
        guard listComplete, fetchFailures <= 0, backlog <= 0 else { return previous }
        if let previous, previous > now { return previous }
        return now
    }

    /// Pure: the remembered message ids, oldest first, without repeats, capped to the newest `cap`.
    static func mergeSeen(_ old: [String], adding new: [String], cap: Int = seenCap) -> [String] {
        var keep = Set<String>()
        var newestFirst: [String] = []
        for id in Array(new.reversed()) + Array(old.reversed()) where keep.insert(id).inserted {
            newestFirst.append(id)
            if newestFirst.count >= max(0, cap) { break }
        }
        return Array(newestFirst.reversed())
    }

    /// Pure: the line under the list after a scan.
    static func scanNote(read: Int, updated: Int, unreadLeft: Int, listComplete: Bool) -> String {
        var s = "Read \(SiriSpeech.count(read, "email")) · " + (updated == 0 ? "nothing new" : "\(SiriSpeech.count(updated, "order")) updated")
        if unreadLeft > 0 { s += " · \(unreadLeft) more next scan" } else if !listComplete { s += " · more emails than one scan reads" }
        return s
    }

    // MARK: Carrier tracking

    /// Asks each carrier with a live API (USPS with your keys) about its open packages.
    func refreshTracking(store: LifeStore, force: Bool = false, only: Set<UUID>? = nil, now: Date = Date()) async {
        guard !isTracking, store.hasLoaded, force || Self.isDue(lastTrack, now: now) else { return }
        let candidates = orders(store).filter { o in
            o.isActive && o.trackingNumber != nil && (only?.contains(o.id) ?? true) && CarrierTrackers.tracker(for: o.carrier) != nil
        }
        guard !candidates.isEmpty else { return }
        isTracking = true
        defer { isTracking = false }
        var changed: [TrackedOrder] = []
        var arrivals: [UUID: PackageStatus] = [:]
        var firstError: String?
        for candidate in candidates.prefix(15) {
            guard let tracker = CarrierTrackers.tracker(for: candidate.carrier), let number = candidate.trackingNumber else { continue }
            do {
                let update = try await tracker.track(number)
                // Apply to the order as it is after the network call (it may have been edited or deleted meanwhile).
                guard var o = orders(store).first(where: { $0.id == candidate.id }), o.isActive else { continue }
                let before = o.status
                if OrderMerge.apply(update, to: &o) {
                    // "Updated" is when the package last moved (the carrier's time), not when we asked.
                    if update.statusDate == nil { o.lastUpdated = max(o.lastUpdated, now) }
                    changed.append(o)
                    OrderMerge.noteArrival(o, before: before, at: update.statusDate ?? now, now: now, into: &arrivals)
                }
            } catch let e as CarrierTrackingError {
                if e == .auth || e == .notSetUp { firstError = e.errorDescription; break }
                if firstError == nil, e != .notFound { firstError = e.errorDescription }
            } catch {
                if firstError == nil { firstError = "Couldn't reach USPS." }
            }
        }
        lastTrackingError = firstError
        UserDefaults.standard.set(now, forKey: Keys.lastTrack)
        if await save(changed, store: store) {
            await notify(arrivals, orders: orders(store), settings: store.settings)
        }
    }

    // MARK: Alerts

    /// One alert per package (grouped into one when more than two arrive at once). Respects the app's
    /// notification switch, quiet hours and this feature's own switch; never asks for permission.
    func notify(_ arrivals: [UUID: PackageStatus], orders: [TrackedOrder], settings: UserSettings?, now: Date = Date()) async {
        guard !arrivals.isEmpty, alertsOn, settings?.notificationsEnabled ?? false,
              await NotificationScheduler.shared.isAuthorized() else { return }
        let fire = QuietHours.adjust(now.addingTimeInterval(5), start: settings?.quietHoursStart, end: settings?.quietHoursEnd)
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
        let list = orders.filter { arrivals[$0.id] != nil }
        for n in Self.alerts(list, arrivals: arrivals) {
            await NotificationScheduler.shared.schedule(id: n.id, title: n.title, body: n.body, at: comps, repeats: false)
        }
    }

    struct Alert: Equatable { var id: String; var title: String; var body: String }

    /// Pure: the alerts for these arrivals.
    static func alerts(_ list: [TrackedOrder], arrivals: [UUID: PackageStatus]) -> [Alert] {
        if list.count > 2 {
            let delivered = list.filter { arrivals[$0.id] == .delivered }.count
            let out = list.count - delivered
            var parts: [String] = []
            if out > 0 { parts.append("\(SiriSpeech.count(out, "package")) out for delivery") }
            if delivered > 0 { parts.append("\(SiriSpeech.count(delivered, "package")) delivered") }
            return [Alert(id: "orders.group", title: "Packages", body: parts.joined(separator: ", "))]
        }
        return list.compactMap { o in
            guard let s = arrivals[o.id] else { return nil }
            return Alert(id: "orders.\(o.id.uuidString).\(s.rawValue)", title: s == .delivered ? "Delivered" : "Out for delivery",
                         body: PackagesSummary.name(o))
        }
    }
}
