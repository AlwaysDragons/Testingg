import Foundation

// Lawn Bros → Social: posts the user's automated posting tasks report into Forge through the MCP connector
// (log_social_posts / update_social_metrics; see ios/LAWNBROS-SOCIAL-MCP.md). Table `lb_social_posts`
// (migration 20261027000037). The app only shows and edits these records: it never posts anything.
// Pure models and logic here (tested); the store and screens are in LawnBrosSocialStore / LawnBrosSocialViews.

/// Where a post went. SF Symbols only (no brand logos).
enum LBSocialPlatform: String, CaseIterable, Identifiable, Sendable {
    case facebook, instagram, nextdoor, tiktok
    case googleBusiness = "google_business"
    case x, youtube, other

    var id: String { rawValue }

    /// Unknown names (a platform added on the server later) read as Other.
    init(raw: String) { self = LBSocialPlatform(rawValue: raw.lowercased()) ?? .other }

    var name: String {
        switch self {
        case .facebook: return "Facebook"
        case .instagram: return "Instagram"
        case .nextdoor: return "Nextdoor"
        case .tiktok: return "TikTok"
        case .googleBusiness: return "Google Business"
        case .x: return "X"
        case .youtube: return "YouTube"
        case .other: return "Other"
        }
    }

    /// Short name for counts ("FB 2, IG 1").
    var short: String {
        switch self {
        case .facebook: return "FB"
        case .instagram: return "IG"
        case .googleBusiness: return "Google"
        default: return name
        }
    }

    var symbol: String {
        switch self {
        case .facebook: return "person.2"
        case .instagram: return "camera"
        case .nextdoor: return "house"
        case .tiktok: return "music.note"
        case .googleBusiness: return "mappin.and.ellipse"
        case .x: return "text.bubble"
        case .youtube: return "play.rectangle"
        case .other: return "globe"
        }
    }
}

enum LBSocialStatus: String, CaseIterable, Identifiable, Sendable {
    case idea, draft, scheduled, posted, failed
    var id: String { rawValue }
    init(raw: String) { self = LBSocialStatus(rawValue: raw.lowercased()) ?? .posted }
    var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// One row of `lb_social_posts`.
struct LBSocialPost: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var platform: String
    var status: String
    var title: String?
    var caption: String?
    var mediaUrls: [JSONValue]?
    var postUrl: String?
    var externalId: String?
    var scheduledFor: Date?
    var postedAt: Date?
    var taskName: String?
    var campaign: String?
    var metrics: [String: JSONValue]?
    var metricsUpdatedAt: Date?
    var notes: String?
    var createdAt: Date
    var updatedAt: Date?
    /// The picture (migration 39): Forge job photos used, a link to another picture, and what it shows.
    /// Optional so rows from before the migration still decode.
    var photoIds: [UUID]? = nil
    var imageUrl: String? = nil
    var imageNote: String? = nil

    var platformKind: LBSocialPlatform { LBSocialPlatform(raw: platform) }
    var statusKind: LBSocialStatus { LBSocialStatus(raw: status) }
    /// When it went out (or will, or was logged): what lists sort by.
    var when: Date { postedAt ?? scheduledFor ?? createdAt }
    var media: [URL] { (mediaUrls ?? []).compactMap { $0.string.flatMap(URL.init(string:)) } }
    var link: URL? { postUrl.flatMap(URL.init(string:)) }
    /// A metric as a number; nil when the task never reported it. Platform names count too (Nextdoor
    /// "reactions" / hearts are likes, "impressions" are views), and "1.2K" / "1,234" read as numbers.
    func metric(_ key: String) -> Double? { LBSocialLogic.metric(metrics ?? [:], key) }
    var picture: URL? { imageUrl.flatMap(URL.init(string:)) }
    var hasPicture: Bool { !(photoIds ?? []).isEmpty || picture != nil || !media.isEmpty }

    /// Title, else the caption's first line, else the platform.
    var headline: String {
        if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        if let line = caption?.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces), !line.isEmpty {
            return line
        }
        return platformKind.name + " post"
    }
}

/// The screen's sections, in screen order.
enum LBSocialSection: String, CaseIterable, Identifiable, Sendable {
    case scheduled = "Scheduled", posted = "Posted", drafts = "Drafts and ideas", failed = "Failed"
    var id: String { rawValue }
}

/// One reported number for the detail screen ("Views", "1.2K").
struct LBSocialMetric: Hashable, Sendable {
    let name: String
    let value: String
}

/// One section's posts, in order.
struct LBSocialGroup: Identifiable, Sendable {
    let section: LBSocialSection
    let posts: [LBSocialPost]
    var id: String { section.id }
}

enum LBSocialLogic {
    /// The metrics shown on rows and in the header, in order.
    static let keyMetrics = ["views", "likes", "comments", "shares", "leads"]

    // MARK: Metric names

