import Foundation

// Orders and packages: the model. One order = one item in the "Orders" area; the whole order lives in
// `items.data` (snake_case keys, kind "order") so the assistant and other devices read the same thing.
// Pure and unit-tested (OrdersTests).

enum PackageCarrier: String, Codable, CaseIterable, Identifiable, Sendable {
    case usps, ups, fedex, amazon, dhl, other, unknown

    var id: String { rawValue }

    var title: String {
        switch self {
        case .usps: return "USPS"
        case .ups: return "UPS"
        case .fedex: return "FedEx"
        case .amazon: return "Amazon"
        case .dhl: return "DHL"
        case .other: return "Other"
        case .unknown: return "Unknown"
        }
    }
}

enum PackageStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case ordered, processing, shipped, outForDelivery = "out_for_delivery", delivered, exception, cancelled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ordered: return "Ordered"
        case .processing: return "Processing"
        case .shipped: return "Shipped"
        case .outForDelivery: return "Out for delivery"
        case .delivered: return "Delivered"
        case .exception: return "Needs attention"
        case .cancelled: return "Cancelled"
        }
    }

    /// Order along the normal path (exception and cancelled sit outside it).
    var rank: Int {
        switch self {
        case .ordered: return 0
        case .processing: return 1
        case .shipped, .exception: return 2
        case .outForDelivery: return 3
        case .delivered: return 4
        case .cancelled: return 5
        }
    }

    /// Delivered or cancelled: nothing more will happen.
    var isFinal: Bool { self == .delivered || self == .cancelled }

    /// Status only moves forward. Exception can interrupt anything that isn't final; from exception any
    /// shipped-or-later status takes over again. Cancelled is accepted until the package is delivered.
    static func advance(_ current: PackageStatus, to new: PackageStatus) -> PackageStatus {
        if new == current || current.isFinal { return current }
        switch new {
        case .exception, .cancelled: return new
        default: break
        }
        if current == .exception { return new.rank >= PackageStatus.shipped.rank ? new : current }
        return new.rank > current.rank ? new : current
    }

    /// Statuses with "in transit" meaning (on its way, or a problem on the way).
    var isMoving: Bool { self == .shipped || self == .outForDelivery || self == .exception }
}

struct TrackedOrder: Identifiable, Hashable, Sendable {
    struct Event: Hashable, Sendable {
        var date: Date
        var status: PackageStatus
        var text: String
    }

    enum Source: String, Sendable { case gmail, manual }

    var id: UUID
    var merchant: String
    var items: [String] = []
    var orderNumber: String?
    var trackingNumber: String?
    var carrier: PackageCarrier = .unknown
    var status: PackageStatus = .ordered
    var statusDetail: String?
    var orderedAt: Date?
    var shippedAt: Date?
    var eta: Date?
    var deliveredAt: Date?
    var lastUpdated: Date
    var source: Source = .manual
    var gmailMessageIds: [String] = []
    var events: [Event] = []
    var archived = false

    /// "Amazon · AirPods Pro" style title for the item row and the assistant.
    var displayTitle: String {
        let m = merchant.isEmpty ? (carrier == .unknown || carrier == .other ? "Package" : carrier.title) : merchant
        guard let first = items.first, !first.isEmpty else { return m }
        let more = items.count > 1 ? " +\(items.count - 1)" : ""
        return "\(m) · \(first)\(more)"
    }

    /// "…1234" for rows.
    var trackingTail: String? {
        guard let t = trackingNumber, t.count > 4 else { return trackingNumber }
        return "…" + t.suffix(4)
    }

    /// Open: not archived, not cancelled, and not delivered.
    var isActive: Bool { !archived && !status.isFinal }

    /// Moves the status forward (see `PackageStatus.advance`) and records an event when it changed.
    /// Returns true when the status changed.
    @discardableResult
    mutating func apply(status new: PackageStatus, at date: Date, text: String?) -> Bool {
        let next = PackageStatus.advance(status, to: new)
        let changed = next != status
        if changed {
            status = next
            switch next {
            case .shipped, .outForDelivery: if shippedAt == nil { shippedAt = date }
            case .delivered: deliveredAt = deliveredAt ?? date
            default: break
            }
        }
        let line = (text?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : String($0.prefix(160)) } ?? next.title
        // A rejected (backward) status adds nothing; a repeat of the current one can add new detail.
        if new == next { addEvent(Event(date: date, status: next, text: line)) }
        return changed
    }

