import Foundation

/// Folding parsed emails and carrier updates into the saved orders without duplicates. Pure and unit-tested.
enum OrderMerge {
    struct Result: Equatable {
        var orders: [TrackedOrder]
        /// Orders created or changed (to save).
        var changed: Set<UUID>
        /// Orders that just became out for delivery or delivered (for alerts).
        var arrivals: [UUID: PackageStatus]
    }

    /// Which saved order an email belongs to: same tracking number, else same order number (unless the
    /// tracking numbers differ: a split shipment), else same merchant within 3 days with no conflicting numbers.
    static func match(_ p: ParsedOrderEmail, in orders: [TrackedOrder]) -> Int? {
        if orders.contains(where: { $0.gmailMessageIds.contains(p.messageId) }) {
            return orders.firstIndex { $0.gmailMessageIds.contains(p.messageId) }
        }
        if let t = p.trackingNumber.map(TrackingNumbers.normalize),
           let i = orders.firstIndex(where: { $0.trackingNumber.map(TrackingNumbers.normalize) == t }) { return i }
        if let o = p.orderNumber.map(TrackingNumbers.normalize) {
            let same = orders.indices.filter { orders[$0].orderNumber.map(TrackingNumbers.normalize) == o }
            if p.trackingNumber == nil, let i = same.first(where: { orders[$0].isActive }) ?? same.first { return i }
            if let i = same.first(where: { orders[$0].trackingNumber == nil }) { return i }
            if !same.isEmpty { return nil }   // split shipment: a new order with the same order number
        }
        guard let m = p.merchant.map(normalizedMerchant), !m.isEmpty else { return nil }
        return orders.indices.first { i in
            let o = orders[i]
            guard !o.archived, !o.status.isFinal, normalizedMerchant(o.merchant) == m else { return false }
            if p.trackingNumber != nil, o.trackingNumber != nil { return false }
            if p.orderNumber != nil, o.orderNumber != nil { return false }
            let ref = o.orderedAt ?? o.lastUpdated
            return abs(ref.timeIntervalSince(p.date)) <= 3 * 86_400
        }
    }

    static func normalizedMerchant(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: ".com", with: "").filter { $0.isLetter || $0.isNumber }
    }

    /// Applies one email to an order (fills what's missing, moves the status forward, adds a timeline event).
    static func apply(_ p: ParsedOrderEmail, to o: inout TrackedOrder) {
        if o.merchant.isEmpty, let m = p.merchant { o.merchant = m }
        if o.items.isEmpty, !p.items.isEmpty { o.items = p.items }
        if o.orderNumber == nil { o.orderNumber = p.orderNumber }
        if o.trackingNumber == nil, let t = p.trackingNumber { o.trackingNumber = t }
        if let c = p.carrier, o.carrier == .unknown || o.carrier == .other || (o.carrier == .amazon && c != .amazon && p.trackingNumber == o.trackingNumber) {
            o.carrier = c
        }
        // An older email read late (a backlog scan) never replaces a newer ETA; a finished order keeps none.
        if let eta = p.eta, !o.status.isFinal, o.eta == nil || p.date >= o.lastUpdated { o.eta = eta }
        if !o.gmailMessageIds.contains(p.messageId) { o.gmailMessageIds.append(p.messageId) }
        // The first email about an order is when it was ordered (or the closest we know).
        if let d = o.orderedAt { if p.date < d { o.orderedAt = p.date } } else { o.orderedAt = p.date }
        if let s = p.status {
            o.apply(status: s, at: p.status == .delivered ? (p.deliveredAt ?? p.date) : p.date, text: p.summary)
            if s == .delivered, o.status == .delivered, let d = p.deliveredAt { o.deliveredAt = d }
        }
        o.lastUpdated = max(o.lastUpdated, p.date)
    }

    /// Merges emails (any order; they're applied oldest first) into the orders.
    static func merge(_ parsed: [ParsedOrderEmail], into existing: [TrackedOrder], now: Date = Date(),
                      newId: () -> UUID = { UUID() }) -> Result {
        var orders = existing
        var changed = Set<UUID>()
        var arrivals: [UUID: PackageStatus] = [:]
        for p in parsed.sorted(by: { $0.date < $1.date }) {
            if let i = match(p, in: orders) {
                if orders[i].gmailMessageIds.contains(p.messageId) { continue }   // already read
                let before = orders[i].status
                apply(p, to: &orders[i])
                changed.insert(orders[i].id)
                noteArrival(orders[i], before: before, at: p.date, now: now, into: &arrivals)
            } else {
                guard p.canCreateOrder, p.status != .cancelled || p.orderNumber != nil else { continue }
                var o = TrackedOrder(id: newId(), merchant: p.merchant ?? "", lastUpdated: p.date)
                o.source = .gmail
                o.carrier = p.carrier ?? .unknown
                apply(p, to: &o)
                if o.events.isEmpty, let s = p.status { o.addEvent(.init(date: p.date, status: s, text: p.summary ?? s.title)) }
                orders.append(o)
                changed.insert(o.id)
                noteArrival(o, before: .ordered, at: p.date, now: now, into: &arrivals)
            }
        }
        return Result(orders: orders, changed: changed, arrivals: arrivals)
    }

    /// Out for delivery / delivered reached by news from the last 24 hours (old emails never alert).
    static func noteArrival(_ o: TrackedOrder, before: PackageStatus, at date: Date, now: Date, into arrivals: inout [UUID: PackageStatus]) {
        guard o.status != before, o.status == .outForDelivery || o.status == .delivered,
              now.timeIntervalSince(date) < 24 * 3600 else { return }
        arrivals[o.id] = o.status
    }

    /// A carrier's tracking result folded into an order: forward-only status, ETA, delivered time, new events.
    static func apply(_ update: CarrierUpdate, to o: inout TrackedOrder) -> Bool {
        let before = o
        for e in update.events.sorted(by: { $0.date < $1.date }) { o.addEvent(e) }
        if let s = update.status {
            o.apply(status: s, at: update.statusDate ?? Date(), text: update.detail)
            if o.status == .delivered, let d = update.deliveredAt { o.deliveredAt = d }
        }
        if let d = update.detail { o.statusDetail = d }
        if let eta = update.eta, !o.status.isFinal { o.eta = eta }
        if o != before { o.lastUpdated = max(o.lastUpdated, update.statusDate ?? o.lastUpdated) }
        return o != before
    }
}
