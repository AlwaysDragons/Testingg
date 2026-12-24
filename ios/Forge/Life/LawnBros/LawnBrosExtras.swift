import Foundation

// The rest of the web admin (app.js), ported as pure logic: website reviews, crew availability,
// the season money goal, the Jobs 14-day strip, Lawn Bros jobs on the Today timeline and where a
// lead notification should open. No network, no UI: unit-tested in LawnBrosTests.

/// One website review from `AdminData.reviews`: `{id, name, area, text, rating, source, services, ...}`.
/// The raw JSON is kept so fields this app doesn't know about are saved back untouched.
struct LBReview: Codable, Identifiable, Hashable, Sendable {
    var raw: [String: JSONValue]

    init(raw: [String: JSONValue]) { self.raw = raw }

    init(from decoder: Decoder) throws {
        raw = try decoder.singleValueContainer().decode([String: JSONValue].self)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(raw)
    }

    private func text(_ key: String) -> String { raw[key]?.lbText ?? "" }

    var id: String { get { text("id") } set { raw["id"] = .string(newValue) } }
    var name: String { get { text("name") } set { raw["name"] = .string(newValue) } }
    var area: String { get { text("area") } set { raw["area"] = .string(newValue) } }
    var body: String { get { text("text") } set { raw["text"] = .string(newValue) } }
    var services: String { get { text("services") } set { raw["services"] = .string(newValue) } }
    var source: String { get { text("source") } set { raw["source"] = .string(newValue) } }
    /// 1-5; missing or unreadable reads as 5 (app.js `Number(r.rating) || 5`).
    var rating: Int {
        get { let r = Int(raw["rating"]?.double ?? 0); return r > 0 ? min(r, 5) : 5 }
        set { raw["rating"] = .int(max(1, min(5, newValue))) }
    }

    /// A blank review with the web admin's defaults.
    static func new(stamp: Int = Int(Date().timeIntervalSince1970 * 1000)) -> LBReview {
        LBReview(raw: ["id": .string("rev_\(stamp)"), "name": .string(""), "area": .string(""), "text": .string(""),
                       "rating": .int(5), "source": .string("Google"), "services": .string("")])
    }

    static let sources = ["Google", "Facebook", "Nextdoor", "Yelp", "In Person", "Text Message", "Other"]
}

/// Crew availability (`AdminData.availability`: `{ "YYYY-MM-DD": { "raoul": "available" } }`).
enum LBAvail {
    static let options: [LBConst.Option] = [.init(id: "available", label: "Available"), .init(id: "maybe", label: "Maybe"),
                                            .init(id: "busy", label: "Busy"), .init(id: "off", label: "Off")]

    /// Tap cycles Available → Maybe → Busy → Off → not set (app.js `avail`).
    static func next(after current: String) -> String {
        guard let i = options.firstIndex(where: { $0.id == current }) else { return options[0].id }
        return i == options.count - 1 ? "" : options[i + 1].id
    }

    static func label(_ id: String) -> String { id.isEmpty ? "Not set" : LBConst.label(options, id) }
}

extension LBAdminData {
    var rawReviews: [JSONValue] { raw["reviews"]?.array ?? [] }
    var reviews: [LBReview] { rawReviews.compactMap { v in if case .object(let o) = v { return LBReview(raw: o) } else { return nil } } }

    /// Status for one crew member on one day ("" = not set).
    func availability(on day: String, member: String) -> String {
        raw["availability"]?[day]?[member]?.lbText ?? ""
    }
}

/// Where tapping a Lawn Bros notification goes.
enum LBNotificationTarget: Equatable, Sendable {
    case lead(String)
    case leads
}

/// One cell of the Jobs 14-day strip.
struct LBStripDay: Identifiable, Hashable, Sendable {
    var day: String
    var jobs: Int
    var id: String { day }
}

extension LawnBrosLogic {
    // MARK: Today timeline

    /// Prefix that marks a timeline event as a Lawn Bros job.
    static let eventPrefix = "lawnbros:"

