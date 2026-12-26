import Foundation

/// The glance: what's arriving today, what's on the way, and the one package to show first.
/// Used by the Home widget, the Orders page sections and the assistant's context line. Pure.
struct PackagesSummary: Equatable, Sendable {
    var arrivingToday: [TrackedOrder] = []
    var inTransit: [TrackedOrder] = []
    var processing: [TrackedOrder] = []
    var deliveredRecently: [TrackedOrder] = []
    var archived: [TrackedOrder] = []
    var deliveredToday = 0

    /// The package to lead with: out for delivery first, then the nearest ETA, then the latest news.
    var nearest: TrackedOrder? { arrivingToday.first ?? inTransit.first ?? processing.first }
    var activeCount: Int { arrivingToday.count + inTransit.count + processing.count }
    var hasContent: Bool { activeCount > 0 || deliveredToday > 0 }

    static func build(_ orders: [TrackedOrder], now: Date = Date(), calendar: Calendar = .current) -> PackagesSummary {
        var s = PackagesSummary()
        let recentCutoff = calendar.date(byAdding: .day, value: -14, to: calendar.startOfDay(for: now)) ?? now
        for o in orders {
            if o.archived { s.archived.append(o); continue }
            switch o.status {
            case .delivered:
                let d = o.deliveredAt ?? o.lastUpdated
                if d >= recentCutoff { s.deliveredRecently.append(o) }
                if calendar.isDate(d, inSameDayAs: now) { s.deliveredToday += 1 }
            case .cancelled:
                if o.lastUpdated >= recentCutoff { s.deliveredRecently.append(o) }
            case .outForDelivery:
                // Only today's "out for delivery" counts; an old one whose delivery news never came waits in transit.
                let news = o.events.filter { $0.status == .outForDelivery }.map(\.date).max() ?? o.lastUpdated
                if calendar.isDate(news, inSameDayAs: now) { s.arrivingToday.append(o) } else { s.inTransit.append(o) }
            case .shipped, .exception:
                if let eta = o.eta, calendar.isDate(eta, inSameDayAs: now) { s.arrivingToday.append(o) } else { s.inTransit.append(o) }
            case .ordered, .processing:
                s.processing.append(o)
            }
        }
        let byEta: (TrackedOrder, TrackedOrder) -> Bool = { a, b in
            switch (a.eta, b.eta) {
            case let (x?, y?): return x != y ? x < y : a.lastUpdated > b.lastUpdated
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.lastUpdated > b.lastUpdated
            }
        }
        s.arrivingToday.sort { a, b in
            (a.status == .outForDelivery) != (b.status == .outForDelivery) ? a.status == .outForDelivery : byEta(a, b)
        }
        s.inTransit.sort(by: byEta)
        s.processing.sort { $0.lastUpdated > $1.lastUpdated }
        s.deliveredRecently.sort { ($0.deliveredAt ?? $0.lastUpdated) > ($1.deliveredAt ?? $1.lastUpdated) }
        s.archived.sort { $0.lastUpdated > $1.lastUpdated }
        return s
    }

    // MARK: Words

    /// Hero number and its label for the widget: "2 arriving today", else "3 on the way", else "1 delivered today".
    var hero: (value: Int, label: String) {
        if !arrivingToday.isEmpty { return (arrivingToday.count, "arriving today") }
        if !inTransit.isEmpty { return (inTransit.count, "on the way") }
        if !processing.isEmpty { return (processing.count, "processing") }
        return (deliveredToday, "delivered today")
    }

    /// "Amazon · AirPods" or "USPS …1234" for a row.
    static func name(_ o: TrackedOrder) -> String {
        if !o.merchant.isEmpty || !o.items.isEmpty { return o.displayTitle }
        return [o.carrier == .unknown ? "Package" : o.carrier.title, o.trackingTail].compactMap { $0 }.joined(separator: " ")
    }

    /// "Out for delivery", "Shipped · ETA Mon", "Delivered Dec 24".
    static func statusLine(_ o: TrackedOrder, now: Date = Date(), calendar: Calendar = .current) -> String {
        switch o.status {
        case .delivered:
            guard let d = o.deliveredAt else { return "Delivered" }
            return "Delivered " + dayWord(d, now: now, calendar: calendar)
        case .outForDelivery:
            return "Out for delivery"
        default:
            if let eta = o.eta, !o.status.isFinal { return o.status.title + " · ETA " + dayWord(eta, now: now, calendar: calendar) }
            return o.status.title
        }
    }

    /// "today", "tomorrow", "Mon" (this week), "Dec 24".
    static func dayWord(_ d: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(d, inSameDayAs: now) { return "today" }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(d, inSameDayAs: t) { return "tomorrow" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(d, inSameDayAs: y) { return "yesterday" }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = calendar.timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: d)).day ?? 99
        df.dateFormat = (1...6).contains(days) ? "EEE" : "MMM d"
        return df.string(from: d)
    }

    /// The widget's one secondary line about the nearest package.
    func detailLine(now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let n = nearest else { return nil }
        return Self.name(n) + " · " + Self.statusLine(n, now: now, calendar: calendar)
    }

    /// "Packages: 2 in transit (Amazon · headphones — out for delivery today; USPS …1234 — shipped, ETA Mon); 1 processing (Target)".
    /// Nil with nothing active and nothing delivered today.
    func contextLine(now: Date = Date(), calendar: Calendar = .current, limit: Int = 4) -> String? {
        let moving = arrivingToday + inTransit
        let today = Set(arrivingToday.map(\.id))
        func describe(_ list: [TrackedOrder], withStatus: Bool) -> String {
            var parts = list.prefix(limit).map { o -> String in
                guard withStatus else { return Self.name(o) }
                var status = o.status == .outForDelivery ? (today.contains(o.id) ? "out for delivery today" : "out for delivery")
                    : o.status.title.lowercased()
                if o.status != .outForDelivery, let eta = o.eta { status += ", ETA " + Self.dayWord(eta, now: now, calendar: calendar) }
                return Self.name(o) + " — " + status
            }
            if list.count > limit { parts.append("+\(list.count - limit) more") }
            return "(" + parts.joined(separator: "; ") + ")"
        }
        var pieces: [String] = []
        if !moving.isEmpty { pieces.append("\(moving.count) in transit " + describe(moving, withStatus: true)) }
        if !processing.isEmpty { pieces.append("\(processing.count) processing " + describe(processing, withStatus: false)) }
        if deliveredToday > 0 { pieces.append("\(deliveredToday) delivered today") }
        return pieces.isEmpty ? nil : "Packages: " + pieces.joined(separator: "; ")
    }
}