    /// Keeps the timeline unique (same status, same text, same day) and newest first.
    mutating func addEvent(_ e: Event, calendar: Calendar = .current) {
        if events.contains(where: { $0.status == e.status && $0.text == e.text && calendar.isDate($0.date, inSameDayAs: e.date) }) { return }
        events.append(e)
        events.sort { $0.date > $1.date }
        if events.count > 40 { events = Array(events.prefix(40)) }
    }
}

// MARK: - items.data coding

extension TrackedOrder {
    static let kindValue = "order"

    /// Whether an item's data is an order.
    static func isOrder(_ data: JSONValue) -> Bool { data["kind"]?.string == kindValue }

    /// The jsonb object stored in `items.data`.
    var json: JSONValue {
        var o: [String: JSONValue] = [
            "kind": .string(Self.kindValue),
            "merchant": .string(merchant),
            "items": .of(items),
            "order_number": .of(orderNumber),
            "tracking_number": .of(trackingNumber),
            "carrier": .string(carrier.rawValue),
            "status": .string(status.rawValue),
            "status_detail": .of(statusDetail),
            "ordered_at": .of(orderedAt),
            "shipped_at": .of(shippedAt),
            "eta": .of(eta),
            "delivered_at": .of(deliveredAt),
            "last_updated": .of(lastUpdated),
            "source": .string(source.rawValue),
            "gmail_message_ids": .of(gmailMessageIds),
            "archived": .bool(archived),
        ]
        o["events"] = .array(events.map { e in
            .object(["date": .of(e.date), "status": .string(e.status.rawValue), "text": .string(e.text)])
        })
        return .object(o)
    }

    /// Reads an order back from `items.data`. Keys are read snake_case or camelCase, so a decoder that
    /// converts keys can't lose data. Nil when the data isn't an order.
    init?(id: UUID, json: JSONValue, fallbackDate: Date) {
        guard Self.isOrder(json) else { return nil }
        func v(_ key: String) -> JSONValue? {
            if let x = json[key], x != .null { return x }
            let camel = Self.camel(key)
            if let x = json[camel], x != .null { return x }
            return nil
        }
        func str(_ key: String) -> String? { v(key)?.string.flatMap { $0.isEmpty ? nil : $0 } }
        func date(_ key: String) -> Date? { str(key).flatMap(LifeCoding.parse) }
        self.id = id
        merchant = str("merchant") ?? ""
        items = (v("items")?.array ?? []).compactMap(\.string)
        orderNumber = str("order_number")
        trackingNumber = str("tracking_number")
        carrier = str("carrier").flatMap(PackageCarrier.init(rawValue:)) ?? .unknown
        status = str("status").flatMap(PackageStatus.init(rawValue:)) ?? .ordered
        statusDetail = str("status_detail")
        orderedAt = date("ordered_at")
        shippedAt = date("shipped_at")
        eta = date("eta")
        deliveredAt = date("delivered_at")
        lastUpdated = date("last_updated") ?? fallbackDate
        source = str("source").flatMap(Source.init(rawValue:)) ?? .manual
        gmailMessageIds = (v("gmail_message_ids")?.array ?? []).compactMap(\.string)
        archived = v("archived")?.bool ?? false
        events = (v("events")?.array ?? []).compactMap { e in
            guard let d = e["date"]?.string.flatMap(LifeCoding.parse),
                  let s = e["status"]?.string.flatMap(PackageStatus.init(rawValue:)) else { return nil }
            return Event(date: d, status: s, text: e["text"]?.string ?? s.title)
        }
    }

    /// "order_number" → "orderNumber".
    static func camel(_ snake: String) -> String {
        let parts = snake.split(separator: "_")
        guard let first = parts.first else { return snake }
        return String(first) + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }
}