    /// Today's timed, active jobs as calendar events marked "Lawn Bros" (untimed jobs stay in the
    /// Lawn Bros section, since a calendar event needs a start time).
    static func calEvents(_ jobs: [LBJob], day: String, colorHex: String? = nil, calendar: Calendar = .current) -> [CalEvent] {
        Self.jobs(on: day, jobs).compactMap { j -> CalEvent? in
            guard let start = start(of: j, calendar: calendar) else { return nil }
            let minutes = j.duration > 0 ? j.duration : 60
            let title = j.customer.isEmpty ? (j.service.isEmpty ? "Job" : j.service) : j.customer
            return CalEvent(id: eventPrefix + j.id, title: title, start: start, end: start.addingTimeInterval(Double(minutes) * 60),
                            isAllDay: false, calendarTitle: ["Lawn Bros", j.service].filter { !$0.isEmpty }.joined(separator: " · "), colorHex: colorHex)
        }
    }

    /// The job id behind a timeline event, or nil for an ordinary calendar event.
    static func jobId(fromEventId id: String) -> String? {
        id.hasPrefix(eventPrefix) ? String(id.dropFirst(eventPrefix.count)).nilIfEmpty : nil
    }

    // MARK: Jobs day strip

    /// The next `days` days from today with their active job counts (app.js `jobsView` strip).
    static func dayStrip(_ jobs: [LBJob], today: String, days: Int = 14) -> [LBStripDay] {
        (0..<max(0, days)).map { i in
            let d = addDays(today, i)
            return LBStripDay(day: d, jobs: Self.jobs(on: d, jobs).count)
        }
    }

    /// Every job on one day, cancelled ones included (the strip's day view, like app.js).
    static func allJobs(on day: String, _ jobs: [LBJob]) -> [LBJob] {
        jobs.filter { $0.date == day }.sorted(by: byTime)
    }

    // MARK: Money goal (stored on this phone, like app.js `lb2_goal_<year>`)

    struct GoalProgress: Equatable, Sendable {
        /// 0...1 of the goal earned.
        var earned: Double
        /// 0...1 of the goal booked on top, capped so the two never pass 1.
        var booked: Double
        /// Earned + booked as a whole percent of the goal (can pass 100).
        var percent: Int
    }

    /// nil without a goal. Never invents a goal: 0 or less means none set.
    static func goalProgress(earned: Double, booked: Double, goal: Double) -> GoalProgress? {
        guard goal > 0 else { return nil }
        let e = min(1, max(0, earned / goal))
        let b = max(0, min(1 - e, booked / goal))
        return GoalProgress(earned: e, booked: b, percent: Int(((earned + booked) / goal * 100).rounded()))
    }

    // MARK: Reviews

    /// Average stars to one decimal, nil when there are no reviews.
    static func reviewAverage(_ reviews: [LBReview]) -> Double? {
        guard !reviews.isEmpty else { return nil }
        let avg = Double(reviews.reduce(0) { $0 + $1.rating }) / Double(reviews.count)
        return (avg * 10).rounded() / 10
    }

    /// Who to ask for a review: customers with a phone and a finished job, latest visit first (12 max).
    static func reviewAskList(_ customers: [LBCustomer]) -> [LBCustomer] {
        Array(customers.filter { !digits($0.phone).isEmpty && !$0.last.isEmpty }.sorted { $0.last > $1.last }.prefix(12))
    }

    // MARK: Notifications

    /// "lawnbros.nudge.<key>" opens that lead; "lawnbros.new" opens the one new lead, or the list when
    /// there were several. Anything else isn't ours.
    static func notificationTarget(_ requestId: String, singleNewLead: String?) -> LBNotificationTarget? {
        let nudge = "lawnbros.nudge."
        if requestId.hasPrefix(nudge) {
            let key = String(requestId.dropFirst(nudge.count))
            return key.isEmpty ? .leads : .lead(key)
        }
        if requestId == "lawnbros.new" {
            if let k = singleNewLead, !k.isEmpty { return .lead(k) }
            return .leads
        }
        return nil
    }
}
