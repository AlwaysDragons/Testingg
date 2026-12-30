import Foundation

// Pure decisions behind the package, route day and next event Live Activities (unit tested).
// The controllers next to this file feed them real data and pass the results to ActivityKit.

// MARK: - Packages

enum PackageActivityLogic {
    /// What the package card shows for one order.
    struct Content: Equatable {
        var orderId: UUID
        var title: String
        var items: String
        var carrier: String
        var headline: String
        var etaText: String?
        var detail: String?
        var step: Int
        var moreCount: Int
    }

    /// Step on the Ordered → Shipped → Out for delivery → Delivered bar; nil for a cancelled order.
    static func step(for status: PackageStatus) -> Int? {
        switch status {
        case .ordered, .processing: return 0
        case .shipped, .exception: return 1
        case .outForDelivery: return 2
        case .delivered: return 3
        case .cancelled: return nil
        }
    }

    /// The package worth a Live Activity: out for delivery first, then shipped with an ETA today (soonest
    /// first). `more` counts the others arriving today. Nil when nothing is arriving today.
    static func mostUrgent(_ orders: [TrackedOrder], now: Date = Date(), calendar: Calendar = .current) -> (order: TrackedOrder, more: Int)? {
        // "Out for delivery" with no news for a day is yesterday's news (tracking that never updated): skip it.
        let today = PackagesSummary.build(orders, now: now, calendar: calendar).arrivingToday.filter { o in
            if let eta = o.eta, calendar.isDate(eta, inSameDayAs: now) { return true }
            return now.timeIntervalSince(o.lastUpdated) < staleOutForDelivery
        }
        guard let first = today.first else { return nil }
        return (first, today.count - 1)
    }

    /// "Arriving today" for a date-only ETA, "Expected by 8:00 PM" when the carrier gave a time, and
    /// "Arrives between 10:00 AM–2:00 PM" when the carrier's text names a window. Nil without either.
    static func etaText(eta: Date?, detail: String?, status: PackageStatus, now: Date = Date(), calendar: Calendar = .current) -> String? {
        if status == .delivered { return nil }
        if let w = window(in: detail) { return "Arrives between \(w.from)–\(w.to)" }
        if let by = byTime(in: detail) { return "Expected by \(by)" }
        if let eta {
            let comps = calendar.dateComponents([.hour, .minute], from: eta)
            let hasTime = (comps.hour ?? 0) != 0 || (comps.minute ?? 0) != 0
            let day = PackagesSummary.dayWord(eta, now: now, calendar: calendar)
            if hasTime {
                let t = LiveActivityText.time(eta, calendar: calendar)
                return day == "today" ? "Expected by \(t)" : "Expected \(day) by \(t)"
            }
            return day == "today" ? "Arriving today" : "Expected \(day)"
        }
        return status == .outForDelivery ? "Arriving today" : nil
    }

    /// Times like "10am", "10:51 AM", "2:05pm" in carrier text, normalised to "10:51 AM".
    static func times(in text: String?) -> [String] {
        guard let text, !text.isEmpty,
              let re = try? NSRegularExpression(pattern: #"\b(\d{1,2})(?::(\d{2}))?\s*([ap])\.?\s*m\b\.?"#, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let h = Int(ns.substring(with: m.range(at: 1))), (1...12).contains(h) else { return nil }
            let minute = m.range(at: 2).location == NSNotFound ? "00" : ns.substring(with: m.range(at: 2))
            let half = ns.substring(with: m.range(at: 3)).lowercased() == "a" ? "AM" : "PM"
            return "\(h):\(minute) \(half)"
        }
    }

    /// "between 10am and 2pm" / "10:00 AM - 2:00 PM" → ("10:00 AM", "2:00 PM").
    static func window(in text: String?) -> (from: String, to: String)? {
        guard let text else { return nil }
        let lower = text.lowercased()
        let t = times(in: text)
        guard t.count >= 2 else { return nil }
        guard lower.contains("between") || lower.contains(" - ") || lower.contains("–") || lower.contains(" to ") else { return nil }
        return (t[0], t[1])
    }

