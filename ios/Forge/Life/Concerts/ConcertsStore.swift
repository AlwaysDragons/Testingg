import Foundation
import Observation
import WidgetKit

/// Concerts Claude Duet found (the `concerts` table), kept fresh by the app's realtime connection.
/// The app only writes `decision` + `decided_at` (Yes / No / Undo) and `songs` (a preview URL found once).
@Observable
@MainActor
final class ConcertsStore {
    static let shared = ConcertsStore()
    /// Set once the Home card was added for the first show (so removing it later sticks).
    static let homeCardKey = "concerts.home_card_added"
    static let widgetKind = "ConcertsWidget"

    private(set) var concerts: [Concert] = []
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    var lastError: String?
    /// The last load failed for want of a connection.
    private(set) var lastErrorOffline = false
    /// Artist photos and top songs (Deezer / iTunes, cached on the phone; never written to the database).
    let artists: ConcertArtists
    /// Song chips being looked up, and ones neither service has (player keys).
    private(set) var lookingUp: Set<String> = []
    private(set) var previewMisses: Set<String> = []

    @ObservationIgnored private weak var store: LifeStore?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var resolving: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.artists = ConcertArtists()
    }

    /// Wires reloads to the app's loads and realtime events. Call once the LifeStore hooks are set up.
    func attach(store: LifeStore) {
        self.store = store
        store.onReloaded.append { [weak self] in self?.scheduleReload() }
        store.onTableChange.append { [weak self] tables in
            // A reconnect reloads every table the app knows; concerts too.
            if tables.contains("concerts") || tables == LifeStore.allTables { self?.scheduleReload() }
        }
        scheduleReload()
    }

    private func scheduleReload() {
        loadTask?.cancel()
        loadTask = Task { [weak self] in await self?.reload() }
    }

    /// Shows from 90 days ago on (enough for the Past tab), soonest first.
    func reload(now: Date = Date()) async {
        guard let repo = store?.repo else {
            if !concerts.isEmpty || hasLoaded { concerts = []; hasLoaded = false; ConcertsGlance.clear() }
            return
        }
        isLoading = true
        defer { isLoading = false }
        let since = LifeCoding.dayString(now.addingTimeInterval(-90 * 86_400))
        do {
            let rows: [Concert] = try await repo.getAll("concerts", ["select": "*", "show_date": "gte.\(since)",
                                                                       "order": "show_date.asc,show_time.asc.nullslast,artist.asc,id.asc"], max: 2000)
            guard !Task.isCancelled, store?.repo?.client === repo.client else { return }
            concerts = rows
            hasLoaded = true
            lastError = nil
            lastErrorOffline = false
            addHomeCardIfFirst()
            writeGlance(now: now)
        } catch where ChatStore.isCancellation(error) {
        } catch {
            // Most likely the concerts migration isn't applied yet: the screen says so instead of crashing.
            lastError = PlainError.message(error)
            lastErrorOffline = ChatStore.isOffline(error)
        }
    }

    // MARK: Reading

    var today: String { LifeCoding.dayString(Date()) }

    func list(_ filter: ConcertFilter) -> [Concert] { ConcertList.filtered(concerts, filter, today: today) }

    func summary(now: Date = Date()) -> ConcertsSummary { ConcertsSummary.build(concerts, today: LifeCoding.dayString(now)) }

    /// "Concerts (from Claude Duet): 3 pending (next: Hozier · Oak Mountain · Sat, recommended)". Nil with nothing to say.
    func contextLine(now: Date = Date()) -> String? {
        guard store?.isConnected == true else { return nil }
        return summary(now: now).contextLine(now: now)
    }

    // MARK: Writing

    /// Yes / No (or back to pending). Optimistic; returns the decision it replaced (for Undo), nil when it failed.
    @discardableResult
    func decide(_ concert: Concert, _ decision: ConcertDecision, now: Date = Date()) async -> (decision: ConcertDecision, at: Date?)? {
        guard let repo = store?.repo, let i = concerts.firstIndex(where: { $0.id == concert.id }) else { return nil }
        let old = (concerts[i].decision, concerts[i].decidedAt)
        let at: Date? = decision == .pending ? nil : now
        concerts[i].decision = decision
        concerts[i].decidedAt = at
        do {
            try await repo.patch("concerts", id: concert.id, ConcertWrite.decision(decision, at: at))
            writeGlance(now: now)
            return (decision: old.0, at: old.1)
        } catch {
            if let j = concerts.firstIndex(where: { $0.id == concert.id }) { concerts[j].decision = old.0; concerts[j].decidedAt = old.1 }
            lastError = PlainError.message(error)
            return nil
        }
    }

    /// Puts back exactly what a decision replaced (Undo).
    func restore(_ concert: Concert, decision: ConcertDecision, at: Date?) async {
        guard let repo = store?.repo, let i = concerts.firstIndex(where: { $0.id == concert.id }) else { return }
        concerts[i].decision = decision
        concerts[i].decidedAt = decision == .pending ? nil : (at ?? Date())
        do {
            try await repo.patch("concerts", id: concert.id, ConcertWrite.decision(decision, at: concerts[i].decidedAt))
        } catch {
            lastError = PlainError.message(error)
            await reload()
        }
        writeGlance()
    }

    /// The preview URL for a song chip: the saved one while it still plays, else looked up (Deezer, then iTunes)
    /// and saved into `songs`. Nil when neither service has it (the chip then offers Spotify / YouTube Music).
    func previewURL(for concert: Concert, songIndex: Int) async -> URL? {
        if let url = usablePreview(concert.id, songIndex) { return url }
        await resolvePreviews(concert)
        return usablePreview(concert.id, songIndex)
    }

    private func usablePreview(_ id: UUID, _ index: Int) -> URL? {
        guard let c = concerts.first(where: { $0.id == id }), c.songs.indices.contains(index) else { return nil }
        let key = ConcertPreviewPlayer.key(c, index)
        guard ConcertPreviewExpiry.isUsable(c.songs[index].previewUrl), !ConcertPreviewPlayer.shared.failed.contains(key),
              let s = c.songs[index].previewUrl else { return nil }
        return URL(string: s)
    }

    /// What a song chip does right now (play, looking up, or open in a music app).
    func chipMode(_ concert: Concert, _ index: Int) -> ConcertChipMode {
        guard concert.songs.indices.contains(index) else { return .open }
        let key = ConcertPreviewPlayer.key(concert, index)
        return ConcertChipMode.mode(previewURL: concert.songs[index].previewUrl, isLookingUp: lookingUp.contains(key),
                                    lookupFailed: previewMisses.contains(key), playbackFailed: ConcertPreviewPlayer.shared.failed.contains(key))
    }

    /// Looks up every song of a show that has no working preview yet (all at once), then saves what was found in
    /// one write of `songs`. Rows call this when they appear, so chips usually know before they're tapped.
    func resolvePreviews(_ concert: Concert) async {
        if let running = resolving[concert.id] { await running.value; return }
        let current = concerts.first(where: { $0.id == concert.id }) ?? concert
        let failedKeys = ConcertPreviewPlayer.shared.failed
        let todo: [(index: Int, title: String)] = current.songs.indices.compactMap { (i: Int) -> (index: Int, title: String)? in
            let key = ConcertPreviewPlayer.key(current, i)
            guard !previewMisses.contains(key) else { return nil }
            let works = ConcertPreviewExpiry.isUsable(current.songs[i].previewUrl) && !failedKeys.contains(key)
            return works ? nil : (index: i, title: current.songs[i].title)
        }
        guard !todo.isEmpty else { return }
        let artist = current.artist
        let id = current.id
        let keys = todo.map { ConcertPreviewPlayer.key(current, $0.index) }
        lookingUp.formUnion(keys)
        let task = Task { [weak self] in
            let results = await withTaskGroup(of: PreviewResult.self, returning: [PreviewResult].self) { group in
                for item in todo {
                    let index = item.index, title = item.title
                    group.addTask { PreviewResult(index: index, title: title, outcome: await ConcertMusicAPI.preview(artist: artist, title: title)) }
                }
                var out: [PreviewResult] = []
                for await r in group { out.append(r) }
                return out
            }
            await self?.apply(results, to: id)
        }
        resolving[id] = task
        await task.value
        resolving[id] = nil
        lookingUp.subtract(keys)
    }

    private struct PreviewResult: Sendable {
        let index: Int
        let title: String
        let outcome: ConcertMusicAPI.PreviewOutcome
    }

    private func apply(_ results: [PreviewResult], to id: UUID) async {
        guard let i = concerts.firstIndex(where: { $0.id == id }) else { return }
        let row = concerts[i]
        var songs = row.songs
        var changed = false
        for r in results where songs.indices.contains(r.index) && songs[r.index].title == r.title {
            let key = ConcertPreviewPlayer.key(row, r.index)
            switch r.outcome {
            case .found(let url):
                if songs[r.index].previewUrl != url { songs[r.index].previewUrl = url; changed = true }
                ConcertPreviewPlayer.shared.clearFailed(key)
            case .none, .failed:
                previewMisses.insert(key)
            }
        }
        guard changed else { return }
        concerts[i].songs = songs
        // Only `songs` changes.
        if let repo = store?.repo { try? await repo.patch("concerts", id: id, ConcertWrite.songsRow(songs)) }
    }

    /// Pull to refresh: reload the shows and try again every lookup that failed this session.
    func refresh() async {
        previewMisses = []
        ConcertPreviewPlayer.shared.clearFailed()
        artists.clearFailures()
        await reload()
    }

    // MARK: Home card and Home Screen widget

    /// The Home card stays out of sight until Claude Duet has sent the first show; then it's added once.
    private func addHomeCardIfFirst() {
        guard !concerts.isEmpty, !defaults.bool(forKey: Self.homeCardKey) else { return }
        defaults.set(true, forKey: Self.homeCardKey)
        let layout = HomeLayoutStore.shared
        guard !layout.layout.widgets.contains(where: { $0.kind == .concerts }) else { return }
        layout.edit(undoable: false) { l in _ = l.add(.concerts, size: .wide, atTop: false) }
    }

    private func writeGlance(now: Date = Date()) {
        let s = summary(now: now)
        let lead = s.nextYes ?? s.next
        let show = lead.flatMap { c -> ConcertsGlance.Show? in
            guard let day = c.day() else { return nil }
            return .init(artist: c.artist, venue: c.venue,
                         when: [ConcertFormat.day(c.showDate), ConcertFormat.time(c.showTime)].compactMap { $0 }.joined(separator: " · "),
                         day: day, going: c.decision == .yes, recommended: c.recommended)
        }
        if ConcertsGlance(updated: now, pending: s.pending, show: show).save() {
            WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
        }
    }
}
