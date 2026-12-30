import XCTest
@testable import Forge

/// Concerts overhaul: Deezer artist matching and parsing, the iTunes merge, music links, cache rules, month
/// sections, search and the "never a dead chip" rule. Pure functions only (no network).
final class ConcertMusicTests: XCTestCase {
    private func artist(_ id: Int, _ name: String, fans: Int?) -> DeezerAPI.Artist {
        DeezerAPI.Artist(id: id, name: name, link: nil, pictureMedium: nil, pictureBig: nil, pictureXl: nil, nbFan: fans)
    }

    // MARK: Text keys

    func testNameKeys() {
        XCTAssertEqual(ConcertText.key("Florence + the Machine"), "florence and the machine")
        XCTAssertEqual(ConcertText.key("Florence & The Machine"), "florence and the machine")
        XCTAssertEqual(ConcertText.key("The Lumineers"), "lumineers")
        XCTAssertEqual(ConcertText.key("Beyoncé"), "beyonce")
        XCTAssertEqual(ConcertText.key("Mt. Joy"), "mt joy")
        XCTAssertEqual(ConcertText.titleKey("Too Sweet (feat. X)"), "too sweet")
        XCTAssertEqual(ConcertText.titleKey("Too Sweet - Remastered 2011"), "too sweet")
        XCTAssertEqual(ConcertText.titleKey("(What's the Story) Morning Glory?"), "what s the story morning glory")
        XCTAssertTrue(ConcertText.sameArtist("Hozier & Mavis Staples", "Hozier"))
        XCTAssertFalse(ConcertText.sameArtist("Hozierr", "Hozier"))
    }

    // MARK: Deezer artist match

    func testExactMatchBeatsMoreFans() {
        let list = [artist(1, "Hozier Tribute", fans: 9_000_000), artist(2, "HOZIER", fans: 100), artist(3, "Hozíer", fans: 5_000)]
        // Exact (case and accents ignored) wins; among exact matches the most fans.
        XCTAssertEqual(DeezerAPI.bestArtist(list, for: "Hozier")?.id, 3)
    }

    func testCloseMatchByFansAndNoWrongArtist() {
        let list = [artist(1, "Mt. Joy Band", fans: 10), artist(2, "Mt Joy Official", fans: 500), artist(3, "Joy Division", fans: 9_999)]
        XCTAssertEqual(DeezerAPI.bestArtist(list, for: "Mt Joy")?.id, 2)
        XCTAssertNil(DeezerAPI.bestArtist([artist(4, "Somebody Else", fans: 1)], for: "Hozier"))
        XCTAssertNil(DeezerAPI.bestArtist(list, for: "  "))
    }

    func testArtistSearchJSON() {
        let json = """
        {"data":[{"id":27,"name":"Daft Punk","picture_medium":"https://e-cdns-images.dzcdn.net/images/artist/abc/250x250.jpg",
          "picture_xl":"https://e-cdns-images.dzcdn.net/images/artist/abc/1000x1000.jpg","nb_fan":4000000,"type":"artist"},
          {"name":"broken, no id"}],"total":2}
        """
        guard case .items(let list) = DeezerAPI.artists(Data(json.utf8)) else { return XCTFail("not parsed") }
        XCTAssertEqual(list.count, 1)   // the broken element is skipped, not the whole reply
        XCTAssertEqual(list[0].nbFan, 4_000_000)
        XCTAssertEqual(list[0].pictureXl, "https://e-cdns-images.dzcdn.net/images/artist/abc/1000x1000.jpg")
        XCTAssertNil(DeezerAPI.realPicture("https://e-cdns-images.dzcdn.net/images/artist//500x500-000000-80-0-0.jpg"))
    }

    // MARK: Deezer top tracks

    func testTopTracksJSON() {
        let json = """
        {"data":[{"id":3135556,"title":"Harder, Better, Faster, Stronger","duration":224,"rank":956167,
          "preview":"https://cdnt-preview.dzcdn.net/api/1/1/a.mp3?hdnea=exp=1767225600~acl=x~hmac=y",
          "album":{"id":302127,"title":"Discovery","cover_medium":"https://e-cdns-images.dzcdn.net/images/cover/x/250x250.jpg"},
          "artist":{"name":"Daft Punk"}},
          {"id":2,"title":"No preview","duration":200,"preview":"","album":{"title":"Homework"}}],"total":100}
        """
        guard case .items(let tracks) = DeezerAPI.tracks(Data(json.utf8)) else { return XCTFail("not parsed") }
        XCTAssertEqual(tracks.count, 2)
        XCTAssertEqual(tracks[0].album?.title, "Discovery")
        XCTAssertEqual(tracks[0].album?.coverMedium, "https://e-cdns-images.dzcdn.net/images/cover/x/250x250.jpg")
        XCTAssertEqual(tracks[0].duration, 224)
        XCTAssertEqual(tracks[1].preview, "")
    }

