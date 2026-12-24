import Foundation
import Observation

// Lead tools kept on this phone only: the "is test" flag, the Nextdoor "Quoted" stage (the
// scraper sheet has no such status), lead stages and priority. Nothing here is written to the
// Lawn Bros backend or the Google Sheet layout.

/// One pipeline for both lead sources: new → contacted → quoted → won / lost.
enum LBLeadStage: String, CaseIterable, Identifiable, Sendable {
    case new, contacted, quoted, won, lost
    var id: String { rawValue }

    var label: String {
        switch self {
        case .new: return "New"
        case .contacted: return "Contacted"
        case .quoted: return "Quoted"
        case .won: return "Won"
        case .lost: return "Lost"
        }
    }

    var isOpen: Bool { self == .new || self == .contacted || self == .quoted }
}

/// Pure lead rules (no store), so they can be tested.
enum LBLeadLogic {
    // MARK: Ids for the local flags (website and Nextdoor ids never collide)

    static func id(quote q: LBQuote) -> String { "q:" + q.id }
    static func id(lead l: LBNextdoorLead) -> String { "nd:" + l.key }

    // MARK: Test leads

    /// "TEST - Claude booking check", "test lead", "Testing 123": the word test/testing anywhere.
    static func looksLikeTest(_ parts: [String]) -> Bool {
        let text = parts.joined(separator: " ")
        return text.range(of: #"(?i)\btest(ing)?\b"#, options: .regularExpression) != nil
    }

    static func looksLikeTest(_ q: LBQuote) -> Bool { looksLikeTest([q.name, q.services, q.notes, q.adminNotes]) }
    static func looksLikeTest(_ l: LBNextdoorLead) -> Bool { looksLikeTest([l.author, l.services, l.content]) }

    static func withoutTests(_ quotes: [LBQuote], testIds: Set<String>) -> [LBQuote] {
        quotes.filter { !testIds.contains(id(quote: $0)) }
    }

    static func withoutTests(_ leads: [LBNextdoorLead], testIds: Set<String>) -> [LBNextdoorLead] {
        leads.filter { !testIds.contains(id(lead: $0)) }
    }

    // MARK: Stages (mapped onto what the backend stores)

    /// Website leads keep their status on the Quotes sheet: booked reads as Won, dead as Lost.
    static func stage(_ q: LBQuote) -> LBLeadStage {
        switch q.status {
        case "contacted": return .contacted
        case "quoted": return .quoted
        case "booked": return .won
        case "dead": return .lost
        default: return .new
        }
    }

    static func quoteStatus(for s: LBLeadStage) -> String {
        switch s {
        case .new: return "new"
        case .contacted: return "contacted"
        case .quoted: return "quoted"
        case .won: return "booked"
        case .lost: return "dead"
        }
    }

    /// Nextdoor leads: replied = Contacted (Quoted when marked so on this phone), booked = Won, not_fit = Lost.
    static func stage(_ l: LBNextdoorLead, localDone: Set<String>, quotedLocally: Bool) -> LBLeadStage {
        switch l.status {
        case "booked": return .won
        case "not_fit": return .lost
        case "replied": return quotedLocally ? .quoted : .contacted
        default:
            if quotedLocally { return .quoted }
            return localDone.contains(l.key) ? .contacted : .new
        }
    }

    /// What `lead_status` gets for a stage ("" = open). Quoted is saved as replied plus the local flag.
    static func nextdoorStatus(for s: LBLeadStage) -> String {
        switch s {
        case .new: return ""
        case .contacted, .quoted: return "replied"
        case .won: return "booked"
        case .lost: return "not_fit"
        }
    }

    // MARK: Priority

    /// Higher first. New beats contacted beats quoted; within a stage the longest wait wins
    /// (capped at four days), a phone number adds a little (you can call right away), and
    /// test leads always go last.
    static func priority(stage: LBLeadStage, hoursWaiting: Double?, hasPhone: Bool, isTest: Bool) -> Double {
        if isTest { return -1_000 }
        let base: Double
        switch stage {
        case .new: base = 400
        case .contacted: base = 300
        case .quoted: base = 200
        case .won: base = 0
        case .lost: base = -100
        }
        return base + min(max(hoursWaiting ?? 0, 0), 96) + (hasPhone ? 10 : 0)
    }

    static func hoursWaiting(_ q: LBQuote, now: Date = Date()) -> Double? {
        LawnBrosLogic.parseTime(q.timestamp).map { now.timeIntervalSince($0) / 3600 }
    }

    static func priority(_ q: LBQuote, testIds: Set<String>, now: Date = Date()) -> Double {
        priority(stage: stage(q), hoursWaiting: hoursWaiting(q, now: now),
                 hasPhone: !LawnBrosLogic.digits(q.phone).isEmpty, isTest: testIds.contains(id(quote: q)))
    }

    static func priority(_ l: LBNextdoorLead, localDone: Set<String>, quoted: Set<String>, testIds: Set<String>, now: Date = Date()) -> Double {
        priority(stage: stage(l, localDone: localDone, quotedLocally: quoted.contains(l.key)),
                 hoursWaiting: LawnBrosLogic.hoursWaiting(l, now: now),
                 hasPhone: !LawnBrosLogic.digits(l.phone).isEmpty, isTest: testIds.contains(id(lead: l)))
    }

    /// Stable sort by priority (ties keep the incoming order).
    static func byPriority<T>(_ items: [T], _ score: (T) -> Double) -> [T] {
        items.enumerated()
            .map { (offset: $0.offset, item: $0.element, score: score($0.element)) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.offset < $1.offset }
            .map(\.item)
    }

    static func sorted(_ quotes: [LBQuote], testIds: Set<String>, now: Date = Date()) -> [LBQuote] {
        byPriority(quotes) { priority($0, testIds: testIds, now: now) }
    }

    static func sorted(_ leads: [LBNextdoorLead], localDone: Set<String>, quoted: Set<String>, testIds: Set<String>, now: Date = Date()) -> [LBNextdoorLead] {
        byPriority(leads) { priority($0, localDone: localDone, quoted: quoted, testIds: testIds, now: now) }
    }

    // MARK: Prefilled texts (opened in Messages; you press send)

    static func leadText(_ q: LBQuote) -> String {
        LawnBrosLogic.fill(LBConst.leadTemplates[0].text, first: LawnBrosLogic.firstName(q.name),
                           service: q.services.lowercased().nilIfEmpty ?? "your project")
    }

    static func leadText(_ l: LBNextdoorLead) -> String {
        LawnBrosLogic.fill(LBConst.nextdoorTemplates[0].text, first: LawnBrosLogic.firstName(l.author),
                           service: (l.services.split(separator: ",").first.map(String.init) ?? "yard work").lowercased())
    }

    static func rebookText(_ c: LBCustomer) -> String {
        LawnBrosLogic.fill(LBConst.customerTemplates[0].text, first: LawnBrosLogic.firstName(c.name),
                           service: (c.services.first ?? "yard work").lowercased())
    }
}

/// The on-device lead flags. Observable so lists and counts update the moment one changes.
@Observable
@MainActor
final class LBLocalLeads {
    static let shared = LBLocalLeads()

