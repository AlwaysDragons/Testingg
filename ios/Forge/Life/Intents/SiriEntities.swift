import AppIntents
import Foundation

// Things Siri, Shortcuts and Apple Intelligence can pick by name: people (the friend tracker), open to-dos and
// reminders, and upcoming Lawn Bros jobs. Every list comes from the app's own data (Supabase with the saved
// session, or the Lawn Bros store's on-device cache), matched loosely with SiriNameMatch.

// MARK: People

struct SiriPersonEntity: AppEntity, Identifiable, Hashable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Person"
    static let defaultQuery = SiriPersonQuery()

    /// The `people` row id (lowercased UUID).
    var id: String
    var name: String
    /// "Bowling · 12 days ago" / "Never logged".
    var detail: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(detail)") }
}

struct SiriPersonQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SiriPersonEntity] {
        let all = await SiriData.people()
        return all.filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [SiriPersonEntity] {
        let all = await SiriData.people()
        return SiriNameMatch.ranked(string, in: all, name: { $0.name })
    }

    func suggestedEntities() async throws -> [SiriPersonEntity] { await SiriData.people() }
}

// MARK: To-dos and reminders

struct SiriTaskEntity: AppEntity, Identifiable, Hashable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "To-do"
    static let defaultQuery = SiriTaskQuery()

    /// "item:<uuid>" or "reminder:<uuid>", so a saved Shortcut still knows which table it's in.
    var id: String
    var title: String
    var detail: String

    var isReminder: Bool { id.hasPrefix("reminder:") }
    var rowId: String { String(id.split(separator: ":", maxSplits: 1).last ?? "") }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(detail)") }
}

struct SiriTaskQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SiriTaskEntity] {
        let all = await SiriData.openTasks()
        return all.filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [SiriTaskEntity] {
        let all = await SiriData.openTasks()
        return SiriNameMatch.ranked(string, in: all, name: { $0.title })
    }

    func suggestedEntities() async throws -> [SiriTaskEntity] { await SiriData.openTasks() }
}

// MARK: Lawn Bros jobs

struct SiriLawnJobEntity: AppEntity, Identifiable, Hashable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Lawn Bros job"
    static let defaultQuery = SiriLawnJobQuery()

    /// The Lawn Bros job id.
    var id: String
    var customer: String
    var service: String
    /// "Today 9 AM", "Tomorrow", "Wed, Dec 30 2 PM".
    var when: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(customer) · \(service)", subtitle: "\(when)") }
}

struct SiriLawnJobQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SiriLawnJobEntity] {
        let all = await SiriData.lawnJobs()
        return all.filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [SiriLawnJobEntity] {
        let all = await SiriData.lawnJobs()
        return SiriNameMatch.ranked(string, in: all, name: { $0.customer })
    }

    func suggestedEntities() async throws -> [SiriLawnJobEntity] { await SiriData.lawnJobs() }
}

// MARK: Choices

/// The services Siri offers for a new Lawn Bros job, each saved as the Lawn Bros sheet's own service name.
enum SiriLawnService: String, AppEnum {
    case mowing, edging, hedges, mulch, pineStraw, leafCleanup, pressureWashing, gutters, windows, other

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Service"
    static let caseDisplayRepresentations: [SiriLawnService: DisplayRepresentation] = [
        .mowing: DisplayRepresentation(title: "Mowing", synonyms: ["mow", "lawn mowing", "cut the grass", "cut"]),
        .edging: DisplayRepresentation(title: "Edging", synonyms: ["edge", "trimming", "weed eating"]),
        .hedges: DisplayRepresentation(title: "Hedges", synonyms: ["bushes", "shrubs", "hedge trimming", "bush trimming"]),
        .mulch: DisplayRepresentation(title: "Mulch", synonyms: ["mulching"]),
        .pineStraw: DisplayRepresentation(title: "Pine straw", synonyms: ["straw"]),
        .leafCleanup: DisplayRepresentation(title: "Leaf cleanup", synonyms: ["leaves", "leaf removal", "leaf"]),
        .pressureWashing: DisplayRepresentation(title: "Pressure washing", synonyms: ["power washing", "pressure wash", "washing"]),
        .gutters: DisplayRepresentation(title: "Gutters", synonyms: ["gutter cleaning", "gutter"]),
        .windows: DisplayRepresentation(title: "Windows", synonyms: ["window cleaning", "window"]),
        .other: DisplayRepresentation(title: "Other"),
    ]

