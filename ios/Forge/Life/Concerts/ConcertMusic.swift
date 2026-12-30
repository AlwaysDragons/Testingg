import Foundation

// Artist info and song previews for the Concerts pages, from keyless public APIs (Deezer, then the iTunes Search
// API), plus "open in Spotify / YouTube Music / Apple Music" links. Everything in this file is pure and unit-tested
// (ConcertMusicTests); the network calls live in ConcertMusicAPI.swift and the cache in ConcertArtists.swift.

// MARK: - Text keys

enum ConcertText {
    /// A name for comparing: case, accents and width folded, "&" / "+" read as "and", punctuation dropped, a leading
    /// "the" dropped. "Florence + the Machine" → "florence and the machine", "The Lumineers" → "lumineers",
    /// "Beyoncé" → "beyonce", "Mt. Joy" → "mt joy".
    static func key(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "+", with: " and ")
        var words = folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if words.count > 1, words.first == "the" { words.removeFirst() }
        return words.joined(separator: " ")
    }

    /// A song title for matching across services: "Too Sweet (feat. X)", "Too Sweet - Remastered 2011" and
    /// "Too Sweet [Live]" all become "too sweet".
    static func titleKey(_ s: String) -> String {
        var t = s
        for mark in ["(", "["] {
            if let r = t.range(of: mark), r.lowerBound > t.startIndex { t = String(t[..<r.lowerBound]) }
        }
        if let r = t.range(of: " - "), r.lowerBound > t.startIndex { t = String(t[..<r.lowerBound]) }
        let k = key(t)
        return k.isEmpty ? key(s) : k
    }

    /// True when an artist credit is this artist ("Hozier", or "Hozier & Mavis Staples" for "Hozier").
    static func sameArtist(_ credit: String?, _ artist: String) -> Bool {
        guard let credit else { return false }
        let a = key(credit), b = key(artist)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || a.hasPrefix(b + " and ") || a.hasPrefix(b + " feat")
    }

    /// Only https links are used (previews, artwork, store links).
    static func https(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s.lowercased().hasPrefix("https://") else { return nil }
        return s
    }
}

// MARK: - What the app keeps per artist

/// One of an artist's top songs.
struct ArtistTrack: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var album: String?
    /// Square artwork, ~250–600 px.
    var artworkURL: String?
    /// Seconds.
    var duration: Int?
    /// https 30-second preview (Deezer mp3 or iTunes m4a). Nil when neither service has one.
    var previewURL: String?
    /// music.apple.com page from iTunes, when it matched.
    var appleMusicURL: String?

    init(id: String, title: String, album: String? = nil, artworkURL: String? = nil, duration: Int? = nil,
         previewURL: String? = nil, appleMusicURL: String? = nil) {
        self.id = id; self.title = title; self.album = album; self.artworkURL = artworkURL; self.duration = duration
        self.previewURL = previewURL; self.appleMusicURL = appleMusicURL
    }

    /// "3:42".
    var durationText: String? {
        guard let d = duration, d > 0 else { return nil }
        return "\(d / 60):" + String(format: "%02d", d % 60)
    }
}

/// An artist's photo, fan count and top songs (cached per artist, see ConcertArtists).
struct ArtistProfile: Codable, Hashable, Sendable {
    /// The name as the service spells it.
    var name: String
    var deezerId: Int?
    /// Large photo for the artist page.
    var pictureURL: String?
    /// Small photo for list rows.
    var thumbURL: String?
    /// Deezer fans.
    var fans: Int?
    /// iTunes genre, used when Duet didn't send one.
    var genre: String?
    var appleMusicURL: String?
    var tracks: [ArtistTrack]
    var fetchedAt: Date

    /// Nothing found on either service (cached for a shorter time).
    var found: Bool { deezerId != nil || !tracks.isEmpty }
}

// MARK: - Deezer (api.deezer.com, no key)

enum DeezerAPI {
    struct Failure: Decodable, Equatable, Sendable {
        var type: String?
        var message: String?
        var code: Int?
    }

    struct Artist: Decodable, Equatable, Sendable {
        var id: Int
        var name: String
        var link: String?
        var pictureMedium: String?
        var pictureBig: String?
        var pictureXl: String?
        var nbFan: Int?
    }

    struct Album: Decodable, Equatable, Sendable {
        var title: String?
        var coverMedium: String?
        var coverBig: String?
        var coverXl: String?
    }

