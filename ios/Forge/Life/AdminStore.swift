import Foundation
import Observation

struct Person: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var birthday: String?
    var lastContacted: Date?
    var notes: String?
    var giftIdeas: JSONValue
    var contactEveryDays: Int?
    var phone: String?

    var gifts: [String] { giftIdeas.array.compactMap(\.string) }
    /// Overdue for a catch-up (contact_every_days passed since last contact).
    func needsContact(now: Date = Date()) -> Bool {
        guard let every = contactEveryDays else { return false }
        guard let last = lastContacted else { return true }
        return now.timeIntervalSince(last) > Double(every) * 86_400
    }
}

/// One hangout, call or text with a person (table `interactions`).
struct Interaction: Decodable, Identifiable, Hashable, Sendable {
    var id: UUID
    var kind: String
    var note: String?
    var happenedAt: Date

    /// hangout | call | text | other
    enum Kind: String, CaseIterable, Identifiable {
        case hangout, call, text
        var id: String { rawValue }
        var label: String {
            switch self {
            case .hangout: return "Hung out"
            case .call: return "Call"
            case .text: return "Text"
            }
        }
        var symbol: String {
            switch self {
            case .hangout: return "person.2"
            case .call: return "phone"
            case .text: return "message"
            }
        }
    }
    var symbol: String { Kind(rawValue: kind)?.symbol ?? "bubble.left" }
    /// "Bowling" or, without a note, "Hung out".
    var summary: String { note.flatMap { $0.isEmpty ? nil : $0 } ?? Kind(rawValue: kind)?.label ?? "Talked" }
}

/// A row of `ai_list_friends`: everyone, longest-since-contact first.
struct Friend: Decodable, Identifiable, Hashable, Sendable {
    struct Last: Decodable, Hashable, Sendable { var kind: String; var note: String?; var happenedAt: Date }
    var id: UUID
    var name: String
    var lastContacted: Date?
    var daysSince: Int?
    var contactEveryDays: Int?
    var due: Bool
    var last: Last?

    /// "Bowling · 12 days ago", "Never logged".
    var subtitle: String {
        guard let d = daysSince else { return "Never logged" }
        let when = d == 0 ? "today" : d == 1 ? "yesterday" : "\(d) days ago"
        let what = last.map { Interaction(id: id, kind: $0.kind, note: $0.note, happenedAt: $0.happenedAt).summary }
        return [what, when].compactMap { $0 }.joined(separator: " · ").capitalizedFirst
    }
}

struct PersonHistory: Decodable, Sendable { var interactions: [Interaction] }

struct Birthday: Decodable, Hashable, Sendable { var id: UUID; var name: String; var next: String; var turns: Int? }

struct LifeDocument: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var title: String
    var category: String?
    var notes: String?
    var locationNote: String?
    var expiresAt: String?
    var filePath: String?
}

/// People, documents (with private file storage), shopping lists and travel packing.
@Observable
@MainActor
final class AdminStore {
    private(set) var people: [Person] = []
    private(set) var birthdays: [Birthday] = []
    private(set) var documents: [LifeDocument] = []
    /// Friend tracker list, longest since contact first; `due` = past the keep-in-touch cadence (default 30 days).
    private(set) var friends: [Friend] = []
    var lastError: String?
    private var client: SupabaseClient?

    func connect(_ client: SupabaseClient?) async {
        self.client = client
        await reload()
    }

    func reload() async {
        guard let client else { people = []; documents = []; birthdays = []; friends = []; return }
        let repo = LifeRepository(client: client)
        let cols = "id,name,birthday,last_contacted,notes,gift_ideas,contact_every_days"
        // `phone` arrived in migration 19; if the database isn't updated yet, still show people (without phones).
        // A failed fetch (offline) keeps what's shown instead of blanking the list.
        var loadedPeople = try? await repo.get("people", ["select": cols + ",phone", "order": "name.asc"]) as [Person]
        if loadedPeople == nil { loadedPeople = try? await repo.get("people", ["select": cols, "order": "name.asc"]) as [Person] }
        let loadedBirthdays = try? await repo.rpc("ai_upcoming_birthdays", ["p_days": .int(60)]) as [Birthday]
        let loadedFriends = try? await repo.rpc("ai_list_friends", ["p_default_days": .int(Self.defaultCadence)]) as [Friend]
        let loadedDocuments = try? await repo.get("documents", ["select": "id,title,category,notes,location_note,expires_at,file_path", "order": "title.asc"]) as [LifeDocument]
        // Signed out (or switched account) while loading: don't put that account's people back on screen.
        guard self.client === client else { return }
        if let loadedPeople { people = loadedPeople }
        if let loadedBirthdays { birthdays = loadedBirthdays }
        if let loadedFriends { friends = loadedFriends }
        if let loadedDocuments { documents = loadedDocuments }
    }

    // MARK: People

    /// Pass `id` when editing so a rename updates the row (and gift ideas are replaced, not merged).
    @discardableResult
    func savePerson(id: UUID? = nil, name: String, birthday: Date?, notes: String, gifts: [String], contactEvery: Int?, phone: String? = nil) async -> Bool {
        var p: Row = ["name": .string(name), "birthday": .of(birthday.map { LifeCoding.dayString($0) }), "notes": .string(notes),
                      "gift_ideas": .of(gifts), "contact_every_days": .of(contactEvery)]
        if let phone { p["phone"] = .string(phone.trimmingCharacters(in: .whitespaces)) }   // "" clears it
        if let id { p["id"] = .of(id) }
        return await call("ai_add_person", ["p": .object(p)])
    }

