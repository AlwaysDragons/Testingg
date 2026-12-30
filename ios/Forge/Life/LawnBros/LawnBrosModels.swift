import Foundation

// Lawn Bros admin data, in the same shapes the web admin (lawnbros.org/admin, app.js) and the
// Apps Script backend use. Jobs and the admin state keep their raw JSON, so fields this app
// doesn't know about are saved back untouched and the web admin keeps working side by side.

extension JSONValue {
    /// The value as text the way the web admin reads it (`String(v)`): numbers without a trailing ".0".
    var lbText: String {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .number(let d): return d.rounded() == d && abs(d) < 1e15 ? String(Int(d)) : String(d)
        case .bool(let b): return b ? "true" : "false"
        case .null, .array, .object: return ""
        }
    }

    /// Truthy like JavaScript (`!!v`) for flags such as `oneTime`.
    var lbTruthy: Bool {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .number(let d): return d != 0
        case .string(let s): return !s.isEmpty && s != "false" && s != "0"
        case .null: return false
        case .array, .object: return true
        }
    }
}

/// One job from `AdminData.jobs`: `{id, customer, phone, address, service, date, time, price, status, notes, oneTime, ...}`.
struct LBJob: Codable, Identifiable, Hashable, Sendable {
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
    private mutating func setText(_ key: String, _ value: String) { raw[key] = .string(value) }

    var id: String {
        get { text("id") }
        set { setText("id", newValue) }
    }
    var customer: String { get { text("customer") } set { setText("customer", newValue) } }
    var phone: String { get { text("phone") } set { setText("phone", newValue) } }
    var address: String { get { text("address") } set { setText("address", newValue) } }
    var service: String { get { text("service") } set { setText("service", newValue) } }
    /// "YYYY-MM-DD"
    var date: String { get { text("date") } set { setText("date", newValue) } }
    /// "HH:mm" (24 h), may be empty.
    var time: String { get { text("time") } set { setText("time", newValue) } }
    var priceText: String { get { text("price") } set { setText("price", newValue) } }
    var costText: String { get { text("cost") } set { setText("cost", newValue) } }
    var notes: String { get { text("notes") } set { setText("notes", newValue) } }
    /// scheduled | in-progress | completed | cancelled (empty reads as scheduled).
    var status: String {
        get { let s = text("status"); return s.isEmpty ? "scheduled" : s }
        set { setText("status", newValue) }
    }
    var oneTime: Bool {
        get { raw["oneTime"]?.lbTruthy ?? false }
        set { raw["oneTime"] = .bool(newValue) }
    }
    /// Minutes on site.
    var duration: Int {
        get { Int(raw["duration"]?.double ?? 0) }
        set { raw["duration"] = .int(newValue) }
    }
    /// Crew ids: raoul | braden | ryder.
    var assigned: [String] {
        get { (raw["assigned"]?.array ?? []).map(\.lbText).filter { !$0.isEmpty } }
        set { raw["assigned"] = .array(newValue.map { .string($0) }) }
    }

    var price: Double { LawnBrosLogic.amount(priceText) }
    var cost: Double { LawnBrosLogic.amount(costText) }
    var isActive: Bool { status != "cancelled" }
    var isOpen: Bool { status == "scheduled" || status == "in-progress" }

    /// A new scheduled job with the web admin's defaults.
    static func new(customer: String = "", phone: String = "", address: String = "", service: String = "Lawn Mowing",
                    date: String, time: String = "09:00", price: String = "", notes: String = "", assigned: [String]) -> LBJob {
        LBJob(raw: [
            "id": .string("job_\(Int(Date().timeIntervalSince1970 * 1000))"),
            "customer": .string(customer), "phone": .string(phone), "address": .string(address),
            "service": .string(service), "date": .string(date), "time": .string(time), "duration": .int(60),
            "price": .string(price), "notes": .string(notes), "status": .string("scheduled"),
            "assigned": .array(assigned.map { .string($0) }), "cost": .string(""), "oneTime": .bool(false),
        ])
    }
}

/// The whole admin state (`AdminData` row "state"). Every key is kept; only `jobs` is read here.
struct LBAdminData: Codable, Hashable, Sendable {
    var raw: [String: JSONValue]

    init(raw: [String: JSONValue] = [:]) { self.raw = raw }