    /// Other names platforms use for the same counter. Same list as lb_social_canonical_metrics (migration 39)
    /// and canonicalMetrics in social_tools.ts.
    static let metricAliases: [String: String] = [
        "reactions": "likes", "reaction_count": "likes", "reactions_count": "likes", "hearts": "likes", "heart_count": "likes",
        "loves": "likes", "like_count": "likes", "likes_count": "likes", "thanks": "likes",
        "impressions": "views", "impression_count": "views", "view_count": "views", "views_count": "views",
        "video_views": "views", "plays": "views", "seen": "views",
        "comment_count": "comments", "comments_count": "comments", "replies": "comments",
        "share_count": "shares", "shares_count": "shares", "reposts": "shares",
    ]

    /// The shared name for a metric key ("Reactions" → "likes").
    static func canonical(_ key: String) -> String {
        // "Video Views", " likes", "view-count" all read as their snake_case name.
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_")
        return metricAliases[k] ?? k
    }

    /// "1250", "1,250", "1.2K", "3M" → numbers; anything else nil.
    static func number(_ v: JSONValue?) -> Double? {
        guard let v else { return nil }
        if case .string(let s) = v {
            var t = s.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: "")
            var mult = 1.0
            if t.hasSuffix("k") { mult = 1000; t.removeLast() } else if t.hasSuffix("m") { mult = 1_000_000; t.removeLast() }
            guard let d = Double(t), d.isFinite, d >= 0 else { return nil }
            return d * mult
        }
        guard let d = v.double, d.isFinite, d >= 0 else { return nil }   // counts are never negative
        return d
    }

    /// Every reported number under its shared name; aliases of one name keep the largest.
    static func canonicalMetrics(_ m: [String: JSONValue]) -> [String: Double] {
        var out: [String: Double] = [:]
        for (k, v) in m {
            guard let d = number(v) else { continue }
            let c = canonical(k)
            out[c] = max(out[c] ?? d, d)
        }
        return out
    }

    /// One metric by its shared name.
    static func metric(_ m: [String: JSONValue], _ key: String) -> Double? { canonicalMetrics(m)[canonical(key)] }

    // MARK: Sections

    static func section(_ p: LBSocialPost) -> LBSocialSection {
        switch p.statusKind {
        case .scheduled: return .scheduled
        case .posted: return .posted
        case .idea, .draft: return .drafts
        case .failed: return .failed
        }
    }

    /// Filtered by platform and search text, grouped; empty sections left out. Scheduled soonest first,
    /// everything else newest first.
    static func grouped(_ posts: [LBSocialPost], platform: LBSocialPlatform? = nil, query: String = "") -> [LBSocialGroup] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = posts.filter { p in
            (platform == nil || p.platformKind == platform) && (q.isEmpty || matches(p, q))
        }
        return LBSocialSection.allCases.compactMap { s in
            let rows = shown.filter { section($0) == s }
                .sorted { s == .scheduled ? $0.when < $1.when : $0.when > $1.when }
            return rows.isEmpty ? nil : LBSocialGroup(section: s, posts: rows)
        }
    }

    private static func matches(_ p: LBSocialPost, _ q: String) -> Bool {
        [p.title, p.caption, p.campaign, p.taskName, p.notes, p.imageNote, p.platformKind.name].contains { $0?.lowercased().contains(q) == true }
    }

    // MARK: Week over week

    struct Week: Equatable, Sendable {
        var posts = 0
        /// Totals of what posts reported; nil when no post this week reported the metric.
        var views: Double?
        var likes: Double?
        var leads: Double?
    }

    /// Posted posts in the calendar week holding `now` and the week before.
    static func weeks(_ posts: [LBSocialPost], now: Date = Date(), calendar: Calendar = .current) -> (this: Week, last: Week) {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now),
              let lastStart = calendar.date(byAdding: .day, value: -7, to: thisWeek.start) else { return (Week(), Week()) }
        let lastWeek = DateInterval(start: lastStart, end: thisWeek.start)
        return (week(posts, in: thisWeek), week(posts, in: lastWeek))
    }

    static func week(_ posts: [LBSocialPost], in range: DateInterval) -> Week {
        let rows = posts.filter { $0.statusKind == .posted && $0.when >= range.start && $0.when < range.end }
        func total(_ key: String) -> Double? {
            let vals = rows.compactMap { $0.metric(key) }
            return vals.isEmpty ? nil : vals.reduce(0, +)
        }
        return Week(posts: rows.count, views: total("views"), likes: total("likes"), leads: total("leads"))
    }

    // MARK: Formatting

    /// "—" when unknown, "950", "1.2K", "3.4M".
    static func formatCount(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "—" }
        func short(_ x: Double, _ suffix: String) -> String {
            let r = (x * 10).rounded() / 10
            return (r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)) + suffix
        }
        if v >= 999_950 { return short(v / 1_000_000, "M") }
        if v >= 999.5 { return short(v / 1000, "K") }
        return String(Int(v.rounded()))
    }

    /// This week against last: "+25%", "−40%", "Same", "New" (none last week); nil when either week has no number.
    static func change(_ this: Double?, last: Double?) -> String? {
        guard let this, let last, this.isFinite, last.isFinite else { return nil }
        if last == 0 { return this > 0 ? "New" : nil }
        let pct = ((this - last) / last * 100).rounded()
        if pct == 0 { return "Same" }
        return (pct > 0 ? "+" : "\u{2212}") + String(Int(abs(pct))) + "%"
    }

    /// VoiceOver for a week stat: "Views 1.2K, last week 900, up 33%". Unreported numbers say "not reported".
    static func statAccessibility(_ name: String, _ this: Double?, last: Double?) -> String {
        func said(_ v: Double?) -> String { v == nil ? "not reported" : formatCount(v) }
        var out = "\(name) \(said(this)), last week \(said(last))"
        if let c = change(this, last: last) {
            switch c {
            case "Same": out += ", same as last week"
            case "New": break
            default: out += c.hasPrefix("+") ? ", up \(c.dropFirst())" : ", down \(c.dropFirst())"
            }
        }
        return out
    }

    /// "1.2K views · 34 likes · 2 leads"; nil when nothing was reported.
    static func metricsLine(_ p: LBSocialPost, max: Int = 3) -> String? {
        let parts = keyMetrics.compactMap { k -> String? in
            guard let v = p.metric(k) else { return nil }
            return "\(formatCount(v)) \(v == 1 ? String(k.dropLast()) : k)"
        }
        return parts.isEmpty ? nil : parts.prefix(max).joined(separator: " · ")
    }

    /// Every reported metric for the detail screen, known ones first.
    static func allMetrics(_ p: LBSocialPost) -> [LBSocialMetric] {
        let m = canonicalMetrics(p.metrics ?? [:])
        let known = (keyMetrics + ["reach", "clicks", "saves"]).filter { m[$0] != nil }
        let rest = m.keys.filter { !known.contains($0) }.sorted()
        return (known + rest).map { k in
            LBSocialMetric(name: label(k, platform: p.platformKind), value: formatCount(m[k]))
        }
    }

    /// "views" → "Views"; Nextdoor says hearts for likes, so its posts show "Likes (hearts)".
    static func label(_ key: String, platform: LBSocialPlatform? = nil) -> String {
        if platform == .nextdoor && key == "likes" { return "Likes (hearts)" }
        if platform == .nextdoor && key == "views" { return "Views (impressions)" }
        return key.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// "just now", "5m ago", "2h ago", "3d ago".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(Int(s / 60))m ago" }
        if s < 86_400 { return "\(Int(s / 3600))h ago" }
        return "\(Int(s / 86_400))d ago"
    }

    // MARK: Assistant

    /// "Lawn Bros social: 4 posts this week (FB 2, IG 1, Nextdoor 1), 1 scheduled tomorrow". Nil with no posts.
    static func contextLine(_ posts: [LBSocialPost], now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard !posts.isEmpty else { return nil }
        let this = weeks(posts, now: now, calendar: calendar).this
        var line = "Lawn Bros social: " + SiriSpeech.count(this.posts, "post") + " this week"
        if this.posts > 0, let range = calendar.dateInterval(of: .weekOfYear, for: now) {
            let rows = posts.filter { $0.statusKind == .posted && range.contains($0.when) && $0.when < range.end }
            let byPlatform = LBSocialPlatform.allCases.compactMap { pl -> String? in
                let n = rows.filter { $0.platformKind == pl }.count
                return n > 0 ? "\(pl.short) \(n)" : nil
            }
            line += " (" + byPlatform.joined(separator: ", ") + ")"
            let reported = [("views", this.views), ("likes", this.likes), ("leads", this.leads)].compactMap { pair in pair.1.map { "\(formatCount($0)) \(pair.0)" } }
            if !reported.isEmpty { line += ", " + reported.joined(separator: ", ") }
        }
        let upcoming = posts.filter { $0.statusKind == .scheduled && ($0.scheduledFor ?? .distantPast) >= now }
            .sorted { ($0.scheduledFor ?? now) < ($1.scheduledFor ?? now) }
        if let next = upcoming.first?.scheduledFor {
            let day: String
            if calendar.isDate(next, inSameDayAs: now) { day = "today" }
            else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(next, inSameDayAs: tomorrow) { day = "tomorrow" }
            else { day = LawnBrosContext.shortDay(LawnBrosLogic.day(next)) }
            line += upcoming.count == 1 ? ", 1 scheduled \(day)" : ", \(upcoming.count) scheduled (next \(day))"
        }
        let drafts = posts.filter { section($0) == .drafts }.count
        if drafts > 0 { line += ", " + SiriSpeech.count(drafts, "draft") + " or idea" + (drafts == 1 ? "" : "s") }
        return line + " (list_social_posts / get_social_summary for details)"
    }
}
