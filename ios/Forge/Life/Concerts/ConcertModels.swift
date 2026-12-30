import Foundation

// Concerts from Claude Duet (a scheduled Claude task that finds shows near Birmingham/Hoover AL every day and sends
// them through the Forge MCP connector with add_concerts). Rows live in the `concerts` table; the app only ever
// changes `decision` + `decided_at` (Yes / No / Undo) and `songs` (to save a preview URL it looked up once).
// Everything here is pure and unit-tested (ConcertsTests).

/// One of the 1 to 3 top songs Duet sends with a show.
struct ConcertSong: Codable, Hashable, Sendable {
    var title: String
    var spotifyTrackId: String?
    var previewUrl: String?

    init(title: String, spotifyTrackId: String? = nil, previewUrl: String? = nil) {
        self.title = title
        self.spotifyTrackId = spotifyTrackId
        self.previewUrl = previewUrl
    }

    // Keys are the camelCase names LifeCoding.decoder (convertFromSnakeCase) produces from spotify_track_id / preview_url.
    enum CodingKeys: String, CodingKey { case title, spotifyTrackId, previewUrl }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        spotifyTrackId = (try? c.decodeIfPresent(String.self, forKey: .spotifyTrackId)) ?? nil
        let url = (try? c.decodeIfPresent(String.self, forKey: .previewUrl)) ?? nil
        previewUrl = (url?.isEmpty ?? true) ? nil : url
    }

    /// The jsonb object as stored (snake_case keys, nulls kept so every song has the same shape).
    var json: JSONValue {
        .object(["title": .string(title), "spotify_track_id": .of(spotifyTrackId), "preview_url": .of(previewUrl)])
    }
}

enum ConcertDecision: String, Codable, Hashable, Sendable, CaseIterable {
    case pending, yes, no
}

/// A row of `public.concerts`.
struct Concert: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var artist: String
    var venue: String
    var city: String?
    /// "yyyy-MM-dd" exactly as stored (a `date` column: no timezone games).
    var showDate: String
    /// "HH:mm:ss" (a `time` column), nil when Duet didn't know.
    var showTime: String?
    var genre: String?
    var whyFit: String?
    var source: String?
    var recommended: Bool
    var skipReason: String?
    var songs: [ConcertSong]
    var decision: ConcertDecision
    var decidedAt: Date?
    var foundAt: Date?

    init(id: UUID = UUID(), artist: String, venue: String, city: String? = "Birmingham, AL", showDate: String, showTime: String? = nil,
         genre: String? = nil, whyFit: String? = nil, source: String? = nil, recommended: Bool = false, skipReason: String? = nil,
         songs: [ConcertSong] = [], decision: ConcertDecision = .pending, decidedAt: Date? = nil, foundAt: Date? = nil) {
        self.id = id; self.artist = artist; self.venue = venue; self.city = city; self.showDate = showDate; self.showTime = showTime
        self.genre = genre; self.whyFit = whyFit; self.source = source; self.recommended = recommended; self.skipReason = skipReason
        self.songs = songs; self.decision = decision; self.decidedAt = decidedAt; self.foundAt = foundAt
    }

    enum CodingKeys: String, CodingKey {
        case id, artist, venue, city, showDate, showTime, genre, whyFit, source, recommended, skipReason, songs, decision, decidedAt, foundAt
    }

    /// Tolerant: a song list that isn't an array, or an unknown decision, doesn't hide the show.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        artist = try c.decode(String.self, forKey: .artist)
        venue = try c.decode(String.self, forKey: .venue)
        city = (try? c.decodeIfPresent(String.self, forKey: .city)) ?? nil
        showDate = try c.decode(String.self, forKey: .showDate)
        showTime = (try? c.decodeIfPresent(String.self, forKey: .showTime)) ?? nil
        genre = (try? c.decodeIfPresent(String.self, forKey: .genre)) ?? nil
        whyFit = (try? c.decodeIfPresent(String.self, forKey: .whyFit)) ?? nil
        source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? nil
        recommended = (try? c.decodeIfPresent(Bool.self, forKey: .recommended)) ?? false
        skipReason = (try? c.decodeIfPresent(String.self, forKey: .skipReason)) ?? nil
        songs = (try? c.decodeIfPresent([ConcertSong].self, forKey: .songs))?.filter { !$0.title.isEmpty } ?? []
        decision = (try? c.decodeIfPresent(ConcertDecision.self, forKey: .decision)) ?? .pending
        decidedAt = (try? c.decodeIfPresent(Date.self, forKey: .decidedAt)) ?? nil
        foundAt = (try? c.decodeIfPresent(Date.self, forKey: .foundAt)) ?? nil
    }

    /// Rows from PostgREST (snake_case JSON).
    static func decodeList(_ data: Data) throws -> [Concert] {
        try LifeCoding.decoder.decode([Concert].self, from: data)
    }

    /// The local calendar day of the show (noon, so a DST change never moves it).
    func day(calendar: Calendar = .current) -> Date? { ConcertFormat.date(showDate, calendar: calendar) }
}

