import Foundation

/// Search everything, on this phone: tasks, reminders, people, documents and concerts already loaded are
/// matched as you type (also offline), then merged with the server's `ai_search_all` results (logs, journal,
/// captures, workouts, …). Results are ranked by how well the title matches, and sections follow the best hit.
/// Pure, so it is unit tested.
enum GlobalSearch {
    struct Ranked: Equatable, Sendable {
        var result: SearchResult
        var score: Int
    }

    struct Section: Equatable, Sendable {
        var type: String
        var results: [SearchResult]
    }

    /// Case, accent and punctuation-insensitive form ("Café-Run" → "cafe run").
    static func fold(_ s: String) -> String {
        let f = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        return String(f.map { $0.isLetter || $0.isNumber ? $0 : " " })
            .split(separator: " ").joined(separator: " ")
    }

    static func words(_ query: String) -> [String] {
        fold(query).split(separator: " ").map(String.init)
    }

    /// Every typed word appears somewhere in the text (case, accents and punctuation ignored). Empty query: true.
    static func matchesAll(_ text: String, query: String) -> Bool {
        let ws = words(query)
        guard !ws.isEmpty else { return true }
        let t = fold(text)
        return ws.allSatisfy { t.contains($0) }
    }

    /// How well a row matches; nil unless every word is in the title or the other text.
    /// Exact title beats title prefix beats a word start beats anywhere in the title beats only the details.
    static func score(title: String, other: String = "", query: String) -> Int? {
        let ws = words(query)
        guard !ws.isEmpty else { return nil }
        let t = fold(title)
        let q = ws.joined(separator: " ")
        if t == q { return 1000 }
        let o = fold(other)
        let titleWords = t.split(separator: " ")
        var total = 0
        for w in ws {
            if t.hasPrefix(w) { total += 30 }
            else if titleWords.contains(where: { $0.hasPrefix(w) }) { total += 20 }
            else if t.contains(w) { total += 10 }
            else if o.contains(w) { total += 3 }
            else { return nil }
        }
        if t.hasPrefix(q) { total += 50 } else if t.contains(q) { total += 25 }
        return total
    }

    /// Matches among what's loaded on the phone. Done tasks and reminders rank a little lower than open ones.
    static func local(_ query: String, items: [Item] = [], reminders: [Reminder] = [], people: [Person] = [],
                      documents: [LifeDocument] = [], concerts: [Concert] = [], limit: Int = 40) -> [Ranked] {
        guard words(query).joined().count >= 2 else { return [] }
        var out: [Ranked] = []
        func add(_ type: String, _ id: UUID, _ title: String, other: String, snippet: String?, date: Date?, area: UUID?, done: Bool = false) {
            guard var s = score(title: title, other: other, query: query) else { return }
            if done { s = max(1, s - 15) }
            out.append(Ranked(result: SearchResult(type: type, id: id, title: title, snippet: snippet,
                                                   date: date.map(LifeCoding.string), areaId: area), score: s))
        }
        for i in items {
            add("item", i.id, i.title, other: i.tags.joined(separator: " "), snippet: i.isDone ? "Done" : nil,
                date: i.dueDate, area: i.areaId, done: i.isDone)
        }
        for r in reminders where r.syncStatus != "pending_delete" {
            add("reminder", r.id, r.title, other: r.notes ?? "", snippet: r.isDone ? "Done" : r.notes?.nilIfBlank,
                date: r.remindAt, area: r.areaId, done: r.isDone)
        }
        for p in people {
            add("person", p.id, p.name, other: [p.notes ?? "", p.gifts.joined(separator: " ")].joined(separator: " "),
                snippet: p.notes?.nilIfBlank, date: nil, area: nil)
        }
        for d in documents {
            let where_ = d.locationNote?.nilIfBlank
            add("document", d.id, d.title, other: [d.category, d.locationNote, d.notes].compactMap { $0 }.joined(separator: " "),
                snippet: where_ ?? d.category, date: nil, area: nil)
        }
        for c in concerts {
            add("concert", c.id, c.artist, other: [c.venue, c.city ?? "", c.genre ?? ""].joined(separator: " "),
                snippet: c.venue, date: LifeCoding.parse(c.showDate), area: nil)
        }
        return Array(out.sorted { $0.score > $1.score }.prefix(limit))
    }

    /// Server results scored the same way (a server hit with no title match still counts, lowest),
    /// plus the local ones; a row found by both keeps the local copy (it's what's on screen now).
    static func merged(server: [SearchResult], local: [Ranked], query: String) -> [Ranked] {
        var seen = Set(local.map { key($0.result) })
        var out = local
        for r in server where seen.insert(key(r)).inserted {
            out.append(Ranked(result: r, score: score(title: r.title ?? "", other: r.snippet ?? "", query: query) ?? 1))
        }
        return out
    }

    /// Sections ordered by their best hit (ties: reminders, tasks, people, …), rows best first.
    static func sections(_ ranked: [Ranked]) -> [Section] {
        let groups = Dictionary(grouping: ranked, by: \.result.type)
        let order = ["reminder", "item", "person", "document", "concert", "journal", "log", "capture", "workout", "exercise", "subscription"]
        func rank(_ t: String) -> Int { order.firstIndex(of: t) ?? order.count }
        return groups
            .map { type, rows in (type, rows.sorted { $0.score > $1.score }) }
            .sorted { a, b in
                let sa = a.1.first?.score ?? 0, sb = b.1.first?.score ?? 0
                return sa != sb ? sa > sb : (rank(a.0), a.0) < (rank(b.0), b.0)
            }
            .map { Section(type: $0.0, results: $0.1.map(\.result)) }
    }

    private static func key(_ r: SearchResult) -> String {
        // Types with one row per record dedupe by id; others (e.g. exercises inside a workout) keep the title too.
        ["item", "reminder", "person", "document", "concert"].contains(r.type) ? "\(r.type):\(r.id.uuidString)" : r.rowId
    }
}