    func logContact(_ p: Person) async { await call("ai_log_contact", ["p_person": .string(p.id.uuidString.lowercased())]) }

    /// Days before someone without their own cadence shows under "Reach out".
    static let defaultCadence = 30

    /// Log a hangout/call/text by name; a new name adds the person. Returns false (with lastError) on failure.
    @discardableResult
    func logInteraction(name: String, kind: Interaction.Kind, note: String, at date: Date) async -> Bool {
        var p: Row = ["person": .string(name), "kind": .string(kind.rawValue),
                      "happened_at": .of(min(date, Date()))]
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { p["note"] = .string(trimmed) }
        return await call("ai_log_interaction", ["p": .object(p)])
    }

    /// A person's interactions, newest first (empty on error).
    func history(_ personId: UUID) async -> [Interaction] {
        guard let client else { return [] }
        let h: PersonHistory? = try? await LifeRepository(client: client)
            .rpc("ai_person_history", ["p_person": .string(personId.uuidString.lowercased()), "p_limit": .int(100)])
        return h?.interactions ?? []
    }

    /// Removing one recomputes the person's last contact (database trigger).
    func delete(_ i: Interaction) async {
        guard let client else { return }
        do { try await LifeRepository(client: client).delete("interactions", id: i.id); lastError = nil }
        catch { lastError = error.localizedDescription }
        await reload()
    }

    func delete(_ p: Person) async { await call("ai_delete_person", ["p_id": .of(p.id)]) }

    // MARK: Documents

    /// Pass `existing` when editing so a rename updates the row; a replaced file's old copy is removed.
    @discardableResult
    func saveDocument(existing: LifeDocument? = nil, title: String, category: String?, location: String?, expires: Date?, notes: String?,
                      file: Data?, fileExtension: String = "jpg") async -> Bool {
        guard let client else { return false }
        var path: String?
        if let file, let uid = await client.userId {
            path = "\(uid)/\(UUID().uuidString.lowercased()).\(fileExtension)"
            do {
                try await client.upload(bucket: "documents", path: path!, data: file, contentType: fileExtension == "pdf" ? "application/pdf" : "image/jpeg")
            } catch {
                // Keep the sheet's input: saving without the file would drop it silently.
                lastError = "Couldn't upload the file. Check your connection and try again."
                return false
            }
        }
        var p: [String: JSONValue] = ["title": .string(title), "expires_at": .of(expires.map { LifeCoding.dayString($0) })]
        if let category, !category.isEmpty { p["category"] = .string(category) }
        if let location { p["location_note"] = .string(location) }
        if let notes { p["notes"] = .string(notes) }
        if let path { p["file_path"] = .string(path) }
        if let existing { p["id"] = .of(existing.id) }
        let ok = await call("ai_save_document", ["p": .object(p)])
        if ok, path != nil, let old = existing?.filePath { try? await client.removeObject(bucket: "documents", path: old) }
        return ok
    }

    func delete(_ d: LifeDocument) async {
        guard let client else { return }
        if let path = d.filePath { try? await client.removeObject(bucket: "documents", path: path) }
        await call("ai_delete_document", ["p_id": .of(d.id)])
    }

    func fileURL(_ d: LifeDocument) async -> URL? {
        guard let client, let path = d.filePath else { return nil }
        return try? await client.signedURL(bucket: "documents", path: path, expiresIn: 600)
    }

    @discardableResult
    private func call(_ fn: String, _ args: Row) async -> Bool {
        guard let client else { return false }
        var ok = false
        do {
            let _: JSONValue = try await LifeRepository(client: client).rpc(fn, args)
            lastError = nil
            ok = true
        } catch { lastError = error.localizedDescription }
        await reload()
        return ok
    }
}

/// Shopping lists: items in the Shopping area grouped by data.list. Trips: items in the Travel area with
/// data.destination/start/end; their packing list is milestones. Packing templates live in the area's config.
enum Admin {
    static func list(of item: Item) -> String { item.data["list"]?.string ?? "Groceries" }

    static func templates(_ area: Area) -> [String: [String]] {
        area.config["packing_templates"]?.object.mapValues { $0.array.compactMap(\.string) } ?? [:]
    }

    static func shareText(list: String, items: [Item]) -> String {
        ([list] + items.filter { !$0.isDone }.map { "• " + $0.title }).joined(separator: "\n")
    }
}

extension LifeStore {
    /// An area for life-admin lists, created (not pinned) on first use. Lawn Bros is the exception: it's
    /// pinned so it shows on Home and in Edit Home instead of disappearing after it's created.
    func adminArea(named name: String, icon: String) async -> Area? {
        if let a = area(named: name) { return a }
        guard let a = await createArea(name: name, kind: name == "Shopping" ? "tasks" : "custom", icon: icon, color: nil) else { return nil }
        await updateArea(a, ["pinned": .bool(name == "Lawn Bros")])
        return area(a.id)
    }
}