    /// "by 9:00pm" → "9:00 PM".
    static func byTime(in text: String?) -> String? {
        guard let text, text.range(of: #"\bby\b"#, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        let t = times(in: text)
        return t.count == 1 ? t[0] : nil
    }

    /// Items line: "AirPods Pro +1", else the tracking tail, else "".
    static func itemsLine(_ o: TrackedOrder) -> String {
        if let first = o.items.first?.trimmingCharacters(in: .whitespacesAndNewlines), !first.isEmpty {
            return first + (o.items.count > 1 ? " +\(o.items.count - 1)" : "")
        }
        return o.trackingTail.map { "Tracking " + $0 } ?? ""
    }

    static func title(_ o: TrackedOrder) -> String {
        let m = o.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        if !m.isEmpty { return m }
        return o.carrier == .unknown || o.carrier == .other ? "Package" : o.carrier.title
    }

    static func content(_ o: TrackedOrder, more: Int, now: Date = Date(), calendar: Calendar = .current) -> Content? {
        guard let step = step(for: o.status) else { return nil }
        let detail = o.statusDetail?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Content(orderId: o.id, title: title(o), items: itemsLine(o),
                       carrier: o.carrier == .unknown || o.carrier == .other ? "" : o.carrier.title,
                       headline: o.status == .exception ? "Needs attention" : o.status.title,
                       etaText: etaText(eta: o.eta, detail: detail, status: o.status, now: now, calendar: calendar),
                       detail: (detail?.isEmpty ?? true) ? nil : detail, step: step, moreCount: max(0, more))
    }

    /// What to do with a package activity already showing for `shownId`.
    enum Decision: Equatable {
        /// Nothing should show: end everything.
        case endAll
        /// Show (start or update) this order.
        case show(UUID)
        /// The shown package was just delivered: show "Delivered" for a while, then dismiss.
        case delivered(UUID)
    }

    static func decide(shownId: UUID?, orders: [TrackedOrder], now: Date = Date(), calendar: Calendar = .current) -> Decision {
        if let id = shownId, let o = orders.first(where: { $0.id == id }), o.status == .delivered, !o.archived {
            // A newer urgent package takes over; otherwise the delivered card stays up briefly.
            if let next = mostUrgent(orders, now: now, calendar: calendar) { return .show(next.order.id) }
            return .delivered(id)
        }
        if let next = mostUrgent(orders, now: now, calendar: calendar) { return .show(next.order.id) }
        return .endAll
    }

    /// An "out for delivery" status older than this (and no ETA today) doesn't start a Live Activity.
    static let staleOutForDelivery: TimeInterval = 20 * 60 * 60

    /// How long "Delivered" stays on the Lock Screen.
    static let deliveredLinger: TimeInterval = 30 * 60
}

// MARK: - Lawn Bros route day

/// A started route: the day and its jobs in driving order (saved on this phone).
struct RouteDayPlan: Codable, Equatable, Sendable {
    var day: String
    var jobIds: [String]
    var startedAt: Date
}

enum RouteDayLogic {
    struct Job: Equatable, Sendable {
        var id: String
        var customer: String
        var address: String
        var service: String
        var price: Double
        var status: String
        var isDone: Bool { status == "completed" }
    }

    struct State: Equatable {
        var stopName: String?
        var stopAddress: String?
        var service: String?
        var currentJobId: String?
        var position: Int
        var total: Int
        var done: Int
        var earned: Double
        var expected: Double
        var finished: Bool
    }

    /// The route's state: cancelled or deleted jobs drop out; the next stop is the first job not done in
    /// driving order; earned is the price of done jobs (never a made-up figure).
    static func state(plan: RouteDayPlan, jobs: [Job]) -> State {
        let byId = Dictionary(jobs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let route = plan.jobIds.compactMap { byId[$0] }.filter { $0.status != "cancelled" }
        let doneJobs = route.filter(\.isDone)
        let earned = doneJobs.reduce(0) { $0 + max(0, $1.price) }
        let expected = route.reduce(0) { $0 + max(0, $1.price) }
        guard let idx = route.firstIndex(where: { !$0.isDone }) else {
            return State(stopName: nil, stopAddress: nil, service: nil, currentJobId: nil, position: route.count,
                         total: route.count, done: doneJobs.count, earned: earned, expected: expected, finished: true)
        }
        let next = route[idx]
        return State(stopName: next.customer.nilIfBlank.map(LawnBrosLogic.firstName),
                     stopAddress: LawnBrosLogic.shortAddress(next.address).nilIfBlank,
                     service: next.service.nilIfBlank, currentJobId: next.id, position: idx + 1,
                     total: route.count, done: doneJobs.count, earned: earned, expected: expected, finished: false)
    }

    /// The Lock Screen "Done" may complete this job: it's on the route and not done yet (so a second tap,
    /// or a tap on an old banner, does nothing).
    static func canComplete(_ jobId: String, plan: RouteDayPlan?, jobs: [Job]) -> Bool {
        guard let plan, plan.jobIds.contains(jobId), let j = jobs.first(where: { $0.id == jobId }) else { return false }
        return !j.isDone && j.status != "cancelled"
    }

    /// A plan from another day is over (the route activity never carries into tomorrow).
    static func isCurrent(_ plan: RouteDayPlan, today: String) -> Bool { plan.day == today }

    /// How long the "Route done" card stays after the last job.
    static let finishedLinger: TimeInterval = 15 * 60
}

// MARK: - Next event

enum EventActivityLogic {
    struct Candidate: Equatable, Sendable {
        var id: String
        var title: String
        var start: Date
        var end: Date
        var isAllDay: Bool
        var location: String?
        var calendarTitle: String
        var colorHex: String?
    }

    /// Shows from this long before the start…
    static let lead: TimeInterval = 30 * 60
    /// …until this long after it.
    static let trail: TimeInterval = 10 * 60

    /// Whether `start` is inside the window at `now`.
    static func inWindow(start: Date, now: Date) -> Bool {
        now >= start.addingTimeInterval(-lead) && now < start.addingTimeInterval(trail)
    }

    /// The event to count down to: timed (not all-day), inside the window, not a YMCA shift (that has its own
    /// activity), soonest start first.
    static func pick(_ events: [Candidate], shiftStarts: [Date] = [], now: Date = Date()) -> Candidate? {
        events
            .filter { !$0.isAllDay && $0.end > $0.start && inWindow(start: $0.start, now: now) }
            .filter { e in !shiftStarts.contains { abs($0.timeIntervalSince(e.start)) < 10 * 60 } }
            .sorted { $0.start != $1.start ? $0.start < $1.start : $0.id < $1.id }
            .first
    }

    /// When the activity should be gone.
    static func endTime(start: Date) -> Date { start.addingTimeInterval(trail) }
}

