import Foundation

/// When a document expires, read by whole days. `expires_at` is a plain date ("2027-03-04"), so a passport
/// that expires today is still good today: it used to read "Expired" from 12:01 AM because the date parses
/// to local midnight. Pure (EverydayRound6Tests).
enum DocumentExpiry: Equatable, Sendable {
    case none
    case expired(daysAgo: Int)
    case today
    /// Within the next 30 days.
    case soon(days: Int, date: Date)
    case later(Date)

    static let soonDays = 30

    static func status(_ expiresAt: String?, now: Date = Date(), calendar: Calendar = .current) -> DocumentExpiry {
        guard let s = expiresAt, let date = LifeCoding.parse(s) else { return .none }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if days < 0 { return .expired(daysAgo: -days) }
        if days == 0 { return .today }
        if days <= soonDays { return .soon(days: days, date: date) }
        return .later(date)
    }

    var isExpired: Bool { if case .expired = self { return true }; return false }
    /// Expired, today or within 30 days: worth a colored badge.
    var needsAttention: Bool {
        switch self { case .expired, .today, .soon: return true; default: return false }
    }

    /// The row's chip: "Expired", "Today", "Tomorrow", "In 12 days", "Mar 2027".
    func chip(calendar: Calendar = .current) -> String? {
        switch self {
        case .none: return nil
        case .expired: return "Expired"
        case .today: return "Today"
        case .soon(let d, _): return d == 1 ? "Tomorrow" : "In \(d) days"
        case .later(let date): return FormatterCache.posix("MMM yyyy", calendar: calendar).string(from: date)
        }
    }

    /// Subtitle when the row has no "where it is" note: "Expired 3 days ago", "Expires today", "Expires Mar 4, 2027".
    func line(calendar: Calendar = .current) -> String? {
        switch self {
        case .none: return nil
        case .expired(let d): return d == 1 ? "Expired yesterday" : "Expired \(d) days ago"
        case .today: return "Expires today"
        case .soon(let d, let date): return d == 1 ? "Expires tomorrow" : "Expires " + FormatterCache.posix("MMM d", calendar: calendar).string(from: date)
        case .later(let date): return "Expires " + FormatterCache.posix("MMM d, yyyy", calendar: calendar).string(from: date)
        }
    }

    /// Sort key inside a category: expired and soonest first, then no date, by title.
    var rank: Int {
        switch self {
        case .expired(let d): return -100_000 + (10_000 - min(d, 10_000))   // the longest-expired first
        case .today: return 0
        case .soon(let d, _): return d
        case .later: return 1_000
        case .none: return 2_000
        }
    }

    /// VoiceOver for a document row: "Passport, expires in 12 days, in the desk drawer".
    static func accessibilityLabel(title: String, status: DocumentExpiry, place: String?, calendar: Calendar = .current) -> String {
        var parts = [title]
        if let line = status.line(calendar: calendar) {
            switch status {
            case .soon(let d, _) where d > 1: parts.append("expires in \(d) days")
            default: parts.append(line.lowercased())
            }
        }
        if let p = place?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty { parts.append(p) }
        return parts.joined(separator: ", ")
    }
}

/// Documents grouped by category for the Documents screen: categories A–Z with "Other" last, and inside each
/// one the expired / expiring-soon documents first. Pure.
enum DocumentGroups {
    static let other = "Other"

    static func category(_ d: LifeDocument) -> String {
        let c = d.category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return c.isEmpty ? other : c.capitalizedFirst
    }

    static func groups(_ docs: [LifeDocument], now: Date = Date(), calendar: Calendar = .current) -> [(category: String, documents: [LifeDocument])] {
        let byCategory = Dictionary(grouping: docs, by: category)
        let keys = byCategory.keys.sorted { a, b in
            if a == other { return false }
            if b == other { return true }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
        return keys.map { key in
            let sorted = (byCategory[key] ?? []).sorted { x, y in
                let rx = DocumentExpiry.status(x.expiresAt, now: now, calendar: calendar).rank
                let ry = DocumentExpiry.status(y.expiresAt, now: now, calendar: calendar).rank
                if rx != ry { return rx < ry }
                return x.title.localizedCaseInsensitiveCompare(y.title) == .orderedAscending
            }
            return (key, sorted)
        }
    }

    /// Expired or expiring within 30 days, for the one line above the list.
    static func attentionCount(_ docs: [LifeDocument], now: Date = Date(), calendar: Calendar = .current) -> Int {
        docs.filter { DocumentExpiry.status($0.expiresAt, now: now, calendar: calendar).needsAttention }.count
    }
}

/// Text sent to the assistant when sorting an inbox capture: the same cap as a new capture, so a long one
/// saved elsewhere (Siri, the connector) still fits the request instead of failing every retry. Pure.
enum CaptureSortText {
    static func text(_ raw: String, limit: Int) -> String {
        String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }
}

/// Search runs from 2 typed characters, not counting spaces ("a " isn't a search). Pure.
enum SearchQuery {
    static func isSearchable(_ q: String) -> Bool { q.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 }
}