    init(from decoder: Decoder) throws {
        raw = (try? decoder.singleValueContainer().decode([String: JSONValue].self)) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(raw)
    }

    var jobs: [LBJob] {
        get { (raw["jobs"]?.array ?? []).compactMap { v in if case .object(let o) = v { return LBJob(raw: o) } else { return nil } } }
        set { raw["jobs"] = .array(newValue.map { JSONValue.object($0.raw) }) }
    }

    /// The `jobs` value exactly as stored (for a save that only changes one job).
    var rawJobs: [JSONValue] { raw["jobs"]?.array ?? [] }
    var reviewsCount: Int { raw["reviews"]?.array.count ?? 0 }
}

/// A website quote request (Quotes tab), from `quotes_load`.
struct LBQuote: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var timestamp: String
    var name: String
    var phone: String
    var email: String
    var address: String
    var services: String
    var notes: String
    /// new | contacted | quoted | booked | dead
    var status: String
    var adminNotes: String

    init(json o: [String: JSONValue]) {
        func t(_ k: String) -> String { o[k]?.lbText ?? "" }
        id = t("id"); timestamp = t("timestamp"); name = t("name"); phone = t("phone"); email = t("email")
        address = t("address"); services = t("services"); notes = t("notes")
        status = t("status").isEmpty ? "new" : t("status"); adminNotes = t("adminNotes")
    }
}

/// A Nextdoor lead from the scraper (Leads tab), from `leads_load`.
struct LBNextdoorLead: Identifiable, Hashable, Codable, Sendable {
    var scraped: String
    var postDate: String
    var intent: String
    var services: String
    var author: String
    var location: String
    var content: String
    var authorUrl: String
    var postId: String
    var phone: String
    var area: String
    var source: String
    var postUrl: String
    var draft: String
    /// "" | replied | not_fit | booked
    var status: String
    var statusAt: String

    init(json o: [String: JSONValue]) {
        func t(_ k: String) -> String { o[k]?.lbText ?? "" }
        scraped = t("scraped"); postDate = t("postDate"); intent = t("intent"); services = t("services")
        author = t("author"); location = t("location"); content = t("content"); authorUrl = t("authorUrl")
        postId = t("postId"); phone = t("phone"); area = t("area"); source = t("source"); postUrl = t("postUrl")
        draft = t("draft"); status = t("status"); statusAt = t("statusAt")
    }

    /// Same key as the web admin: the post id, else author + post date.
    var key: String { postId.isEmpty ? author + "|" + postDate : postId }
    var id: String { key }
}

/// One `ScraperRuns` row (newest first).
struct LBScraperRun: Hashable, Codable, Sendable {
    var time: String
    var status: String
    var posts: Double
    var opened: Double
    var newLeads: Double
    var note: String

    init(json o: [String: JSONValue]) {
        time = o["time"]?.lbText ?? ""
        status = o["status"]?.lbText ?? ""
        posts = o["posts"]?.double ?? 0
        opened = o["opened"]?.double ?? 0
        newLeads = o["newLeads"]?.double ?? 0
        note = o["note"]?.lbText ?? ""
    }
}

/// A customer, computed from jobs (same grouping as app.js: phone digits, else lowercased name).
struct LBCustomer: Identifiable, Hashable, Sendable {
    var key: String
    var name: String
    var phone: String
    var address: String
    /// Newest first.
    var jobs: [LBJob]
    var services: [String]
    var spent: Double
    /// Last completed visit, "YYYY-MM-DD" or "".
    var last: String
    /// Next scheduled visit from today, or "".
    var next: String
    var visits: Int
    var oneTime: Bool
    var recurring: Bool
    /// Repeat customer, nothing booked, last visit 30+ days ago.
    var due: Bool
    var id: String { key }
}

/// One dated task from the season plan.
struct LBSeasonTask: Identifiable, Hashable, Sendable {
    var date: String
    var brand: String
    var title: String
    var detail: String
    /// The plan's own date when `date` comes from a linked reminder (nil otherwise). Keeps `key` stable.
    var planDate: String? = nil
    /// Same key as the web admin's `lb2_tasks_done` (plan date + title).
    var key: String { (planDate ?? date) + title }
    var id: String { key }
}