    /// The service name the Lawn Bros sheet and web admin use (one of `LBConst.services`).
    var sheetName: String {
        switch self {
        case .mowing: return "Lawn Mowing"
        case .edging: return "Edging & Trimming"
        case .hedges: return "Bush & Shrub Trimming"
        case .mulch, .pineStraw: return "Pine Straw & Mulch"
        case .leafCleanup: return "Leaf Removal"
        case .pressureWashing: return "Pressure Washing"
        case .gutters: return "Gutter Cleaning"
        case .windows: return "Window Cleaning"
        case .other: return "Other"
        }
    }
}

enum SiriWeightUnit: String, AppEnum {
    case lb, kg

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Unit"
    static let caseDisplayRepresentations: [SiriWeightUnit: DisplayRepresentation] = [
        .lb: DisplayRepresentation(title: "Pounds", synonyms: ["lb", "lbs", "pound"]),
        .kg: DisplayRepresentation(title: "Kilograms", synonyms: ["kg", "kilos", "kilo"]),
    ]

    /// A bodyweight a person could weigh (stops "18" or "1850" from a mis-heard number).
    func isPlausible(_ value: Double) -> Bool {
        guard value.isFinite else { return false }
        switch self {
        case .lb: return (50...700).contains(value)
        case .kg: return (20...320).contains(value)
        }
    }
}

// MARK: Loading

/// Where the entity lists come from. Main actor: CloudSync and the Lawn Bros store live there.
@MainActor
enum SiriData {
    static var client: SupabaseClient? { CloudSync().supabase }

    /// Everyone in the friend tracker, longest since contact first. Empty when signed out or offline.
    static func people() async -> [SiriPersonEntity] {
        guard let client else { return [] }
        let friends: [Friend]? = try? await LifeRepository(client: client).rpc("ai_list_friends", ["p_default_days": .int(AdminStore.defaultCadence)])
        return (friends ?? []).map { SiriPersonEntity(id: $0.id.uuidString.lowercased(), name: $0.name, detail: $0.subtitle) }
    }

    /// Open to-dos (not habits) and open reminders. Falls back to the widget snapshot's list when offline.
    static func openTasks() async -> [SiriTaskEntity] {
        if let client {
            let repo = LifeRepository(client: client)
            let items = try? await repo.items()
            let reminders = try? await repo.reminders()
            if items != nil || reminders != nil {
                let todo = (items ?? []).filter { !$0.isDone && !$0.isHabit }.map {
                    SiriTaskEntity(id: "item:" + $0.id.uuidString.lowercased(), title: $0.title, detail: dueText($0.dueDate, prefix: "Due"))
                }
                let rem = (reminders ?? []).filter { !$0.isDone && $0.syncStatus != "pending_delete" }.map {
                    SiriTaskEntity(id: "reminder:" + $0.id.uuidString.lowercased(), title: $0.title, detail: dueText($0.remindAt, prefix: "Reminder"))
                }
                return todo + rem
            }
        }
        return (WidgetSnapshot.load()?.openTasks ?? []).map {
            SiriTaskEntity(id: ($0.kind == .reminder ? "reminder:" : "item:") + $0.id.lowercased(), title: $0.title,
                           detail: dueText($0.due, prefix: $0.kind == .reminder ? "Reminder" : "Due"))
        }
    }

    /// Lawn Bros jobs from today on that are still open, soonest first (the store's cache; refreshed once if empty).
    static func lawnJobs() async -> [SiriLawnJobEntity] {
        let lb = LawnBrosStore.shared
        guard lb.isSignedIn else { return [] }
        if !lb.hasData { await lb.refresh() }
        let today = lb.today
        return lb.jobs.filter { $0.isOpen && $0.date >= today }.sorted(by: LawnBrosLogic.byTime).prefix(40).map { entity($0) }
    }

    static func entity(_ j: LBJob) -> SiriLawnJobEntity {
        let time = j.time.isEmpty ? "" : " " + LawnBrosLogic.timeLabel(j.time)
        return SiriLawnJobEntity(id: j.id, customer: j.customer.isEmpty ? "Customer" : j.customer,
                                 service: j.service, when: LawnBrosLogic.dayLabel(j.date) + time)
    }

    private static func dueText(_ d: Date?, prefix: String) -> String {
        guard let d else { return prefix == "Due" ? "No due date" : prefix }
        return prefix + " " + d.formatted(.relative(presentation: .named))
    }
}