    struct TrackArtist: Decodable, Equatable, Sendable {
        var name: String?
    }

    struct Track: Decodable, Equatable, Sendable {
        var id: Int?
        var title: String
        var duration: Int?
        var rank: Int?
        var preview: String?
        var album: Album?
        var artist: TrackArtist?
    }

    /// A list response: the items, Deezer's own `{"error": {...}}` (it answers 200 with that), or not Deezer JSON.
    enum Parsed<T: Equatable & Sendable>: Equatable, Sendable {
        case items([T])
        case failure(Failure)
        case invalid
    }

    /// One bad element doesn't lose the rest.
    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    private struct Envelope<T: Decodable>: Decodable {
        let data: [Lossy<T>]?
        let error: Failure?
    }

    static func parse<T: Decodable & Equatable & Sendable>(_ data: Data, as type: T.Type) -> Parsed<T> {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        guard let env = try? d.decode(Envelope<T>.self, from: data) else { return .invalid }
        if let e = env.error { return .failure(e) }
        guard let list = env.data else { return .invalid }
        return .items(list.compactMap(\.value))
    }

    static func artists(_ data: Data) -> Parsed<Artist> { parse(data, as: Artist.self) }
    static func tracks(_ data: Data) -> Parsed<Track> { parse(data, as: Track.self) }

    private static func url(_ path: String, _ items: [URLQueryItem]) -> URL? {
        var c = URLComponents(string: "https://api.deezer.com" + path)
        c?.queryItems = items
        // "+" would be read as a space ("Florence + the Machine").
        let encoded = c?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        c?.percentEncodedQuery = encoded
        return c?.url
    }

    /// GET /search/artist?q=<name>&limit=5
    static func artistSearchURL(_ name: String) -> URL? {
        url("/search/artist", [URLQueryItem(name: "q", value: name.trimmingCharacters(in: .whitespacesAndNewlines)),
                               URLQueryItem(name: "limit", value: "5")])
    }

    /// GET /artist/<id>/top?limit=10
    static func topTracksURL(artistId: Int, limit: Int = 10) -> URL? {
        url("/artist/\(artistId)/top", [URLQueryItem(name: "limit", value: "\(limit)")])
    }

    /// GET /search?q=artist:"X" track:"Y"&limit=1 (quotes in names are dropped so the query stays valid).
    static func trackSearchURL(artist: String, title: String) -> URL? {
        func clean(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespacesAndNewlines) }
        return url("/search", [URLQueryItem(name: "q", value: "artist:\"\(clean(artist))\" track:\"\(clean(title))\""),
                               URLQueryItem(name: "limit", value: "1")])
    }

    /// The artist Duet meant: an exact name match (case and accents ignored; the most fans wins among several),
    /// else the most-followed close match (one name contains the other). Nil rather than a wrong artist.
    static func bestArtist(_ candidates: [Artist], for name: String) -> Artist? {
        let target = ConcertText.key(name)
        guard !target.isEmpty else { return nil }
        func fans(_ a: Artist, _ b: Artist) -> Bool { (a.nbFan ?? 0) < (b.nbFan ?? 0) }
        let exact = candidates.filter { ConcertText.key($0.name) == target }
        if let best = exact.max(by: fans) { return best }
        let close = candidates.filter { a in
            let k = ConcertText.key(a.name)
            guard min(k.count, target.count) >= 3 else { return false }
            return k.contains(target) || target.contains(k)
        }
        return close.max(by: fans)
    }

    /// Deezer's stand-in picture for artists without one has an empty hash ("/images/artist//500x500-…").
    static func realPicture(_ s: String?) -> String? {
        guard let s = ConcertText.https(s), !s.contains("/artist//") else { return nil }
        return s
    }

    /// The preview from a track search: the first track by this artist with an https preview.
    static func preview(fromSearch data: Data, artist: String) -> String? {
        guard case .items(let found) = Self.tracks(data) else { return nil }
        return found.first { ConcertText.sameArtist($0.artist?.name, artist) && ConcertText.https($0.preview) != nil }
            .flatMap { ConcertText.https($0.preview) }
    }
}

// MARK: - iTunes Search (artist's songs)

enum ITunesSongs {
    struct Song: Decodable, Equatable, Sendable {
        var trackId: Int?
        var trackName: String?
        var artistName: String?
        var collectionName: String?
        var previewUrl: String?
        var trackViewUrl: String?
        var artistViewUrl: String?
        var artworkUrl100: String?
        var trackTimeMillis: Int?
        var primaryGenreName: String?
    }

