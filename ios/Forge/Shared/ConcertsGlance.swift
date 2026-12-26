import Foundation

// The Concerts Home Screen widget's data: the next show you said yes to (else the next recommended one waiting
// for a decision) and how many are waiting. The app writes it to its own file in the App Group after every
// concerts load; the widget extension reads it. Foundation only (both targets compile this file).
// No App Group (some sideload signers): nothing is written and the widget says to open Forge.

struct ConcertsGlance: Codable, Equatable, Sendable {
    struct Show: Codable, Equatable, Sendable {
        var artist: String
        var venue: String
        /// "Sat, Jan 9 · 7:30 PM".
        var when: String
        /// The show's day (noon local), so the widget can drop it once it's over.
        var day: Date
        var going: Bool
        var recommended: Bool
    }

    var updated: Date
    var pending: Int
    var show: Show?

    private static var url: URL? { AppGroup.container?.appendingPathComponent("concerts-glance.json") }

    static func load() -> ConcertsGlance? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(ConcertsGlance.self, from: data)
    }

    /// True when the file changed (so the caller only reloads widget timelines when needed).
    @discardableResult
    func save() -> Bool {
        guard let url = Self.url else { return false }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        guard let data = try? e.encode(self) else { return false }
        if var old = Self.load() {
            old.updated = updated
            if old == self { return false }
        }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    static func clear() {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// The show to draw at `date`: nil once its day has passed.
    func currentShow(at date: Date, calendar: Calendar = .current) -> Show? {
        guard let show, calendar.startOfDay(for: show.day) >= calendar.startOfDay(for: date) else { return nil }
        return show
    }
}
