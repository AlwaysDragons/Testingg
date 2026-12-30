import Foundation
import Observation

// Lawn Bros ease of access: lists newest first (latest created / contacted / quoted / opened on this phone), and a
// "Recent" row of the last people you touched. Everything is on this phone (UserDefaults); the Sheet backend and
// its layout are untouched. Opening a lead, customer or job, sending a quote, or saving a job counts as a touch,
// so a lead you just quoted jumps to the top.

/// What was touched.
enum LBRecentKind: String, Codable, Sendable {
    case job, quote, nextdoor, customer

    var symbol: String {
        switch self {
        case .job: return "calendar"
        case .quote: return "globe"
        case .nextdoor: return "house"
        case .customer: return "person"
        }
    }
}

struct LBRecentEntry: Codable, Hashable, Identifiable, Sendable {
    var kind: LBRecentKind
    var key: String
    var name: String
    var at: Date
    var id: String { kind.rawValue + ":" + key }
}

enum LBRecency {
    static let keep = 40
    static let rowLimit = 5

    /// The list with `entry` moved to the front (one entry per kind + key), at most `keep`.
    static func touching(_ list: [LBRecentEntry], _ entry: LBRecentEntry, keep: Int = keep) -> [LBRecentEntry] {
        Array(([entry] + list.filter { $0.id != entry.id }).prefix(keep))
    }

    /// The Recent row: newest first, one per person (same name across a lead and a job shows once), blank names left out.
    /// `valid` drops entries that no longer open anything (a deleted job) before they take a slot or hide the
    /// same person's other entry.
    static func row(_ list: [LBRecentEntry], limit: Int = rowLimit, valid: (LBRecentEntry) -> Bool = { _ in true }) -> [LBRecentEntry] {
        var seen = Set<String>()
        var out: [LBRecentEntry] = []
        for e in list.sorted(by: { $0.at > $1.at }) {
            let name = e.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !name.isEmpty, valid(e), seen.insert(name).inserted else { continue }
            out.append(e)
            if out.count == limit { break }
        }
        return out
    }

    /// The Recent entry a sent quote touches: what the AI quote was for, else the website lead, else the customer
    /// under the same key the Customers list uses (digits of the phone, or the name), so tapping it opens them.
    static func quoteTouch(prefillKind: LBRecentKind?, prefillKey: String?, customer c: LBQuoteCustomer) -> (kind: LBRecentKind, key: String) {
        if let k = prefillKind, let key = prefillKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty { return (k, key) }
        if let id = c.leadId?.nilIfBlank { return (.quote, id) }
        return (.customer, LawnBrosLogic.customerKey(name: c.name, phone: c.phone))
    }

    /// Latest of the given times (nil when none).
    static func latest(_ dates: Date?...) -> Date? { dates.compactMap { $0 }.max() }

    /// A website lead's latest activity: its request time or when you last touched it here.
    static func activity(_ q: LBQuote, touched: Date?) -> Date? {
        latest(LawnBrosLogic.parseTime(q.timestamp), touched)
    }

    /// A Nextdoor lead's latest activity: posted, scraped, its status change, or your last touch.
    static func activity(_ l: LBNextdoorLead, touched: Date?) -> Date? {
        latest(LawnBrosLogic.parseTime(l.postDate), LawnBrosLogic.parseTime(l.scraped), LawnBrosLogic.parseTime(l.statusAt), touched)
    }

    /// A job's place in "Recent": your last touch, else its day (future days count as today, so a job booked for
    /// next month doesn't sit above one you finished an hour ago).
    static func activity(_ j: LBJob, touched: Date?, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let day = LawnBrosLogic.date(fromDay: j.date, calendar: calendar).map { min($0, calendar.startOfDay(for: now)) }
        return latest(day, touched)
    }

    /// Newest first by `key`; items without a time go last; ties keep their order.
    static func newestFirst<T>(_ items: [T], key: (T) -> Date?) -> [T] {
        items.enumerated()
            .map { (offset: $0.offset, item: $0.element, at: key($0.element)) }
            .sorted { a, b in
                switch (a.at, b.at) {
                case let (x?, y?): return x != y ? x > y : a.offset < b.offset
                case (.some, nil): return true
                case (nil, .some): return false
                default: return a.offset < b.offset
                }
            }
            .map { $0.item }
    }

    /// Search across people: name, address, phone (digits match "2052231234" and "223-1234").
    static func matches(_ query: String, name: String, address: String, phone: String, extra: [String] = []) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        if ([name, address] + extra).joined(separator: " ").lowercased().contains(q) { return true }
        let qd = q.filter(\.isNumber)
        return qd.count >= 3 && phone.filter(\.isNumber).contains(qd)
    }
}

/// The touches, on this phone.
@Observable
@MainActor
final class LBRecents {
    static let shared = LBRecents()
    private static let storeKey = "lawnbros.recents"

    private(set) var entries: [LBRecentEntry]

    init() {
        entries = UserDefaults.standard.data(forKey: Self.storeKey).flatMap { try? JSONDecoder().decode([LBRecentEntry].self, from: $0) } ?? []
    }

    func touch(_ kind: LBRecentKind, key: String, name: String, at: Date = Date()) {
        guard !key.isEmpty else { return }
        entries = LBRecency.touching(entries, LBRecentEntry(kind: kind, key: key, name: name, at: at))
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: Self.storeKey) }
    }

    func touched(_ kind: LBRecentKind, _ key: String) -> Date? {
        entries.first { $0.kind == kind && $0.key == key }?.at
    }

    var row: [LBRecentEntry] { LBRecency.row(entries) }

    /// The Recent row with only entries that still open something.
    func row(valid: (LBRecentEntry) -> Bool) -> [LBRecentEntry] { LBRecency.row(entries, valid: valid) }

    /// Signing out of Lawn Bros forgets them.
    func clear() {
        entries = []
        UserDefaults.standard.removeObject(forKey: Self.storeKey)
    }
}