    private struct Lossy: Decodable {
        let value: Song?
        init(from decoder: Decoder) throws { value = try? Song(from: decoder) }
    }

    private struct Response: Decodable { let results: [Lossy]? }

    /// https://itunes.apple.com/search?term=<artist>&entity=song&attribute=artistTerm&limit=25
    static func searchURL(artist: String) -> URL? {
        var c = URLComponents(string: "https://itunes.apple.com/search")
        c?.queryItems = [
            URLQueryItem(name: "term", value: artist.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "attribute", value: "artistTerm"),
            URLQueryItem(name: "limit", value: "25"),
        ]
        let encoded = c?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        c?.percentEncodedQuery = encoded
        return c?.url
    }

    /// Songs credited to this artist, in the service's order. Nil when the reply isn't iTunes JSON.
    static func songs(_ data: Data, artist: String) -> [Song]? {
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        return (r.results ?? []).compactMap(\.value).filter { s in
            guard let name = s.trackName, !name.isEmpty else { return false }
            return ConcertText.sameArtist(s.artistName, artist)
        }
    }

    /// iTunes artwork comes at 100×100; the same URL serves 600×600.
    static func artwork600(_ s: String?) -> String? {
        ConcertText.https(s)?.replacingOccurrences(of: "100x100", with: "600x600")
    }
}

// MARK: - Merging the two

enum ArtistMerge {
    /// Deezer's top songs in order, each missing preview (or album / artwork) filled from the iTunes song with the
    /// same title; iTunes's songs alone when Deezer had none. Duplicate titles are dropped. At most `limit`.
    static func tracks(deezer: [DeezerAPI.Track], itunes: [ITunesSongs.Song], limit: Int = 10) -> [ArtistTrack] {
        var byTitle: [String: ITunesSongs.Song] = [:]
        for s in itunes {
            guard let name = s.trackName else { continue }
            let k = ConcertText.titleKey(name)
            // Keep the first (most relevant) one, but prefer one that has a preview.
            if let have = byTitle[k], ConcertText.https(have.previewUrl) != nil { continue }
            if byTitle[k] == nil || ConcertText.https(s.previewUrl) != nil { byTitle[k] = s }
        }
        var seen = Set<String>()
        var out: [ArtistTrack] = []
        if !deezer.isEmpty {
            for t in deezer {
                let title = t.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let k = ConcertText.titleKey(title)
                guard !title.isEmpty, !k.isEmpty, seen.insert(k).inserted else { continue }
                let it = byTitle[k]
                out.append(ArtistTrack(
                    id: t.id.map { "dz\($0)" } ?? "t:" + k,
                    title: title,
                    album: t.album?.title ?? it?.collectionName,
                    artworkURL: ConcertText.https(t.album?.coverMedium) ?? ConcertText.https(t.album?.coverBig) ?? ITunesSongs.artwork600(it?.artworkUrl100),
                    duration: (t.duration ?? 0) > 0 ? t.duration : it?.trackTimeMillis.map { $0 / 1000 },
                    previewURL: ConcertText.https(t.preview) ?? ConcertText.https(it?.previewUrl),
                    appleMusicURL: ConcertText.https(it?.trackViewUrl)))
                if out.count == limit { break }
            }
            return out
        }
        for s in itunes {
            guard let title = s.trackName?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { continue }
            let k = ConcertText.titleKey(title)
            guard !k.isEmpty, seen.insert(k).inserted else { continue }
            let best = byTitle[k] ?? s
            out.append(ArtistTrack(
                id: best.trackId.map { "it\($0)" } ?? "t:" + k,
                title: best.trackName ?? title,
                album: best.collectionName,
                artworkURL: ITunesSongs.artwork600(best.artworkUrl100),
                duration: best.trackTimeMillis.map { $0 / 1000 },
                previewURL: ConcertText.https(best.previewUrl),
                appleMusicURL: ConcertText.https(best.trackViewUrl)))
            if out.count == limit { break }
        }
        return out
    }

