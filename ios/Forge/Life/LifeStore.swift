import Foundation
import Observation

/// The life dashboard's state: everything loaded from Supabase, kept fresh by realtime.
/// Views read from here and call its actions; writes go to Supabase and realtime confirms them.
@Observable
@MainActor
final class LifeStore {
    private(set) var areas: [Area] = []
    private(set) var items: [Item] = []
    private(set) var logs: [LogEntry] = []
    private(set) var metrics: [Metric] = []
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
        await reloadAll()
        await syncTimezone()
        // Signed out or switched account while loading: don't start a socket nobody will stop.
        guard repo?.client === client else { return }
        await rt.start()
    }

    func disconnect() {
        let rt = realtime
        Task { await rt?.stop() }
        realtime = nil
        repo = nil
        reloadTask?.cancel()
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
        guard let repo else { return }
        isLoading = true
        defer { isLoading = false }
        let generation = nextGeneration()
        do {
            async let a = repo.areas()
            async let i = repo.items()
            async let l = repo.logs()
            async let m = repo.metrics()
            async let r = repo.reminders()
            async let s = repo.settings()
            let loaded = try await (a, i, l, m, r, s)
            guard isCurrent(repo) else { return }   // signed out / switched account while loading
            // A table reload that started later (e.g. right after a write) may already have landed.
            if isFresher("areas", generation) { areas = loaded.0 }
            if isFresher("items", generation) { items = loaded.1 }
            if isFresher("logs", generation) { logs = loaded.2 }
            if isFresher("metrics", generation) { metrics = loaded.3 }
            if isFresher("reminders", generation) { reminders = loaded.4 }
            if isFresher("user_settings", generation) { settings = loaded.5 }
            hasLoaded = true
            lastError = nil
            lastSynced = Date()
            onReloaded.forEach { $0() }
            saveCache(repo.client)
        } catch where ChatStore.isCancellation(error) {
            // A refresh cut short (pull-to-refresh released, view left) is not a sync failure.
        } catch {
            lastError = error.localizedDescription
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
            await self.reload(tables)
        }
    }

    /// Every table the app shows (core ones here, the rest reloaded by `onTableChange` hooks).
    static let allTables: Set<String> = ["areas", "items", "logs", "metrics", "reminders", "user_settings",
                                         "ai_messages", "captures", "checkins", "journal_entries", "insights", "people", "interactions"]

    func reload(_ tables: Set<String>) async {
        guard let repo else { return }
        do {
            // Results that arrive after a sign-out / account switch are dropped.
            // Overlapping reloads (realtime + after a write) can finish out of order: an older fetch
            // never overwrites a newer one (it would briefly undo a change you just made).
            if tables.contains("areas") { let g = nextGeneration(); let v = try await repo.areas(); if isCurrent(repo), isFresher("areas", g) { areas = v } }
            if tables.contains("items") { let g = nextGeneration(); let v = try await repo.items(); if isCurrent(repo), isFresher("items", g) { items = v } }
            if tables.contains("logs") { let g = nextGeneration(); let v = try await repo.logs(); if isCurrent(repo), isFresher("logs", g) { logs = v } }
            if tables.contains("metrics") { let g = nextGeneration(); let v = try await repo.metrics(); if isCurrent(repo), isFresher("metrics", g) { metrics = v } }
            if tables.contains("reminders") { let g = nextGeneration(); let v = try await repo.reminders(); if isCurrent(repo), isFresher("reminders", g) { reminders = v } }
            if tables.contains("user_settings") { let g = nextGeneration(); let v = try await repo.settings(); if isCurrent(repo), isFresher("user_settings", g) { settings = v } }
            guard isCurrent(repo) else { return }
            onTableChange.forEach { $0(tables) }
        } catch where ChatStore.isCancellation(error) {
        } catch {
            lastError = error.localizedDescription
        }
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
        visibleAreas.filter { $0.pinned && (focusVisible == nil || focusVisible!.contains($0.id.uuidString)) }
    }

    func area(_ id: UUID?) -> Area? { id.flatMap { id in areas.first { $0.id == id } } }
    func area(named name: String) -> Area? { areas.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    func items(in area: Area) -> [Item] { items.filter { $0.areaId == area.id } }
    func logs(in area: Area) -> [LogEntry] { logs.filter { $0.areaId == area.id } }
    /// An area's metrics. Saved readiness points without body data behind them are left out
    /// (see `ReadinessGate.supportedMetrics`): they stay in the database but are never shown.
    func metrics(in area: Area) -> [Metric] { ReadinessGate.supportedMetrics(metrics.filter { $0.areaId == area.id }) }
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
            lastError = error.localizedDescription
            return false
        }
    }

    func setDone(_ item: Item, _ done: Bool) async {
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            items[i].status = done ? "done" : "not_started"
            items[i].completedAt = done ? Date() : nil
            if done { items[i].progress = 100 }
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
            lastError = error.localizedDescription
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
