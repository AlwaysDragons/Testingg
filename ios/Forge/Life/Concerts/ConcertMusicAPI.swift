import Foundation

// The network side of ConcertMusic.swift: Deezer first, iTunes Search as fallback and enrichment. Plain URLSession
// GETs (10 s timeout), no keys, nothing written to the database here.

enum ConcertMusicAPI {
    enum Fetch: Sendable {
        case data(Data)
        /// No connection.
        case offline
        /// Timed out, a non-200 reply, or another error.
        case failed
    }

    static func get(_ url: URL?, session: URLSession = .shared) async -> Fetch {
        guard let url else { return .failed }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return .failed }
            return .data(data)
        } catch {
            return ChatStore.isOffline(error) ? .offline : .failed
        }
    }

    // MARK: Artist page and thumbnails

    enum ArtistOutcome: Sendable {
        case found(ArtistProfile)
        /// Neither service knows the artist (still cached, for a day).
        case notFound(ArtistProfile)
        case failed(offline: Bool)
    }

    /// Deezer artist + top 10, with the iTunes artist search run alongside to fill missing previews and links.
    static func artist(_ name: String, now: Date = Date(), session: URLSession = .shared) async -> ArtistOutcome {
        async let deezerSearch = get(DeezerAPI.artistSearchURL(name), session: session)
        async let itunesSearch = get(ITunesSongs.searchURL(artist: name), session: session)
        let ds = await deezerSearch
        let its = await itunesSearch

        var deezerOK = false
        var offline = false
        var artist: DeezerAPI.Artist?
        var top: [DeezerAPI.Track] = []
        switch ds {
        case .data(let data):
            if case .items(let list) = DeezerAPI.artists(data) {
                deezerOK = true
                artist = DeezerAPI.bestArtist(list, for: name)
            }
        case .offline: offline = true
        case .failed: break
        }
        if let a = artist, case .data(let data) = await get(DeezerAPI.topTracksURL(artistId: a.id), session: session),
           case .items(let list) = DeezerAPI.tracks(data) {
            top = list
        }

        var itunesOK = false
        var songs: [ITunesSongs.Song] = []
        switch its {
        case .data(let data):
            if let list = ITunesSongs.songs(data, artist: name) { itunesOK = true; songs = list }
        case .offline: offline = true
        case .failed: break
        }

        guard deezerOK || itunesOK else { return .failed(offline: offline) }
        let profile = ArtistMerge.profile(artist: name, deezerArtist: artist, deezerTracks: top, itunes: songs, now: now)
        return profile.found ? .found(profile) : .notFound(profile)
    }

    // MARK: One song (row chips)

    enum PreviewOutcome: Sendable, Equatable {
        case found(String)
        case none
        case failed
    }

    /// A song's preview: Deezer track search first, then iTunes.
    static func preview(artist: String, title: String, session: URLSession = .shared) async -> PreviewOutcome {
        var reached = false
        if case .data(let data) = await get(DeezerAPI.trackSearchURL(artist: artist, title: title), session: session) {
            reached = true
            if let url = DeezerAPI.preview(fromSearch: data, artist: artist) { return .found(url) }
        }
        if case .data(let data) = await get(ITunesPreview.searchURL(artist: artist, song: title), session: session) {
            reached = true
            if let url = ITunesPreview.previewURL(from: data) { return .found(url) }
        }
        return reached ? .none : .failed
    }
}