    /// The cached profile from what the two services answered.
    static func profile(artist: String, deezerArtist: DeezerAPI.Artist?, deezerTracks: [DeezerAPI.Track],
                        itunes: [ITunesSongs.Song], now: Date) -> ArtistProfile {
        let list = Self.tracks(deezer: deezerTracks, itunes: itunes)
        let firstArt = itunes.lazy.compactMap { ITunesSongs.artwork600($0.artworkUrl100) }.first
        let picture = DeezerAPI.realPicture(deezerArtist?.pictureXl) ?? DeezerAPI.realPicture(deezerArtist?.pictureBig)
        let thumb = DeezerAPI.realPicture(deezerArtist?.pictureMedium) ?? picture
        return ArtistProfile(
            name: deezerArtist?.name ?? itunes.first?.artistName ?? artist,
            deezerId: deezerArtist?.id,
            pictureURL: picture ?? firstArt,
            thumbURL: thumb ?? firstArt,
            fans: deezerArtist?.nbFan,
            genre: itunes.lazy.compactMap(\.primaryGenreName).first,
            appleMusicURL: itunes.lazy.compactMap { ConcertText.https($0.artistViewUrl) }.first,
            tracks: list,
            fetchedAt: now)
    }
}

// MARK: - Preview links that expire

enum ConcertPreviewExpiry {
    /// Deezer preview links are signed (`hdnea=exp=1767225600~acl=…`) and stop working after a while.
    static func expiresAt(_ url: String) -> Date? {
        guard let r = url.range(of: #"exp=[0-9]{9,11}"#, options: .regularExpression) else { return nil }
        guard let seconds = TimeInterval(url[r].dropFirst(4)) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    /// An https link that hasn't expired (or expires more than `margin` seconds from now).
    static func isUsable(_ url: String?, now: Date = Date(), margin: TimeInterval = 300) -> Bool {
        guard let s = ConcertText.https(url) else { return false }
        if let exp = expiresAt(s) { return exp.timeIntervalSince(now) > margin }
        return true
    }
}

// MARK: - Cache rules

enum ArtistCachePolicy {
    /// Found artists are kept a week.
    static let ttl: TimeInterval = 7 * 86_400
    /// "Not on Deezer or iTunes" is asked again after a day.
    static let missTTL: TimeInterval = 86_400
    /// Most artists kept on disk.
    static let maxEntries = 300

    static func isFresh(_ p: ArtistProfile, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(p.fetchedAt)
        guard age >= 0 else { return false }   // saved "in the future" (clock changed): fetch again
        return age < (p.found ? ttl : missTTL)
    }

    /// A cached profile whose Deezer previews have expired is fetched again before playing.
    static func previewsExpired(_ p: ArtistProfile, now: Date = Date()) -> Bool {
        p.tracks.contains { $0.previewURL != nil && !ConcertPreviewExpiry.isUsable($0.previewURL, now: now) }
    }

    /// What's worth writing to disk: fresh entries, newest first, at most `maxEntries`.
    static func pruned(_ all: [String: ArtistProfile], now: Date = Date()) -> [String: ArtistProfile] {
        let fresh = all.filter { isFresh($0.value, now: now) }
        guard fresh.count > maxEntries else { return fresh }
        let keep = fresh.sorted { $0.value.fetchedAt > $1.value.fetchedAt }.prefix(maxEntries)
        return Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
    }
}

// MARK: - Open in Spotify / YouTube Music / Apple Music (no sign-in)

enum ConcertMusicService: String, CaseIterable, Identifiable, Sendable {
    case spotify, youTubeMusic, appleMusic
    var id: String { rawValue }
    var title: String {
        switch self {
        case .spotify: return "Spotify"
        case .youTubeMusic: return "YouTube Music"
        case .appleMusic: return "Apple Music"
        }
    }
    var symbol: String {
        switch self {
        case .spotify: return "dot.radiowaves.left.and.right"
        case .youTubeMusic: return "play.rectangle"
        case .appleMusic: return "music.note"
        }
    }
}

enum ConcertMusicLinks {
    /// RFC 3986 unreserved characters (ASCII only, so "é" is encoded too).
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Strict percent-encoding: spaces → %20, "&" → %26, "+" → %2B, "é" → %C3%A9.
    static func encode(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static func query(_ artist: String, _ title: String?) -> String {
        [artist, title ?? ""].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// open.spotify.com/track/<id> when Duet sent the Spotify id, else a Spotify search for "artist title".
    static func spotify(artist: String, title: String? = nil, spotifyTrackId: String? = nil) -> URL? {
        if let id = spotifyTrackId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty,
           id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
            return URL(string: "https://open.spotify.com/track/\(id)")
        }
        let q = query(artist, title)
        guard !q.isEmpty else { return nil }
        return URL(string: "https://open.spotify.com/search/\(encode(q))")
    }

    /// music.youtube.com/search?q=<artist title>
    static func youTubeMusic(artist: String, title: String? = nil) -> URL? {
        let q = query(artist, title)
        guard !q.isEmpty else { return nil }
        return URL(string: "https://music.youtube.com/search?q=\(encode(q))")
    }

    /// The iTunes page when known, else an Apple Music search.
    static func appleMusic(artist: String, title: String? = nil, known: String? = nil) -> URL? {
        if let k = ConcertText.https(known), let url = URL(string: k) { return url }
        let q = query(artist, title)
        guard !q.isEmpty else { return nil }
        return URL(string: "https://music.apple.com/us/search?term=\(encode(q))")
    }

    static func url(_ service: ConcertMusicService, artist: String, title: String? = nil, spotifyTrackId: String? = nil,
                    appleMusic known: String? = nil) -> URL? {
        switch service {
        case .spotify: return spotify(artist: artist, title: title, spotifyTrackId: spotifyTrackId)
        case .youTubeMusic: return youTubeMusic(artist: artist, title: title)
        case .appleMusic: return appleMusic(artist: artist, title: title, known: known)
        }
    }
}

// MARK: - Concerts list: month sections, search, chips

struct ConcertMonthSection: Identifiable, Equatable, Sendable {
    /// "2027-01".
    let id: String
    /// "January 2027".
    let title: String
    var concerts: [Concert]
}

enum ConcertSections {
    /// Consecutive shows grouped by month, keeping the list's order (so Past runs newest month first).
    static func byMonth(_ list: [Concert], calendar: Calendar = .current) -> [ConcertMonthSection] {
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        let f = FormatterCache.posix("LLLL yyyy", calendar: g)
        var out: [ConcertMonthSection] = []
        for c in list {
            let id = String(c.showDate.prefix(7))
            if let last = out.last, last.id == id {
                out[out.count - 1].concerts.append(c)
            } else {
                let title = ConcertFormat.date(c.showDate, calendar: calendar).map { f.string(from: $0) } ?? id
                out.append(ConcertMonthSection(id: id, title: title, concerts: [c]))
            }
        }
        return out
    }

    /// Shows whose artist, venue or city contains the search (case, accents and punctuation ignored).
    static func search(_ list: [Concert], _ query: String) -> [Concert] {
        let q = ConcertText.key(query)
        guard !q.isEmpty else { return list }
        return list.filter { c in
            [c.artist, c.venue, c.city ?? ""].contains { ConcertText.key($0).contains(q) }
        }
    }

    /// The artist's shows (any decision), soonest first.
    static func shows(for artist: String, in all: [Concert]) -> [Concert] {
        let k = ConcertText.key(artist)
        return all.filter { ConcertText.key($0.artist) == k }.sorted(by: ConcertList.order)
    }
}

/// What a song chip does. Never a dead tap: with no preview anywhere it opens Spotify or YouTube Music instead.
enum ConcertChipMode: Equatable, Sendable {
    /// Plays (or looks up, then plays) the 30-second preview.
    case play
    /// Looking the preview up.
    case loading
    /// No preview: a menu to open the song in Spotify / YouTube Music / Apple Music.
    case open

    static func mode(previewURL: String?, isLookingUp: Bool, lookupFailed: Bool, playbackFailed: Bool, now: Date = Date()) -> ConcertChipMode {
        if playbackFailed { return isLookingUp ? .loading : .open }
        if ConcertPreviewExpiry.isUsable(previewURL, now: now) { return .play }
        if isLookingUp { return .loading }
        return lookupFailed ? .open : .play
    }
}

/// One song waiting in "Play all".
struct ConcertQueuedPreview: Equatable, Sendable {
    let key: String
    let url: URL
    let artist: String
    let title: String
    let artworkURL: String?

    /// An artist's top songs with a working preview link, in order (expired or missing links left out).
    static func queue(_ tracks: [ArtistTrack], artist: String, now: Date = Date()) -> [ConcertQueuedPreview] {
        tracks.compactMap { t in
            guard ConcertPreviewExpiry.isUsable(t.previewURL, now: now), let s = t.previewURL, let url = URL(string: s) else { return nil }
            return ConcertQueuedPreview(key: "artist:" + ConcertText.key(artist) + "#" + t.id, url: url, artist: artist,
                                        title: t.title, artworkURL: t.artworkURL)
        }
    }
}