// MARK: - Lists and filters

/// The segmented filter on the Concerts screen.
enum ConcertFilter: String, CaseIterable, Identifiable, Sendable {
    case pending, yes, no, past
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pending: return "Pending"
        case .yes: return "Yes"
        case .no: return "No"
        case .past: return "Past"
        }
    }
}

extension ConcertFilter {
    /// The segmented control's label: "Pending 3" so you see what's waiting without switching. Past never counts.
    func segmentTitle(count: Int) -> String {
        guard self != .past, count > 0 else { return title }
        return "\(title) \(count > 99 ? "99+" : String(count))"
    }

    /// VoiceOver: "Pending, 3 shows".
    func segmentAccessibility(count: Int) -> String {
        guard self != .past else { return title }
        return "\(title), " + (count == 1 ? "1 show" : "\(count) shows")
    }
}

enum ConcertList {
    /// Shows for a filter. Pending / Yes / No: today or later, soonest first. Past: before today, newest first.
    /// `today` is "yyyy-MM-dd" (the user's local day); dates compare as strings, which is exact for that format.
    static func filtered(_ all: [Concert], _ filter: ConcertFilter, today: String) -> [Concert] {
        switch filter {
        case .past:
            return all.filter { $0.showDate < today }.sorted { order($1, $0) }
        case .pending, .yes, .no:
            let want: ConcertDecision = filter == .pending ? .pending : filter == .yes ? .yes : .no
            return all.filter { $0.showDate >= today && $0.decision == want }.sorted(by: order)
        }
    }

    /// Date, then time (shows without a time last that day), then artist.
    static func order(_ a: Concert, _ b: Concert) -> Bool {
        if a.showDate != b.showDate { return a.showDate < b.showDate }
        switch (a.showTime, b.showTime) {
        case let (x?, y?) where x != y: return x < y
        case (nil, _?): return false
        case (_?, nil): return true
        default: return a.artist.localizedCaseInsensitiveCompare(b.artist) == .orderedAscending
        }
    }

    static func count(_ all: [Concert], _ filter: ConcertFilter, today: String) -> Int { filtered(all, filter, today: today).count }

    /// The show to lead with: the next recommended pending one, else the next pending one.
    static func next(_ all: [Concert], today: String) -> Concert? {
        let pending = filtered(all, .pending, today: today)
        return pending.first(where: \.recommended) ?? pending.first
    }

    /// The next show the user said yes to.
    static func nextYes(_ all: [Concert], today: String) -> Concert? { filtered(all, .yes, today: today).first }
}

// MARK: - Writes (exact payloads; the app never touches Duet's fields)

enum ConcertWrite {
    /// Yes / No / back to pending. Only `decision` and `decided_at`; the table requires decided_at exactly when decided.
    static func decision(_ d: ConcertDecision, at date: Date?) -> Row {
        d == .pending ? ["decision": .string("pending"), "decided_at": .null] : ["decision": .string(d.rawValue), "decided_at": .of(date)]
    }

    /// Songs with a preview URL saved for the song at `index` (only `songs` changes).
    static func songs(_ songs: [ConcertSong], settingPreview url: String, at index: Int) -> [ConcertSong] {
        guard songs.indices.contains(index) else { return songs }
        var out = songs
        out[index].previewUrl = url
        return out
    }