    private enum Keys {
        static let test = "lawnbros.testLeads"
        static let quoted = "lawnbros.ndQuoted"
        static let notTest = "lawnbros.notTestLeads"
    }

    private let defaults: UserDefaults
    /// Leads marked as tests (ids from `LBLeadLogic.id`): left out of every count, alert and the assistant.
    private(set) var testIds: Set<String>
    /// Nextdoor lead keys at the Quoted stage.
    private(set) var quoted: Set<String>
    /// Leads that look like tests but you said aren't (the suggestion stays hidden).
    private(set) var notTestIds: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        testIds = Set(defaults.stringArray(forKey: Keys.test) ?? [])
        quoted = Set(defaults.stringArray(forKey: Keys.quoted) ?? [])
        notTestIds = Set(defaults.stringArray(forKey: Keys.notTest) ?? [])
    }

    func isTest(_ q: LBQuote) -> Bool { testIds.contains(LBLeadLogic.id(quote: q)) }
    func isTest(_ l: LBNextdoorLead) -> Bool { testIds.contains(LBLeadLogic.id(lead: l)) }

    func setTest(_ id: String, _ on: Bool) {
        if on { testIds.insert(id); notTestIds.remove(id) } else { testIds.remove(id); notTestIds.insert(id) }
        defaults.set(Array(testIds), forKey: Keys.test)
        defaults.set(Array(notTestIds), forKey: Keys.notTest)
    }

    func setQuoted(_ key: String, _ on: Bool) {
        if on { quoted.insert(key) } else { quoted.remove(key) }
        defaults.set(Array(quoted), forKey: Keys.quoted)
    }

    /// Unflagged leads whose text says "test" and that you haven't waved off.
    func suggestions(quotes: [LBQuote], leads: [LBNextdoorLead]) -> (quotes: [LBQuote], leads: [LBNextdoorLead]) {
        let skip = testIds.union(notTestIds)
        return (quotes.filter { !skip.contains(LBLeadLogic.id(quote: $0)) && LBLeadLogic.looksLikeTest($0) },
                leads.filter { !skip.contains(LBLeadLogic.id(lead: $0)) && LBLeadLogic.looksLikeTest($0) })
    }
}

extension LawnBrosStore {
    private var flags: LBLocalLeads { LBLocalLeads.shared }

    /// Open Nextdoor leads, highest priority first (tests already left out).
    var prioritizedOpenLeads: [LBNextdoorLead] {
        LBLeadLogic.sorted(openLeads, localDone: localDone, quoted: flags.quoted, testIds: flags.testIds)
    }

    /// New website leads, highest priority first (tests already left out).
    var prioritizedNewQuotes: [LBQuote] { LBLeadLogic.sorted(newQuotes, testIds: flags.testIds) }

    func stage(_ l: LBNextdoorLead) -> LBLeadStage {
        LBLeadLogic.stage(l, localDone: localDone, quotedLocally: flags.quoted.contains(l.key))
    }

    func setStage(_ q: LBQuote, _ s: LBLeadStage) async { await updateQuote(q, status: LBLeadLogic.quoteStatus(for: s)) }

    func setStage(_ l: LBNextdoorLead, _ s: LBLeadStage) async {
        flags.setQuoted(l.key, s == .quoted)
        await setLeadStatus(l, LBLeadLogic.nextdoorStatus(for: s))
    }
}
