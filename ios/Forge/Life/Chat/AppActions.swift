import Foundation

/// How to reverse a confirmed concert or package change.
enum AppUndo: Hashable, Sendable {
    /// The concert's decision before (restored with `ConcertsStore.restore`).
    case concert(id: UUID, decision: String, at: Date?)
    /// A package archived (or brought back): flip it again.
    case packageArchived(id: UUID, archived: Bool)
}

extension ProposedAction.Kind {
    /// Concert and package proposals (AI round 3): run with the app's own stores.
    var isAppAction: Bool { rawValue.hasPrefix("concert.") || rawValue.hasPrefix("orders.") }
}

/// Runs confirmed `concert.decide`, `orders.update` and `orders.add` cards from the chat with ConcertsStore and
/// OrdersStore (the same saves as the Concerts page and Packages), so nothing new is stored anywhere.
@MainActor
enum AppActions {
    /// The signed-in dashboard (set in LifeRootView with the proposal runner).
    static weak var store: LifeStore?

    static func run(_ p: ProposedAction) async throws -> ProposalRunner.Outcome {
        switch p.kind {
        case .concertDecide: return try await decideConcert(p)
        case .ordersUpdate: return try await updatePackage(p)
        case .ordersAdd: return try await addPackage(p)
        default: throw fail("This change can't run here.")
        }
    }

    static func undo(_ u: AppUndo) async throws {
        switch u {
        case .concert(let id, let raw, let at):
            let concerts = ConcertsStore.shared
            guard let c = concerts.concerts.first(where: { $0.id == id }) else { throw fail("That concert isn't in your list anymore.") }
            await concerts.restore(c, decision: ConcertDecision(rawValue: raw) ?? .pending, at: at)
        case .packageArchived(let id, let archived):
            guard let store else { throw fail("Sign in under Settings → Cloud sync first.") }
            guard let o = OrdersStore.shared.orders(store).first(where: { $0.id == id }) else { throw fail("That package is gone.") }
            await OrdersStore.shared.setArchived(o, archived, store: store)
        }
    }

    private static func fail(_ message: String) -> Error { CalendarService.ProposalError.other(message) }

    // MARK: Concerts

    private static func decideConcert(_ p: ProposedAction) async throws -> ProposalRunner.Outcome {
        let concerts = ConcertsStore.shared
        if concerts.concerts.isEmpty { await concerts.reload() }
        guard let raw = p.string("decision"), let decision = ConcertDecision(rawValue: raw) else { throw fail("Say yes or no.") }
        guard let c = matchConcert(concerts.concerts, id: p.string("concert_id").flatMap(UUID.init(uuidString:)),
                                   artist: p.string("artist") ?? "", day: p.string("show_date") ?? "") else {
            throw fail("Couldn't find that show in Concerts.")
        }
        guard let old = await concerts.decide(c, decision) else { throw fail(concerts.lastError ?? "Couldn't save that. Try again.") }
        let message: String
        switch decision {
        case .yes: message = "Marked going"
        case .no: message = "Skipped"
        case .pending: message = "Back to pending"
        }
        return ProposalRunner.Outcome(message: message, undo: .app(.concert(id: c.id, decision: old.decision.rawValue, at: old.at)))
    }

    /// The show by id, else by date and artist (exact name first, then one name containing the other). Pure.
    nonisolated static func matchConcert(_ list: [Concert], id: UUID?, artist: String, day: String) -> Concert? {
        if let id, let c = list.first(where: { $0.id == id }) { return c }
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !a.isEmpty else { return nil }
        let sameDay = list.filter { $0.showDate == day }
        if let c = sameDay.first(where: { $0.artist.lowercased() == a }) { return c }
        let loose = sameDay.filter { $0.artist.lowercased().contains(a) || a.contains($0.artist.lowercased()) }
        return loose.count == 1 ? loose[0] : nil
    }

    // MARK: Packages

    private static func updatePackage(_ p: ProposedAction) async throws -> ProposalRunner.Outcome {
        guard let store else { throw fail("Sign in under Settings → Cloud sync first.") }
        let orders = OrdersStore.shared
        let action = p.string("action") ?? ""
        let found = matchPackages(orders.orders(store), query: p.string("match") ?? "", archived: action == "unarchive")
        guard !found.isEmpty else { throw fail("No package matches that. Check Packages for the name.") }
        guard found.count == 1, let o = found.first else {
            throw fail("\(found.count) packages match: " + found.prefix(3).map(\.displayTitle).joined(separator: ", ") + ". Say which one.")
        }
        switch action {
        case "delivered":
            await orders.markDelivered(o, store: store)
            return ProposalRunner.Outcome(message: "Marked delivered", undo: nil)
        case "archive":
            await orders.setArchived(o, true, store: store)
            return ProposalRunner.Outcome(message: "Archived", undo: .app(.packageArchived(id: o.id, archived: false)))
        case "unarchive":
            await orders.setArchived(o, false, store: store)
            return ProposalRunner.Outcome(message: "Back in Packages", undo: .app(.packageArchived(id: o.id, archived: true)))
        case "delete":
            await orders.delete(o, store: store)
            return ProposalRunner.Outcome(message: "Deleted", undo: nil)
        default:
            throw fail("This change can't run here.")
        }
    }

    private static func addPackage(_ p: ProposedAction) async throws -> ProposalRunner.Outcome {
        guard let store else { throw fail("Sign in under Settings → Cloud sync first.") }
        let input = p.string("tracking_or_order") ?? ""
        let merchant = p.string("merchant") ?? ""
        guard OrdersStore.manualOrder(input: input, merchant: merchant, items: p.string("items") ?? "", carrier: nil, now: Date()) != nil else {
            throw fail("That isn't a tracking number. For an order number, say which store it's from.")
        }
        let ok = await OrdersStore.shared.addManual(input: input, merchant: merchant, items: p.string("items") ?? "", carrier: nil, store: store)
        guard ok else { throw fail("Couldn't save that package. Try again.") }
        return ProposalRunner.Outcome(message: "Tracking it in Packages", undo: nil)
    }

    /// Packages a few words point to: an exact tracking or order number wins; otherwise the merchant, items or title
    /// containing the words. Open packages are preferred over delivered ones; `archived` searches the archive. Pure.
    nonisolated static func matchPackages(_ orders: [TrackedOrder], query: String, archived: Bool = false) -> [TrackedOrder] {
        let squash = { (s: String) in s.lowercased().filter { !$0.isWhitespace && $0 != "-" } }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        let pool = orders.filter { $0.archived == archived }
        let exact = pool.filter { o in [o.trackingNumber, o.orderNumber].compactMap { $0 }.contains { squash($0) == squash(q) } }
        if !exact.isEmpty { return exact }
        let words = q.split(separator: " ").map(String.init)
        let hits = pool.filter { o in
            let hay = ([o.merchant, o.displayTitle] + o.items + [o.trackingNumber ?? "", o.orderNumber ?? ""]).joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
        let open = hits.filter(\.isActive)
        return open.isEmpty ? hits : open
    }

    // MARK: Card text

    /// The detail line under a concert or package card. Nil when the summary says it all.
    nonisolated static func detail(_ p: ProposedAction) -> String? {
        switch p.kind {
        case .concertDecide:
            return p.string("decision") == "no" ? "You can change it later on the Concerts page" : nil
        case .ordersAdd:
            return p.string("items")
        case .ordersUpdate:
            return p.string("action") == "delete" ? "Removes it from Packages" : nil
        default:
            return nil
        }
    }
}
