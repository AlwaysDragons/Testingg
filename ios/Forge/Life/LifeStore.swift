import Foundation
import Observation

/// The life dashboard's state: everything loaded from Supabase, kept fresh by realtime.
/// Views read from here and call its actions; writes go to Supabase and realtime confirms them.
@Observable
@MainActor
final class LifeStore {
    private(set) var areas: [Area] = []
    private(set) var items: [Item] = [] { didSet { itemIndex = nil } }
    private(set) var logs: [LogEntry] = [] { didSet { logIndex = nil } }
    private(set) var metrics: [Metric] = [] { didSet { metricIndex = nil } }
    private(set) var reminders: [Reminder] = []
    private(set) var settings: UserSettings?
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    var lastError: String?
    /// When the dashboard last loaded from the server (or the saved copy's time when offline).
    var lastSynced: Date?

    private(set) var repo: LifeRepository?
    private var realtime: RealtimeClient?
    private var pendingReload: Set<String> = []
    private var reloadTask: Task<Void, Never>?
    /// The full reload in flight; overlapping `reloadAll()` calls join it (plus one trailing run) instead of
    /// each fetching every table again (launch, pull-to-refresh, after every chat reply, Siri changes ...).
    @ObservationIgnored private var reloadAllTask: Task<Void, Never>?
    @ObservationIgnored private var reloadAllAgain = false
    /// Per-area rows, rebuilt lazily after the arrays change (see `LifeIndex`).
    @ObservationIgnored private var itemIndex: LifeIndex<Item>?
    @ObservationIgnored private var logIndex: LifeIndex<LogEntry>?
    @ObservationIgnored private var metricIndex: LifeIndex<Metric>?
    /// Debounced offline-cache write after realtime reloads (a burst of changes saves once).
    @ObservationIgnored private var cacheSaveTask: Task<Void, Never>?

    /// Device-only extras other features register (e.g. calendar events); not stored in Supabase.
    var onReloaded: [@MainActor () -> Void] = []

    // MARK: Connection

    /// Call when sign-in state changes. Loads everything and starts realtime.
    func connect(_ client: SupabaseClient?) async {
        guard let client else { disconnect(); return }
        if repo?.client === client { return }
        // Swap state before the first await so a second connect (or a disconnect) meanwhile sees it.
        let old = realtime
        repo = LifeRepository(client: client)
        let rt = RealtimeClient(client: client) { [weak self] table in
            Task { @MainActor in self?.scheduleReload(table) }
        }
        realtime = rt
        await old?.stop()
        // Show the last saved dashboard right away (no signal, slow network); fresh data replaces it.
        if !hasLoaded, let uid = await client.userId,
           let cached = await Task.detached(priority: .userInitiated, operation: { LifeCache.load(userId: uid) }).value,
           repo?.client === client, !hasLoaded {
            areas = cached.areas; items = cached.items; logs = cached.logs
            metrics = cached.metrics; reminders = cached.reminders; settings = cached.settings
            lastSynced = cached.saved
        }
        // Listen before loading, so a change made while the first load runs isn't missed
        // (its event reloads that table; generations keep the newer result).
        if realtime === rt, repo?.client === client { await rt.start() }
        await reloadAll()
        await syncTimezone()
        // Signed out or switched account while loading: don't leave a socket nobody will stop.
        if realtime !== rt { await rt.stop() }
    }

    func disconnect() {
        let rt = realtime
        Task { await rt?.stop() }
        realtime = nil
        repo = nil
        reloadTask?.cancel()
        cacheSaveTask?.cancel()
        cacheSaveTask = nil
        pendingReload = []
        areas = []; items = []; logs = []; metrics = []; reminders = []; settings = nil
        hasLoaded = false
        // Signed out: the previous account's reminder notifications must not keep firing
        // (remindersChanged skips a disconnected store, so nothing else clears them).
        Task { await NotificationScheduler.shared.reschedule([], settings: nil) }
        WidgetBridge.clear()
        LifeCache.clear()
    }