/// One line of a quote being built.
struct LBQuoteLine: Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var price: Double
    /// "" (one-time), "/visit", "/mo", "/wk"
    var per: String = ""
    /// "" or a unit like "bales" (shows a quantity field).
    var unit: String = ""
    var qty: Double = 1
    var total: Double { price * (qty == 0 ? 1 : qty) }
}

/// Who a quote is for.
struct LBQuoteCustomer: Hashable, Sendable {
    var name: String
    var phone: String
    var address: String
    var services: String = ""
    /// Set when the quote is for a website lead (its status becomes Quoted).
    var leadId: String? = nil
    /// Set when the quote is for a Nextdoor lead (its key): sending marks that lead Quoted instead of adding a new one.
    var nextdoorKey: String? = nil
}

/// The fixed lists the web admin uses.
enum LBConst {
    static let phone = "(205) 218-9881"
    static let reviewLink = "https://g.page/r/CYPuJMV8mZ1yEAI/review"

    struct Option: Identifiable, Hashable, Sendable { var id: String; var label: String }

    static let team: [Option] = [.init(id: "raoul", label: "Raoul"), .init(id: "braden", label: "Braden"), .init(id: "ryder", label: "Ryder")]
    static let services = ["Lawn Mowing", "Edging & Trimming", "Bush & Shrub Trimming", "Pine Straw & Mulch", "Leaf Removal",
                           "Pressure Washing", "Gutter Cleaning", "Window Cleaning", "Small Item Hauling", "Retaining Wall Cleaning",
                           "Trash Bin Cleaning", "Dog Waste Cleanup", "Other"]
    static let recurringServices = ["Lawn Mowing", "Edging & Trimming", "Trash Bin Cleaning", "Dog Waste Cleanup"]
    static let jobStatuses: [Option] = [.init(id: "scheduled", label: "Scheduled"), .init(id: "in-progress", label: "In progress"),
                                        .init(id: "completed", label: "Done"), .init(id: "cancelled", label: "Cancelled")]
    static let leadStatuses: [Option] = [.init(id: "new", label: "New"), .init(id: "contacted", label: "Contacted"),
                                         .init(id: "quoted", label: "Quoted"), .init(id: "booked", label: "Won"), .init(id: "dead", label: "Lost")]
    /// Nextdoor statuses written with `lead_status` ("" = open).
    static let nextdoorStatuses: [Option] = [.init(id: "", label: "Open"), .init(id: "replied", label: "Replied"),
                                             .init(id: "not_fit", label: "Not a fit"), .init(id: "booked", label: "Booked")]
    static let leadSources = ["Phone call", "Text", "Nextdoor", "Facebook", "Door hanger", "Yard sign", "Referral", "In person", "Other"]

    static func label(_ list: [Option], _ id: String) -> String { list.first { $0.id == id }?.label ?? list.first?.label ?? id }
    static func teamName(_ id: String) -> String { team.first { $0.id == id }?.label ?? id }

    struct Template: Hashable, Sendable { var label: String; var text: String }

    static let nextdoorTemplates: [Template] = [
        .init(label: "Intro", text: "Hi {first}, I saw your Nextdoor post about {svc}. I'm Raoul with Lawn Bros, local here in Hoover. Happy to give you a free quote. Text me anytime at \(phone)."),
        .init(label: "Free quote today", text: "Hi {first}! Raoul with Lawn Bros. I can get you a free quote for {svc} today. What's the address? Text me at \(phone)."),
        .init(label: "Follow-up", text: "Hi {first}, just following up on your {svc} post. Still need a hand? I'd be glad to help. Raoul, Lawn Bros \(phone)"),
    ]
    static let leadTemplates: [Template] = [
        .init(label: "Got your request", text: "Hi {first}, this is Raoul with Lawn Bros. Got your request for {svc}. When's a good time for me to swing by for a quick look? I can usually get you a price the same day."),
        .init(label: "Send the price", text: "Hi {first}, Raoul with Lawn Bros. For {svc} at your place it would be $___. Want me to get you on the schedule?"),
        .init(label: "Follow-up", text: "Hi {first}, Raoul with Lawn Bros following up on your {svc} quote. Want me to get you on the schedule this week?"),
    ]
    static let customerTemplates: [Template] = [
        .init(label: "Book again", text: "Hi {first}, Raoul with Lawn Bros. It's about time for your next {svc}. Want me to put you on the schedule?"),
        .init(label: "Ask for a review", text: "Hi {first}, thanks again for choosing Lawn Bros! If you have 30 seconds, a Google review helps a ton: \(reviewLink)"),
        .init(label: "Bin Bros offer", text: "Hi {first}, Raoul here. I just started Bin Bros, trash can cleaning in Hoover. As a Lawn Bros customer your first month is $20, then 10% off any plan. Want me to add you? binbros205.com"),
        .init(label: "Poo Crew offer", text: "Hi {first}, Raoul here. I started Poo Crew 205, weekly dog-waste yard cleanup. Lawn Bros customers get 15% off the first month. Interested? poocrew205.com"),
    ]
    static let jobTemplates: [Template] = [
        .init(label: "On my way", text: "Hi {first}, Raoul with Lawn Bros. On my way, see you in about 15 minutes!"),
        .init(label: "Running late", text: "Hi {first}, Raoul with Lawn Bros. Running about 20 minutes behind today, sorry about that. Still on for your {svc}."),
        .init(label: "Done + review", text: "Hi {first}, all done with your {svc}! Thanks for choosing Lawn Bros. If you have 30 seconds, a Google review helps a ton: \(reviewLink)"),
    ]

