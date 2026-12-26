import XCTest
@testable import Forge

/// Concerts from Claude Duet: decoding, filters, iTunes previews, the exact writes, and glance text.
@MainActor
final class ConcertsTests: XCTestCase {
    private var chicago: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }
    /// Wednesday, Jan 6 2027, noon in Chicago.
    private var wednesday: Date { chicago.date(from: DateComponents(year: 2027, month: 1, day: 6, hour: 12))! }

    private func show(_ artist: String, _ date: String, time: String? = nil, recommended: Bool = false,
                      decision: ConcertDecision = .pending, venue: String = "Oak Mountain Amphitheatre") -> Concert {
        Concert(artist: artist, venue: venue, showDate: date, showTime: time, recommended: recommended, decision: decision,
                decidedAt: decision == .pending ? nil : Date())
    }

    // MARK: Decoding

    func testDecodesRowWithSongsJsonb() throws {
        let json = """
        [{"id":"6f1c2b1e-3d4a-4f5b-9c6d-7e8f9a0b1c2d","user_id":"11111111-1111-1111-1111-111111111111",
          "artist":"Hozier","venue":"Oak Mountain Amphitheatre","city":"Birmingham, AL","show_date":"2027-01-09",
          "show_time":"19:30:00","genre":"indie","why_fit":"big hooks","source":"Songkick","recommended":true,
          "skip_reason":null,"songs":[{"title":"Too Sweet","spotify_track_id":"4uLU6hMCjMI75M1A2tKUQC","preview_url":null},
                                      {"title":"Work Song","spotify_track_id":null,"preview_url":"https://audio-ssl.itunes.apple.com/a.m4a"}],
          "decision":"yes","decided_at":"2026-12-26T19:22:44.187215+00:00","found_at":"2026-12-26T16:47:00+00:00",
          "created_at":"2026-12-26T16:47:00+00:00","updated_at":"2026-12-26T19:22:44+00:00"}]
        """
        let rows = try Concert.decodeList(Data(json.utf8))
        XCTAssertEqual(rows.count, 1)
        let c = rows[0]
        XCTAssertEqual(c.artist, "Hozier")
        XCTAssertEqual(c.showDate, "2027-01-09")
        XCTAssertEqual(c.showTime, "19:30:00")
        XCTAssertEqual(c.whyFit, "big hooks")
        XCTAssertTrue(c.recommended)
        XCTAssertEqual(c.decision, .yes)
        XCTAssertNotNil(c.decidedAt)
        XCTAssertEqual(c.songs, [ConcertSong(title: "Too Sweet", spotifyTrackId: "4uLU6hMCjMI75M1A2tKUQC", previewUrl: nil),
                                 ConcertSong(title: "Work Song", previewUrl: "https://audio-ssl.itunes.apple.com/a.m4a")])
    }

    func testDecodingIsTolerant() throws {
        // Songs not an array, an unknown decision, missing optional fields: the show still shows, as pending.
        let json = """
        [{"id":"6f1c2b1e-3d4a-4f5b-9c6d-7e8f9a0b1c2d","artist":"Mt. Joy","venue":"Iron City","show_date":"2027-01-20",
          "songs":"oops","decision":"maybe"},
         {"id":"7f1c2b1e-3d4a-4f5b-9c6d-7e8f9a0b1c2d","artist":"Wallows","venue":"Saturn","show_date":"2027-02-01",
          "songs":[{"title":""},{"title":"Are You Bored Yet?","preview_url":""}]}]
        """
        let rows = try Concert.decodeList(Data(json.utf8))
        XCTAssertEqual(rows.map(\.decision), [.pending, .pending])
        XCTAssertEqual(rows[0].songs, [])
        XCTAssertFalse(rows[0].recommended)
        XCTAssertEqual(rows[1].songs, [ConcertSong(title: "Are You Bored Yet?")])   // empty title dropped, "" preview → nil
    }

    func testSongJsonKeepsEveryKey() {
        XCTAssertEqual(ConcertSong(title: "Lua").json,
                       .object(["title": .string("Lua"), "spotify_track_id": .null, "preview_url": .null]))
    }

    // MARK: Filters and order

    func testFiltersAndSorting() {
        let all = [
            show("Late", "2027-01-09", time: "21:00:00"),
            show("Early", "2027-01-09", time: "19:00:00"),
            show("No time", "2027-01-09"),
            show("Sooner", "2027-01-07"),
            show("Yes one", "2027-01-08", decision: .yes),
            show("No one", "2027-01-10", decision: .no),
            show("Old", "2026-12-01", decision: .yes),
            show("Older", "2026-11-01"),
            show("Today", "2027-01-06"),
        ]
        let today = "2027-01-06"
        XCTAssertEqual(ConcertList.filtered(all, .pending, today: today).map(\.artist), ["Today", "Sooner", "Early", "Late", "No time"])
        XCTAssertEqual(ConcertList.filtered(all, .yes, today: today).map(\.artist), ["Yes one"])
        XCTAssertEqual(ConcertList.filtered(all, .no, today: today).map(\.artist), ["No one"])
        XCTAssertEqual(ConcertList.filtered(all, .past, today: today).map(\.artist), ["Old", "Older"])   // newest first
    }

    func testNextPrefersRecommended() {
        let all = [show("A", "2027-01-07"), show("B", "2027-01-08", recommended: true), show("C", "2026-12-30", recommended: true)]
        XCTAssertEqual(ConcertList.next(all, today: "2027-01-06")?.artist, "B")   // C is over
        XCTAssertEqual(ConcertList.next([show("A", "2027-01-07")], today: "2027-01-06")?.artist, "A")
        XCTAssertNil(ConcertList.next([], today: "2027-01-06"))
    }

    // MARK: Writes

    func testDecisionPayloadIsOnlyDecisionAndTime() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ConcertWrite.decision(.yes, at: at), ["decision": .string("yes"), "decided_at": .of(at)])
        XCTAssertEqual(ConcertWrite.decision(.no, at: at), ["decision": .string("no"), "decided_at": .of(at)])
        // Undo back to pending clears the time (the table requires it).
        XCTAssertEqual(ConcertWrite.decision(.pending, at: at), ["decision": .string("pending"), "decided_at": .null])
    }

    func testSavingAPreviewChangesOnlyThatSong() {
        let songs = [ConcertSong(title: "A"), ConcertSong(title: "B", spotifyTrackId: "x")]
        let out = ConcertWrite.songs(songs, settingPreview: "https://p/b.m4a", at: 1)
        XCTAssertEqual(out, [ConcertSong(title: "A"), ConcertSong(title: "B", spotifyTrackId: "x", previewUrl: "https://p/b.m4a")])
        XCTAssertEqual(ConcertWrite.songs(songs, settingPreview: "https://p", at: 5), songs)
        XCTAssertEqual(Array(ConcertWrite.songsRow(out).keys), ["songs"])
    }

    // MARK: iTunes previews

    func testITunesSearchURL() throws {
        let url = try XCTUnwrap(ITunesPreview.searchURL(artist: "Florence + the Machine", song: "Dog Days Are Over"))
        let s = url.absoluteString
        XCTAssertTrue(s.hasPrefix("https://itunes.apple.com/search?"))
        XCTAssertTrue(s.contains("term=Florence%20%2B%20the%20Machine%20Dog%20Days%20Are%20Over"), s)
        XCTAssertTrue(s.contains("entity=song"))
        XCTAssertTrue(s.contains("limit=1"))
    }

    func testITunesResponseParsing() {
        let fixture = """
        {"resultCount":1,"results":[{"wrapperType":"track","kind":"song","artistName":"Hozier","trackName":"Too Sweet",
          "previewUrl":"https://audio-ssl.itunes.apple.com/itunes-assets/AudioPreview/x.m4a","trackTimeMillis":251000}]}
        """
        XCTAssertEqual(ITunesPreview.previewURL(from: Data(fixture.utf8)), "https://audio-ssl.itunes.apple.com/itunes-assets/AudioPreview/x.m4a")
        XCTAssertNil(ITunesPreview.previewURL(from: Data(#"{"resultCount":0,"results":[]}"#.utf8)))
        XCTAssertNil(ITunesPreview.previewURL(from: Data(#"{"results":[{"trackName":"No preview"}]}"#.utf8)))
        XCTAssertNil(ITunesPreview.previewURL(from: Data(#"{"results":[{"previewUrl":"http://insecure/x.m4a"}]}"#.utf8)))
        XCTAssertNil(ITunesPreview.previewURL(from: Data("not json".utf8)))
    }

    // MARK: Formatting and glances

    func testFormatting() {
        XCTAssertEqual(ConcertFormat.time("19:30:00"), "7:30 PM")
        XCTAssertNil(ConcertFormat.time("25:00"))
        XCTAssertNil(ConcertFormat.time(nil))
        XCTAssertEqual(ConcertFormat.day("2027-01-09", calendar: chicago), "Sat, Jan 9")
        XCTAssertEqual(ConcertFormat.shortDay("2027-01-06", now: wednesday, calendar: chicago), "today")
        XCTAssertEqual(ConcertFormat.shortDay("2027-01-07", now: wednesday, calendar: chicago), "tomorrow")
        XCTAssertEqual(ConcertFormat.shortDay("2027-01-09", now: wednesday, calendar: chicago), "Sat")
        XCTAssertEqual(ConcertFormat.shortDay("2027-01-20", now: wednesday, calendar: chicago), "Jan 20")
        XCTAssertEqual(ConcertFormat.shortVenue("Oak Mountain Amphitheatre"), "Oak Mountain")
        XCTAssertEqual(ConcertFormat.shortVenue("Iron City"), "Iron City")
        XCTAssertEqual(ConcertFormat.whereWhen(show("Hozier", "2027-01-09", time: "19:30:00"), calendar: chicago),
                       "Oak Mountain Amphitheatre · Sat, Jan 9 · 7:30 PM")
    }

    func testSummaryAndAssistantLine() {
        let all = [show("Hozier", "2027-01-09", recommended: true), show("Wallows", "2027-01-08"), show("Mt. Joy", "2027-01-20", decision: .yes,
                   venue: "Iron City"), show("Luke Combs", "2027-01-10", decision: .no)]
        let s = ConcertsSummary.build(all, today: "2027-01-06")
        XCTAssertEqual(s.pending, 2)
        XCTAssertEqual(s.next?.artist, "Hozier")
        XCTAssertEqual(s.nextYes?.artist, "Mt. Joy")
        XCTAssertEqual(s.heroLabel, "shows to decide on")
        XCTAssertEqual(s.contextLine(now: wednesday, calendar: chicago),
                       "Concerts (from Claude Duet): 2 pending (next: Hozier · Oak Mountain · Sat, recommended); going: Mt. Joy · Iron City · Jan 20")
        let empty = ConcertsSummary.build([], today: "2027-01-06")
        XCTAssertFalse(empty.hasContent)
        XCTAssertNil(empty.contextLine())
        XCTAssertEqual(ConcertsSummary.build([show("A", "2027-01-07")], today: "2027-01-06").heroLabel, "show to decide on")
    }

    func testWidgetRowText() {
        XCTAssertEqual(ConcertsWidgetText.detail(show("Hozier", "2027-01-09", recommended: true), now: wednesday, calendar: chicago),
                       "Oak Mountain · Sat · Recommended")
        XCTAssertEqual(ConcertsWidgetText.detail(show("Mt. Joy", "2027-01-07", decision: .yes, venue: "Iron City"), now: wednesday, calendar: chicago),
                       "Iron City · tomorrow · Going")
        XCTAssertEqual(ConcertsWidgetText.detail(show("Wallows", "2027-01-20", venue: "Saturn"), now: wednesday, calendar: chicago),
                       "Saturn · Jan 20")
    }

    func testGlanceDropsShowOnceItsDayHasPassed() {
        let day = ConcertFormat.date("2027-01-09", calendar: chicago)!
        let g = ConcertsGlance(updated: wednesday, pending: 1,
                               show: .init(artist: "Hozier", venue: "Oak Mountain", when: "Sat, Jan 9", day: day, going: true, recommended: false))
        XCTAssertNotNil(g.currentShow(at: wednesday, calendar: chicago))
        XCTAssertNotNil(g.currentShow(at: day.addingTimeInterval(6 * 3600), calendar: chicago))   // the evening of the show
        XCTAssertNil(g.currentShow(at: day.addingTimeInterval(24 * 3600), calendar: chicago))
    }

    // MARK: Wiring

    func testDeepLinkWidgetKindAndSettingsSearch() {
        XCTAssertEqual(DeepLinkRoute(URL(string: "forge://concerts")!), .concerts)
        XCTAssertEqual(ConcertsLinks.url.absoluteString, "forge://concerts")
        XCTAssertEqual(ForgeWidgetKind(rawValue: "concerts"), .concerts)
        XCTAssertEqual(ForgeWidgetKind.concerts.title, "Concerts")
        XCTAssertTrue(ForgeWidgetKind.concerts.sizes.contains(.wide))
        // Never in the starting layout: it's added once the first show arrives.
        XCTAssertFalse(HomeWidgetLayout.defaultLayout().widgets.contains { $0.kind == .concerts })
        XCTAssertEqual(SettingsSearch.matches("concerts").first?.id, .concerts)
        XCTAssertEqual(SettingsSearch.matches("claude duet").first?.id, .concerts)
    }
}