    var isConnected: Bool { repo != nil }

    // MARK: Loading

    func reloadAll() async {
        if let running = reloadAllTask {
            // A reload is already running: it may have started before your write, so it runs once more after.
            reloadAllAgain = true
            await running.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            repeat {
                self.reloadAllAgain = false
                await self.loadEverything()
            } while self.reloadAllAgain
            self.reloadAllTask = nil   // same main-actor turn as the loop's last check: no request slips between
        }
        reloadAllTask = task
        await task.value
    }

    /// Fetches every core table at once. A table that fails keeps what's shown; the others still update.
    private func loadEverything() async {
        guard let repo else { return }
        isLoading = true
        defer { isLoading = false }
        let generation = nextGeneration()
        async let a = Self.fetch(true) { try await repo.areas() }
        async let i = Self.fetch(true) { try await repo.items() }
        async let l = Self.fetch(true) { try await repo.logs() }
        async let m = Self.fetch(true) { try await repo.metrics() }
        async let r = Self.fetch(true) { try await repo.reminders() }
        async let s = Self.fetch(true) { try await repo.settings() }
        let loaded = await (a, i, l, m, r, s)
        guard isCurrent(repo) else { return }   // signed out / switched account while loading
        // A table reload that started later (e.g. right after a write) may already have landed.
        var failure: Error?
        if let v = take(loaded.0, "areas", generation, &failure) { areas = v }
        if let v = take(loaded.1, "items", generation, &failure) { items = v }
        if let v = take(loaded.2, "logs", generation, &failure) { logs = v }
        if let v = take(loaded.3, "metrics", generation, &failure) { metrics = v }
        if let v = take(loaded.4, "reminders", generation, &failure) { reminders = v }
        if let v = take(loaded.5, "user_settings", generation, &failure) { settings = v }
        if let failure {
            // A refresh cut short (pull-to-refresh released, view left) is not a sync failure.
            if !ChatStore.isCancellation(failure) { lastError = PlainError.message(failure) }
            if hasLoaded || !areas.isEmpty { onReloaded.forEach { $0() } }
            return
        }
        hasLoaded = true
        lastError = nil
        lastSynced = Date()
        onReloaded.forEach { $0() }
        saveCache(repo.client)
    }

    /// Runs one fetch (when `wanted`), keeping its error instead of cancelling the fetches beside it.
    private nonisolated static func fetch<T: Sendable>(_ wanted: Bool, _ body: @Sendable () async throws -> T) async -> Result<T, Error>? {
        guard wanted else { return nil }
        do { return .success(try await body()) } catch { return .failure(error) }
    }

    /// The fetched value if it is newer than what the table shows; records the first error.
    private func take<T>(_ result: Result<T, Error>?, _ table: String, _ generation: Int, _ failure: inout Error?) -> T? {
        switch result {
        case .success(let v)?: return isFresher(table, generation) ? v : nil
        case .failure(let e)?: if failure == nil { failure = e }; return nil
        case nil: return nil
        }
    }

