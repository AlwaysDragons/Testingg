import Foundation
import Observation

/// Artist photos, fan counts and top songs for the Concerts pages, looked up on Deezer / iTunes and cached per
/// artist in memory and in a small JSON file in Caches (a week; "not found" for a day), so an artist page opens
/// instantly the second time. Nothing here is written to the database. Reached through `ConcertsStore.artists`.
@Observable
@MainActor
final class ConcertArtists {
    enum Status: Equatable, Sendable {
        case loading
        case ready
        case notFound
        case failed(offline: Bool)
    }

    private(set) var profiles: [String: ArtistProfile] = [:]
    private var statuses: [String: Status] = [:]
    /// Artists being looked up or waiting in the queue (by key).
    private(set) var fetching: Set<String> = []

    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var queue: [String] = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private let fileName: String?

    /// `fileName` nil keeps everything in memory (tests).
    init(fileName: String? = "concert-artists-v1.json") {
        self.fileName = fileName
        loadDisk()
    }

    // MARK: Reading

    func profile(_ artist: String) -> ArtistProfile? {
        return profiles[ConcertText.key(artist)]
    }

    func isFetching(_ artist: String) -> Bool { fetching.contains(ConcertText.key(artist)) }

    func status(_ artist: String) -> Status? {
        let k = ConcertText.key(artist)
        if let s = statuses[k] { return s }
        guard let p = profiles[k] else { return nil }
        return p.found ? .ready : .notFound
    }

    // MARK: Loading

    /// For list rows (photo, top 3 when Duet sent no songs): queued, one artist at a time, so a long list doesn't
    /// fire dozens of requests at once. Does nothing when a fresh copy is cached.
    func request(_ artist: String) {
        let k = ConcertText.key(artist)
        guard !k.isEmpty else { return }
        if let p = profiles[k], ArtistCachePolicy.isFresh(p), !ArtistCachePolicy.previewsExpired(p) { return }
        if case .failed = statuses[k] { return }   // tried this session; pull to refresh tries again
        guard tasks[k] == nil, !queue.contains(where: { ConcertText.key($0) == k }) else { return }
        queue.append(artist)
        fetching.insert(k)
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let next = self?.dequeue() {
                await self?.load(next)
            }
            self?.worker = nil
        }
    }

    private func dequeue() -> String? { queue.isEmpty ? nil : queue.removeFirst() }

    /// For the artist page: right away. A fresh cached copy is used unless its previews expired or `force`.
    func load(_ artist: String, force: Bool = false) async {
        let k = ConcertText.key(artist)
        guard !k.isEmpty else { return }
        if !force, let p = profiles[k], ArtistCachePolicy.isFresh(p), !ArtistCachePolicy.previewsExpired(p) {
            if tasks[k] == nil { fetching.remove(k) }
            return
        }
        if let running = tasks[k] { await running.value; return }
        let task = Task<Void, Never> { [weak self] in await self?.fetch(artist, key: k) }
        tasks[k] = task
        fetching.insert(k)
        await task.value
        tasks[k] = nil
        fetching.remove(k)
    }

    private func fetch(_ artist: String, key k: String) async {
        if profiles[k] == nil { statuses[k] = .loading }
        let outcome = await ConcertMusicAPI.artist(artist)
        switch outcome {
        case .found(let p):
            profiles[k] = p
            statuses[k] = .ready
            saveDisk()
        case .notFound(let p):
            profiles[k] = p
            statuses[k] = .notFound
            saveDisk()
        case .failed(let offline):
            // Keep a stale copy on screen rather than an error.
            if let p = profiles[k] { statuses[k] = p.found ? .ready : .notFound } else { statuses[k] = .failed(offline: offline) }
        }
    }

    /// Pull to refresh: forget failures so they're tried again (cached artists stay).
    func clearFailures() {
        statuses = statuses.filter { if case .failed = $0.value { return false } else { return true } }
    }

    // MARK: Disk (Caches/concert-artists-v1.json)

    private var fileURL: URL? {
        guard let fileName else { return nil }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent(fileName)
    }

    private func loadDisk() {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        guard let saved = try? d.decode([String: ArtistProfile].self, from: data) else { return }
        profiles = ArtistCachePolicy.pruned(saved)
    }

    private func saveDisk() {
        guard let url = fileURL else { return }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        guard let data = try? e.encode(ArtistCachePolicy.pruned(profiles)) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