    static func songsRow(_ songs: [ConcertSong]) -> Row { ["songs": .array(songs.map(\.json))] }
}

// MARK: - Formatting

enum ConcertFormat {
    /// "2027-01-09" → that day at noon in `calendar`'s timezone.
    static func date(_ s: String, calendar: Calendar = .current) -> Date? {
        let parts = s.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        return g.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// "19:30:00" → "7:30 PM", "20:00:00" → "8 PM" (the app's clock style).
    static func time(_ s: String?) -> String? {
        guard let s else { return nil }
        let p = s.split(separator: ":").compactMap { Int($0) }
        guard p.count >= 2, (0..<24).contains(p[0]), (0..<60).contains(p[1]) else { return nil }
        var g = Calendar(identifier: .gregorian)
        g.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let d = g.date(from: DateComponents(year: 2000, month: 1, day: 1, hour: p[0], minute: p[1])) else { return nil }
        return FormatterCache.posix(p[1] == 0 ? "h a" : "h:mm a", calendar: g).string(from: d)
    }

    /// "Sat, Jan 9".
    static func day(_ s: String, calendar: Calendar = .current) -> String {
        guard let d = date(s, calendar: calendar) else { return s }
        return FormatterCache.posix("EEE, MMM d", calendar: gregorian(calendar)).string(from: d)
    }

    /// Short and relative for glances: "today", "tomorrow", "Sat" (this week), else "Jan 9".
    static func shortDay(_ s: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let d = date(s, calendar: calendar) else { return s }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: d)).day ?? 99
        if days == 0 { return "today" }
        if days == 1 { return "tomorrow" }
        return FormatterCache.posix(days > 1 && days < 7 ? "EEE" : "MMM d", calendar: gregorian(calendar)).string(from: d)
    }

    /// "Oak Mountain Amphitheatre · Sat, Jan 9 · 7:30 PM".
    static func whereWhen(_ c: Concert, calendar: Calendar = .current) -> String {
        [c.venue, day(c.showDate, calendar: calendar), time(c.showTime)].compactMap { $0 }.joined(separator: " · ")
    }

    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        return g
    }

    /// The venue's first words, for tight spaces ("Oak Mountain Amphitheatre" → "Oak Mountain").
    static func shortVenue(_ v: String) -> String {
        let words = v.split(separator: " ")
        guard words.count > 2 else { return v }
        let drop: Set<String> = ["amphitheatre", "amphitheater", "theatre", "theater", "arena", "hall", "center", "centre", "music", "club", "the"]
        let kept = words.prefix { !drop.contains($0.lowercased()) }
        return kept.isEmpty ? words.prefix(2).joined(separator: " ") : kept.prefix(3).joined(separator: " ")
    }
}

// MARK: - Glances (Home widget, assistant, Home Screen widget)

struct ConcertsSummary: Equatable, Sendable {
    var pending: Int
    var next: Concert?
    var nextYes: Concert?

    static func build(_ all: [Concert], today: String) -> ConcertsSummary {
        ConcertsSummary(pending: ConcertList.count(all, .pending, today: today), next: ConcertList.next(all, today: today),
                        nextYes: ConcertList.nextYes(all, today: today))
    }

    var hasContent: Bool { pending > 0 || nextYes != nil }

    /// The Home card's hero: shows waiting for a yes or no, else the next show you're going to.
    var heroLabel: String { pending == 1 ? "show to decide on" : "shows to decide on" }

    /// One line for the assistant: "Concerts: 3 pending (next: Hozier · Oak Mountain · Sat); going: Mt. Joy · Jan 20".
    func contextLine(now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard hasContent else { return nil }
        var line = "Concerts (from Claude Duet): \(pending) pending"
        if let n = next {
            line += " (next: \(n.artist) · \(ConcertFormat.shortVenue(n.venue)) · \(ConcertFormat.shortDay(n.showDate, now: now, calendar: calendar))"
            line += n.recommended ? ", recommended)" : ")"
        }
        if let y = nextYes {
            line += "; going: \(y.artist) · \(ConcertFormat.shortVenue(y.venue)) · \(ConcertFormat.shortDay(y.showDate, now: now, calendar: calendar))"
        }
        return line
    }
}
