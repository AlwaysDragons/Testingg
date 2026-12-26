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

    @ObservationIgnored private weak var store: LifeStore?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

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
            addHomeCardIfFirst()
            writeGlance(now: now)
        } catch where ChatStore.isCancellation(error) {
        } catch {
            // Most likely the concerts migration isn't applied yet: the screen says so instead of crashing.
            lastError = PlainError.message(error)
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

    /// The preview URL for a song: the saved one, else looked up on iTunes once and saved into `songs`.
    func previewURL(for concert: Concert, songIndex: Int) async -> URL? {
        let current = concerts.first(where: { $0.id == concert.id }) ?? concert
        guard current.songs.indices.contains(songIndex) else { return nil }
        let song = current.songs[songIndex]
        if let s = song.previewUrl, let url = URL(string: s) { return url }
        guard let found = await ITunesPreview.lookup(artist: current.artist, song: song.title), let url = URL(string: found) else { return nil }
        // Save it (only `songs` changes), from the freshest copy so nothing else in the list is lost.
        if let i = concerts.firstIndex(where: { $0.id == concert.id }), concerts[i].songs.indices.contains(songIndex) {
            let songs = ConcertWrite.songs(concerts[i].songs, settingPreview: found, at: songIndex)
            concerts[i].songs = songs
            if let repo = store?.repo { try? await repo.patch("concerts", id: concert.id, ConcertWrite.songsRow(songs)) }
        }
        return url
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