    /// The quote builder's catalogue (QCAT in app.js): name, price, per, unit.
    struct CatalogItem: Hashable, Sendable { var name: String; var price: Double; var per = ""; var unit = "" }
    struct CatalogGroup: Identifiable, Hashable, Sendable { var name: String; var items: [CatalogItem]; var id: String { name } }

    static let catalog: [CatalogGroup] = [
        .init(name: "Mowing", items: [
            .init(name: "Mowing, small lot (weekly)", price: 45, per: "/visit"), .init(name: "Mowing, ¼ acre (weekly)", price: 55, per: "/visit"),
            .init(name: "Mowing, ¼ acre (every other week)", price: 62, per: "/visit"), .init(name: "Mowing, ⅓ acre (weekly)", price: 65, per: "/visit"),
            .init(name: "Mowing, ½ acre (weekly)", price: 75, per: "/visit"), .init(name: "One-time mow, ¼ acre", price: 70),
            .init(name: "Overgrown first cut (add-on)", price: 25), .init(name: "Spring scalp", price: 95)]),
        .init(name: "Beds & shrubs", items: [
            .init(name: "Shrub trimming, front yard", price: 115), .init(name: "Shrubs, medium (each)", price: 20, unit: "shrubs"),
            .init(name: "Hedge row (per ft)", price: 3.5, unit: "ft"), .init(name: "Pine straw installed (per bale)", price: 12.5, unit: "bales"),
            .init(name: "Mulch installed (per cu yd)", price: 95, unit: "yd"), .init(name: "Weed the beds first", price: 60),
            .init(name: "Edge bed lines (per ft)", price: 1.5, unit: "ft")]),
        .init(name: "Cleanup & gutters", items: [
            .init(name: "Leaf cleanup, ¼ acre", price: 200), .init(name: "Leaf cleanup, ½ acre", price: 325),
            .init(name: "Gutters, 1 story", price: 125), .init(name: "Gutters, 2 story", price: 200),
            .init(name: "Hauling, 1–2 items", price: 75), .init(name: "Hauling, ½ trailer", price: 200),
            .init(name: "Yard labor (per hour)", price: 58, unit: "hrs")]),
        .init(name: "Washing & windows", items: [
            .init(name: "Double driveway wash", price: 155), .init(name: "Single driveway wash", price: 100),
            .init(name: "Sidewalk (add-on)", price: 50), .init(name: "Patio / porch wash", price: 115),
            .init(name: "House soft wash, 1 story", price: 225), .init(name: "House soft wash, 2 story", price: 325),
            .init(name: "Windows, ground floor (each)", price: 7, unit: "windows")]),
        .init(name: "Bin Bros & Poo Crew", items: [
            .init(name: "Bin cleaning, 1 bin", price: 25, per: "/mo"), .init(name: "Bin cleaning, 2 bins", price: 35, per: "/mo"),
            .init(name: "Bin cleaning, one-time (per bin)", price: 35, unit: "bins"), .init(name: "Poo Crew weekly, 1 dog", price: 20, per: "/wk"),
            .init(name: "Poo Crew weekly, 2 dogs", price: 28, per: "/wk"), .init(name: "Poo Crew one-time cleanup", price: 120)]),
    ]
}