    /// Batches realtime events so a burst of changes causes one reload per table.
    func scheduleReload(_ table: String) {
        if table == RealtimeClient.everything { pendingReload.formUnion(Self.allTables) } else { pendingReload.insert(table) }
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            let tables = self.pendingReload
            self.pendingReload = []
            self.reloadTask = nil
            // Its own task: a later event cancels only the wait above, never a fetch already running
            // (cancelling it dropped those tables, which then stayed stale until the next change).
            Task { await self.reload(tables) }
        }
    }

    /// Every table the app shows (core ones here, the rest reloaded by `onTableChange` hooks).
    static let allTables: Set<String> = ["areas", "items", "logs", "metrics", "reminders", "user_settings",
                                         "ai_messages", "captures", "checkins", "journal_entries", "insights", "people", "interactions"]

    func reload(_ tables: Set<String>) async {
        guard let repo else { return }
        // The tables load side by side (a reconnect reloads all six), not one after another.
        // Results that arrive after a sign-out / account switch are dropped.
        // Overlapping reloads (realtime + after a write) can finish out of order: an older fetch
        // never overwrites a newer one (it would briefly undo a change you just made).
        let g = nextGeneration()
        async let a = Self.fetch(tables.contains("areas")) { try await repo.areas() }
        async let i = Self.fetch(tables.contains("items")) { try await repo.items() }
        async let l = Self.fetch(tables.contains("logs")) { try await repo.logs() }
        async let m = Self.fetch(tables.contains("metrics")) { try await repo.metrics() }
        async let r = Self.fetch(tables.contains("reminders")) { try await repo.reminders() }
        async let s = Self.fetch(tables.contains("user_settings")) { try await repo.settings() }
        let loaded = await (a, i, l, m, r, s)
        guard isCurrent(repo) else { return }
        var failure: Error?
        if let v = take(loaded.0, "areas", g, &failure) { areas = v }
        if let v = take(loaded.1, "items", g, &failure) { items = v }
        if let v = take(loaded.2, "logs", g, &failure) { logs = v }
        if let v = take(loaded.3, "metrics", g, &failure) { metrics = v }
        if let v = take(loaded.4, "reminders", g, &failure) { reminders = v }
        if let v = take(loaded.5, "user_settings", g, &failure) { settings = v }
        if let failure, !ChatStore.isCancellation(failure) { lastError = PlainError.message(failure) }
        if failure == nil, !tables.isDisjoint(with: Self.coreTables) {
            // A reload that covered every core table (realtime reconnect) is as good as a full load:
            // the "Couldn't sync" card and its "Showing data from …" time move on too.
            if tables.isSuperset(of: Self.coreTables) {
                lastError = nil
                lastSynced = Date()
                hasLoaded = true
            }
            // Keep the saved copy current, so a launch without signal shows the latest changes.
            if hasLoaded { scheduleCacheSave(repo.client) }
        }
        onTableChange.forEach { $0(tables) }
    }

    /// The tables `reload` fetches itself (the rest are reloaded by `onTableChange` hooks).
    static let coreTables: Set<String> = ["areas", "items", "logs", "metrics", "reminders", "user_settings"]

    /// True when the dashboard hasn't loaded within `maxAge` (or never has).
    nonisolated static func needsRefresh(lastSynced: Date?, now: Date, maxAge: TimeInterval) -> Bool {
        guard let lastSynced else { return true }
        // A clock moved backwards (travel, manual change) also counts as stale.
        return now.timeIntervalSince(lastSynced) >= maxAge || lastSynced > now.addingTimeInterval(60)
    }

    /// Back in the app after a while: reload right away instead of waiting for realtime to reconnect
    /// (its backoff adds a few seconds before the first event). Nothing happens while a load is running.
    func refreshIfStale(maxAge: TimeInterval = 120, now: Date = Date()) async {
        guard isConnected, !isLoading, Self.needsRefresh(lastSynced: lastSynced, now: now, maxAge: maxAge) else { return }
        await reloadAll()
    }

    private func scheduleCacheSave(_ client: SupabaseClient) {
        cacheSaveTask?.cancel()
        let task: Task<Void, Never> = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self, self.repo?.client === client else { return }
            self.cacheSaveTask = nil
            self.saveCache(client)
        }
        cacheSaveTask = task
    }

    /// Saves what's on screen for the next launch (off the main thread).
    private func saveCache(_ client: SupabaseClient) {
        let (a, i, l, m, r, s) = (areas, items, logs, metrics, reminders, settings)
        Task.detached(priority: .utility) {
            guard let uid = await client.userId else { return }
            LifeCache.save(.init(userId: uid, saved: Date(), areas: a, items: i, logs: l, metrics: m, reminders: r, settings: s))
        }
    }

    private func isCurrent(_ r: LifeRepository) -> Bool { repo?.client === r.client }

    /// Fetch generations: each fetch takes a number when it starts; a table only takes results
    /// from a fetch newer than the one it last applied.
    private var fetchCounter = 0
    private var appliedGeneration: [String: Int] = [:]

    private func nextGeneration() -> Int {
        fetchCounter += 1
        return fetchCounter
    }

    private func isFresher(_ table: String, _ generation: Int) -> Bool {
        guard generation > appliedGeneration[table, default: 0] else { return false }
        appliedGeneration[table] = generation
        return true
    }

    /// Other features (check-ins, captures, ...) reload their own tables on realtime events.
    var onTableChange: [@MainActor (Set<String>) -> Void] = []

    // MARK: Derived

    /// Area ids the current Focus filter allows on Home (nil = all). Set by the app from `FocusAreas`.
    var focusVisible: Set<String>?

    var visibleAreas: [Area] { areas.filter { !$0.hidden } }
    var homeAreas: [Area] {
        let allowed = focusVisible
        return visibleAreas.filter { area in area.pinned && (allowed.map { $0.contains(area.id.uuidString) } ?? true) }
    }

    func area(_ id: UUID?) -> Area? { id.flatMap { id in areas.first { $0.id == id } } }
    func area(named name: String) -> Area? { areas.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    // Grouped once per load (see `LifeIndex`); reading the array first keeps views observing it.
    func items(in area: Area) -> [Item] {
        let all = items
        if let itemIndex { return itemIndex[area.id] }
        let index = LifeIndex(all) { $0.areaId }
        itemIndex = index
        return index[area.id]
    }
    func logs(in area: Area) -> [LogEntry] {
        let all = logs
        if let logIndex { return logIndex[area.id] }
        let index = LifeIndex(all) { $0.areaId }
        logIndex = index
        return index[area.id]
    }
    /// An area's metrics. Saved readiness points without body data behind them are left out
    /// (see `ReadinessGate.supportedMetrics`): they stay in the database but are never shown.
    /// The gate groups by area itself, so running it once over everything gives each area the same rows.
    func metrics(in area: Area) -> [Metric] {
        let all = metrics
        if let metricIndex { return metricIndex[area.id] }
        let index = LifeIndex(ReadinessGate.supportedMetrics(all)) { $0.areaId }
        metricIndex = index
        return index[area.id]
    }
    func reminders(in area: Area) -> [Reminder] { reminders.filter { $0.areaId == area.id } }
    func children(of item: Item) -> [Item] { items.filter { $0.parentId == item.id } }

    func data(for area: Area, gym: (workouts: Int, target: Int)? = nil, readiness: Int? = nil) -> Summaries.AreaData {
        Summaries.AreaData(area: area, items: items(in: area), logs: logs(in: area), metrics: metrics(in: area),
                           workoutsThisWeek: gym?.workouts, weeklyTarget: gym?.target, readiness: readiness,
                           income: area.kind == "finance" ? MoneyIncome.current(expenses: nil) : nil)
    }

    var today: Summaries.Today { Summaries.today(items: items, reminders: reminders, logs: logs) }

    func isEnabled(_ feature: Feature) -> Bool { settings?.features[feature.rawValue]?.bool ?? false }

    // MARK: Actions (optimistic where it matters for feel; realtime reconciles)

    /// Runs a write; false (with `lastError`) on failure so views can keep what was typed.
    @discardableResult
    func perform(_ work: @escaping (LifeRepository) async throws -> Void) async -> Bool {
        guard let repo else { return false }
        do {
            try await work(repo)
            lastError = nil
            return true
        } catch {
            lastError = PlainError.message(error)
            return false
        }
    }

    func setDone(_ item: Item, _ done: Bool) async {
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            items[i].status = done ? "done" : "not_started"
            items[i].completedAt = done ? Date() : nil
            if done { items[i].progress = 100 }
        }
        // A milestone: its goal's progress moves right away too (the database trigger confirms it on reload).
        if let pid = item.parentId, let pi = items.firstIndex(where: { $0.id == pid }) {
            let kids = items.filter { $0.parentId == pid }
            let updated = GoalRollup.parent(items[pi], children: kids)
            items[pi] = updated
        }
        await perform { try await $0.setItemDone(item.id, done: done) }
        await reload(["items"])
    }

    func delete(_ item: Item) async {
        items.removeAll { $0.id == item.id }
        await perform { try await $0.deleteItem(item.id) }
        await reload(["items"])   // brings the item back if the delete failed
    }

    @discardableResult
    func addItem(to area: Area, title: String, due: Date? = nil, priority: Int = 0, recurrence: String? = nil, parent: Item? = nil) async -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return true }
        let ok = await perform { try await $0.createItem(areaId: area.id, title: t, dueDate: due, priority: priority, recurrence: recurrence, parentId: parent?.id) }
        await reload(["items"])
        return ok
    }

    func update(_ item: Item, _ fields: Row) async {
        await perform { try await $0.updateItem(item.id, fields) }
        await reload(["items"])
    }

    @discardableResult
    func addLog(to area: Area, item: Item? = nil, note: String?, data: JSONValue = .emptyObject) async -> Bool {
        let ok = await perform { try await $0.addLog(areaId: area.id, itemId: item?.id, note: note, data: data) }
        await reload(["logs"])
        return ok
    }

    func addMetric(to area: Area, name: String, value: Double, unit: String?, data: JSONValue = .emptyObject) async {
        await perform { try await $0.addMetric(areaId: area.id, name: name, value: value, unit: unit, data: data) }
        await reload(["metrics"])
    }

    @discardableResult
    func createArea(name: String, kind: String, icon: String?, color: String?) async -> Area? {
        guard let repo else { return nil }
        do {
            let a = try await repo.createArea(name: name, kind: kind, icon: icon, color: color, sortOrder: (areas.map(\.sortOrder).max() ?? 0) + 1)
            await reload(["areas"])
            return a
        } catch {
            lastError = PlainError.message(error)
            return nil
        }
    }

    func updateArea(_ area: Area, _ fields: Row) async {
        await perform { try await $0.updateArea(area.id, fields) }
        await reload(["areas"])
    }

    func deleteArea(_ area: Area) async {
        await perform { try await $0.deleteArea(area.id) }
        await reload(["areas", "items", "logs", "metrics"])
    }

    /// Saves a new card order (sort_order = position).
    func reorder(_ ordered: [Area]) async {
        let changed = ordered.enumerated().filter { $0.element.sortOrder != $0.offset }
        for (i, a) in changed { if let idx = areas.firstIndex(where: { $0.id == a.id }) { areas[idx].sortOrder = i } }
        areas.sort { $0.sortOrder < $1.sortOrder }
        await perform { repo in for (i, a) in changed { try await repo.updateArea(a.id, ["sort_order": .int(i)]) } }
        await reload(["areas"])   // a failed save must not leave a local-only order
    }

    func setFeature(_ feature: Feature, _ on: Bool) async {
        guard let s = settings else { return }
        let features = s.features.setting(feature.rawValue, .bool(on))
        settings?.features = features
        await updateSettings(["features": features])
    }

    /// Keeps the server's timezone in step with the device, so the assistant reads "6pm" as your 6pm.
    func syncTimezone(_ zone: TimeZone = .current) async {
        guard let s = settings, s.timezone != zone.identifier else { return }
        await updateSettings(["timezone": .string(zone.identifier)])
    }

    func updateSettings(_ fields: Row) async {
        guard let userId = await repo?.client.userId else { return }
        await perform { try await $0.updateSettings(userId: userId, fields) }
        await reload(["user_settings"])
    }
}