    func testDeezerErrorJSON() {
        let json = #"{"error":{"type":"DataException","message":"no data","code":800}}"#
        XCTAssertEqual(DeezerAPI.tracks(Data(json.utf8)), .failure(DeezerAPI.Failure(type: "DataException", message: "no data", code: 800)))
        XCTAssertEqual(DeezerAPI.tracks(Data("<html>".utf8)), .invalid)
        XCTAssertEqual(DeezerAPI.tracks(Data(#"{"total":0}"#.utf8)), .invalid)
        XCTAssertEqual(DeezerAPI.tracks(Data(#"{"data":[]}"#.utf8)), .items([]))
    }

    func testTrackSearchPreviewChecksArtist() {
        let json = #"{"data":[{"id":1,"title":"Too Sweet","preview":"https://cdn/x.mp3","artist":{"name":"Hozier"}}]}"#
        XCTAssertEqual(DeezerAPI.preview(fromSearch: Data(json.utf8), artist: "hozier"), "https://cdn/x.mp3")
        XCTAssertNil(DeezerAPI.preview(fromSearch: Data(json.utf8), artist: "Someone Else"))
        let insecure = #"{"data":[{"title":"A","preview":"http://cdn/x.mp3","artist":{"name":"Hozier"}}]}"#
        XCTAssertNil(DeezerAPI.preview(fromSearch: Data(insecure.utf8), artist: "Hozier"))
    }

    func testDeezerURLsEncodePlus() throws {
        let url = try XCTUnwrap(DeezerAPI.artistSearchURL("Florence + the Machine"))
        XCTAssertTrue(url.absoluteString.hasPrefix("https://api.deezer.com/search/artist?"))
        XCTAssertTrue(url.absoluteString.contains("Florence%20%2B%20the%20Machine"))
        XCTAssertEqual(DeezerAPI.topTracksURL(artistId: 27)?.absoluteString, "https://api.deezer.com/artist/27/top?limit=10")
        let track = try XCTUnwrap(DeezerAPI.trackSearchURL(artist: "Hozier", title: "Too \"Sweet\""))
        XCTAssertTrue(track.absoluteString.contains("artist:%22Hozier%22%20track:%22Too%20Sweet%22"))
    }

    // MARK: iTunes merge

    private let itunesJSON = """
    {"resultCount":4,"results":[
      {"trackId":11,"trackName":"Too Sweet","artistName":"Hozier","collectionName":"Unheard","previewUrl":"https://audio-ssl.itunes.apple.com/a.m4a",
       "trackViewUrl":"https://music.apple.com/us/album/too-sweet/1?i=11","artistViewUrl":"https://music.apple.com/us/artist/hozier/2",
       "artworkUrl100":"https://is1-ssl.mzstatic.com/x/100x100bb.jpg","trackTimeMillis":251000,"primaryGenreName":"Alternative"},
      {"trackId":12,"trackName":"Take Me to Church","artistName":"Hozier","previewUrl":"https://audio-ssl.itunes.apple.com/b.m4a","trackTimeMillis":241000},
      {"trackId":13,"trackName":"Cover of Hozier","artistName":"Some Covers Band","previewUrl":"https://audio-ssl.itunes.apple.com/c.m4a"},
      {"trackId":14,"trackName":"Too Sweet (Live)","artistName":"Hozier","previewUrl":"https://audio-ssl.itunes.apple.com/d.m4a"}
    ]}
    """

    func testITunesSongsFilteredByArtist() throws {
        let songs = try XCTUnwrap(ITunesSongs.songs(Data(itunesJSON.utf8), artist: "Hozier"))
        XCTAssertEqual(songs.map(\.trackId), [11, 12, 14])
        XCTAssertEqual(ITunesSongs.artwork600(songs[0].artworkUrl100), "https://is1-ssl.mzstatic.com/x/600x600bb.jpg")
        XCTAssertNil(ITunesSongs.songs(Data("nope".utf8), artist: "Hozier"))
        let url = try XCTUnwrap(ITunesSongs.searchURL(artist: "Hozier"))
        XCTAssertTrue(url.absoluteString.contains("attribute=artistTerm"))
        XCTAssertTrue(url.absoluteString.contains("limit=25"))
    }

    func testMergeFillsMissingPreviewByTitle() throws {
        let songs = try XCTUnwrap(ITunesSongs.songs(Data(itunesJSON.utf8), artist: "Hozier"))
        let deezer = [
            DeezerAPI.Track(id: 1, title: "Too Sweet", duration: 251, rank: 9, preview: "", album: DeezerAPI.Album(title: "Unheard"), artist: nil),
            DeezerAPI.Track(id: 2, title: "Work Song", duration: 0, rank: 8, preview: "https://cdnt-preview.dzcdn.net/w.mp3", album: nil, artist: nil),
            DeezerAPI.Track(id: 3, title: "TOO SWEET", duration: 251, rank: 7, preview: nil, album: nil, artist: nil),   // duplicate title
        ]
        let merged = ArtistMerge.tracks(deezer: deezer, itunes: songs)
        XCTAssertEqual(merged.map(\.title), ["Too Sweet", "Work Song"])
        XCTAssertEqual(merged[0].previewURL, "https://audio-ssl.itunes.apple.com/a.m4a")   // from iTunes, same title
        XCTAssertEqual(merged[0].appleMusicURL, "https://music.apple.com/us/album/too-sweet/1?i=11")
        XCTAssertEqual(merged[0].artworkURL, "https://is1-ssl.mzstatic.com/x/600x600bb.jpg")
        XCTAssertEqual(merged[1].previewURL, "https://cdnt-preview.dzcdn.net/w.mp3")
        XCTAssertNil(merged[1].duration)   // Deezer said 0 and iTunes has no such song
        XCTAssertEqual(merged[0].durationText, "4:11")
    }

    func testITunesAloneWhenDeezerHasNothing() throws {
        let songs = try XCTUnwrap(ITunesSongs.songs(Data(itunesJSON.utf8), artist: "Hozier"))
        let merged = ArtistMerge.tracks(deezer: [], itunes: songs)
        XCTAssertEqual(merged.map(\.title), ["Too Sweet", "Take Me to Church"])   // "(Live)" is the same song
        XCTAssertEqual(merged[1].duration, 241)
        let p = ArtistMerge.profile(artist: "Hozier", deezerArtist: nil, deezerTracks: [], itunes: songs, now: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(p.found)
        XCTAssertEqual(p.genre, "Alternative")
        XCTAssertEqual(p.appleMusicURL, "https://music.apple.com/us/artist/hozier/2")
        XCTAssertEqual(p.pictureURL, "https://is1-ssl.mzstatic.com/x/600x600bb.jpg")
        XCTAssertFalse(ArtistMerge.profile(artist: "Nobody", deezerArtist: nil, deezerTracks: [], itunes: [], now: Date()).found)
    }

    // MARK: Links

    func testLinkEncoding() {
        XCTAssertEqual(ConcertMusicLinks.encode("Florence + the Machine & Co"), "Florence%20%2B%20the%20Machine%20%26%20Co")
        XCTAssertEqual(ConcertMusicLinks.encode("Beyoncé"), "Beyonc%C3%A9")
        XCTAssertEqual(ConcertMusicLinks.spotify(artist: "Hozier", title: "Too Sweet", spotifyTrackId: "4uLU6hMCjMI75M1A2tKUQC")?.absoluteString,
                       "https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC")
        XCTAssertEqual(ConcertMusicLinks.spotify(artist: "Simon & Garfunkel", title: "Mrs. Robinson")?.absoluteString,
                       "https://open.spotify.com/search/Simon%20%26%20Garfunkel%20Mrs.%20Robinson")
        XCTAssertEqual(ConcertMusicLinks.spotify(artist: "Hozier", spotifyTrackId: "../bad")?.absoluteString,
                       "https://open.spotify.com/search/Hozier")
        XCTAssertEqual(ConcertMusicLinks.youTubeMusic(artist: "Sigur Rós", title: "Hoppípolla")?.absoluteString,
                       "https://music.youtube.com/search?q=Sigur%20R%C3%B3s%20Hopp%C3%ADpolla")
        XCTAssertEqual(ConcertMusicLinks.appleMusic(artist: "AC/DC")?.absoluteString, "https://music.apple.com/us/search?term=AC%2FDC")
        XCTAssertEqual(ConcertMusicLinks.appleMusic(artist: "Hozier", known: "https://music.apple.com/us/artist/hozier/2")?.absoluteString,
                       "https://music.apple.com/us/artist/hozier/2")
        XCTAssertNil(ConcertMusicLinks.youTubeMusic(artist: " "))
    }

    // MARK: Cache rules and expiring previews

    private func profile(fetched: Date, found: Bool, preview: String? = nil) -> ArtistProfile {
        ArtistProfile(name: "A", deezerId: found ? 1 : nil, pictureURL: nil, thumbURL: nil, fans: nil, genre: nil, appleMusicURL: nil,
                      tracks: preview.map { [ArtistTrack(id: "dz1", title: "S", previewURL: $0)] } ?? [], fetchedAt: fetched)
    }

    func testCacheTTL() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        XCTAssertTrue(ArtistCachePolicy.isFresh(profile(fetched: now.addingTimeInterval(-6 * 86_400), found: true), now: now))
        XCTAssertFalse(ArtistCachePolicy.isFresh(profile(fetched: now.addingTimeInterval(-7 * 86_400 - 1), found: true), now: now))
        XCTAssertTrue(ArtistCachePolicy.isFresh(profile(fetched: now.addingTimeInterval(-3_600), found: false), now: now))
        XCTAssertFalse(ArtistCachePolicy.isFresh(profile(fetched: now.addingTimeInterval(-86_401), found: false), now: now))
        XCTAssertFalse(ArtistCachePolicy.isFresh(profile(fetched: now.addingTimeInterval(60), found: true), now: now))   // clock moved back
        let pruned = ArtistCachePolicy.pruned(["new": profile(fetched: now, found: true),
                                               "old": profile(fetched: now.addingTimeInterval(-8 * 86_400), found: true)], now: now)
        XCTAssertEqual(Array(pruned.keys), ["new"])
    }

    func testPreviewExpiry() {
        let now = Date(timeIntervalSince1970: 1_767_225_000)
        let deezer = "https://cdnt-preview.dzcdn.net/a.mp3?hdnea=exp=1767225600~acl=x~hmac=y"
        XCTAssertEqual(ConcertPreviewExpiry.expiresAt(deezer), Date(timeIntervalSince1970: 1_767_225_600))
        XCTAssertTrue(ConcertPreviewExpiry.isUsable(deezer, now: now))                                   // 10 min left
        XCTAssertFalse(ConcertPreviewExpiry.isUsable(deezer, now: now.addingTimeInterval(400)))          // under 5 min left
        XCTAssertTrue(ConcertPreviewExpiry.isUsable("https://audio-ssl.itunes.apple.com/a.m4a", now: now))
        XCTAssertFalse(ConcertPreviewExpiry.isUsable("http://insecure/a.mp3", now: now))
        XCTAssertFalse(ConcertPreviewExpiry.isUsable(nil, now: now))
        XCTAssertTrue(ArtistCachePolicy.previewsExpired(profile(fetched: now, found: true, preview: deezer), now: now.addingTimeInterval(3_600)))
        XCTAssertFalse(ArtistCachePolicy.previewsExpired(profile(fetched: now, found: true, preview: deezer), now: now))
    }

    // MARK: Month sections and search

    private func show(_ artist: String, _ date: String, venue: String = "Iron City") -> Concert {
        Concert(artist: artist, venue: venue, showDate: date)
    }

    func testMonthSections() {
        var chicago = Calendar(identifier: .gregorian)
        chicago.timeZone = TimeZone(identifier: "America/Chicago")!
        let list = [show("A", "2026-12-30"), show("B", "2027-01-09"), show("C", "2027-01-20"), show("D", "2027-03-01")]
        let s = ConcertSections.byMonth(list, calendar: chicago)
        XCTAssertEqual(s.map(\.title), ["December 2026", "January 2027", "March 2027"])
        XCTAssertEqual(s.map(\.id), ["2026-12", "2027-01", "2027-03"])
        XCTAssertEqual(s[1].concerts.map(\.artist), ["B", "C"])
        // Past runs newest first: the order is kept.
        XCTAssertEqual(ConcertSections.byMonth(list.reversed(), calendar: chicago).map(\.id), ["2027-03", "2027-01", "2026-12"])
        XCTAssertEqual(ConcertSections.byMonth([]), [])
    }

    func testSearchAndArtistShows() {
        let list = [show("Beyoncé", "2027-01-09", venue: "Legacy Arena"), show("Mt. Joy", "2027-01-20", venue: "Avondale Brewing"),
                    show("Mt. Joy", "2027-01-02", venue: "Saturn")]
        XCTAssertEqual(ConcertSections.search(list, "beyonce").map(\.artist), ["Beyoncé"])
        XCTAssertEqual(ConcertSections.search(list, "avondale").map(\.venue), ["Avondale Brewing"])
        XCTAssertEqual(ConcertSections.search(list, "  ").count, 3)
        XCTAssertEqual(ConcertSections.shows(for: "mt joy", in: list).map(\.venue), ["Saturn", "Avondale Brewing"])
    }

    // MARK: Never a dead chip

    func testChipMode() {
        let ok = "https://audio-ssl.itunes.apple.com/a.m4a"
        XCTAssertEqual(ConcertChipMode.mode(previewURL: ok, isLookingUp: false, lookupFailed: false, playbackFailed: false), .play)
        // Not looked up yet: tapping looks it up.
        XCTAssertEqual(ConcertChipMode.mode(previewURL: nil, isLookingUp: false, lookupFailed: false, playbackFailed: false), .play)
        XCTAssertEqual(ConcertChipMode.mode(previewURL: nil, isLookingUp: true, lookupFailed: false, playbackFailed: false), .loading)
        // Nothing anywhere, or the link didn't play: open a music app instead of a dead chip.
        XCTAssertEqual(ConcertChipMode.mode(previewURL: nil, isLookingUp: false, lookupFailed: true, playbackFailed: false), .open)
        XCTAssertEqual(ConcertChipMode.mode(previewURL: ok, isLookingUp: false, lookupFailed: false, playbackFailed: true), .open)
        let expired = "https://cdnt-preview.dzcdn.net/a.mp3?hdnea=exp=1000000000~acl=x"
        XCTAssertEqual(ConcertChipMode.mode(previewURL: expired, isLookingUp: false, lookupFailed: true, playbackFailed: false,
                                            now: Date(timeIntervalSince1970: 2_000_000_000)), .open)
        for url in [nil, ok, expired] {
            for a in [false, true] { for b in [false, true] { for c in [false, true] {
                let mode = ConcertChipMode.mode(previewURL: url, isLookingUp: a, lookupFailed: b, playbackFailed: c)
                XCTAssertTrue([.play, .loading, .open].contains(mode))
            } } }
        }
    }
}

/// "Play all" on an artist page: only songs with a working preview, in order, with the player's keys.
final class ConcertPlayAllTests: XCTestCase {
    func testQueueSkipsMissingAndExpiredPreviews() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let expired = "https://cdnt-preview.dzcdn.net/a.mp3?hdnea=exp=\(Int(now.timeIntervalSince1970) - 60)~acl=x"
        let fresh = "https://cdnt-preview.dzcdn.net/b.mp3?hdnea=exp=\(Int(now.timeIntervalSince1970) + 3600)~acl=x"
        let tracks = [
            ArtistTrack(id: "1", title: "One", previewURL: fresh),
            ArtistTrack(id: "2", title: "Two", previewURL: nil),
            ArtistTrack(id: "3", title: "Three", previewURL: expired),
            ArtistTrack(id: "4", title: "Four", previewURL: "https://audio-ssl.itunes.apple.com/four.m4a"),
            ArtistTrack(id: "5", title: "Five", previewURL: "http://insecure.example/five.mp3"),
        ]
        let q = ConcertQueuedPreview.queue(tracks, artist: "Hozier", now: now)
        XCTAssertEqual(q.map(\.title), ["One", "Four"])
        XCTAssertEqual(q.first?.key, "artist:" + ConcertText.key("Hozier") + "#1")
    }

    @MainActor
    func testQueueKeysMatchThePlayersKeys() {
        let t = ArtistTrack(id: "42", title: "Too Sweet", previewURL: "https://audio-ssl.itunes.apple.com/x.m4a")
        XCTAssertEqual(ConcertQueuedPreview.queue([t], artist: "Hozier").first?.key, ConcertPreviewPlayer.key(artist: "Hozier", track: t))
    }
}
