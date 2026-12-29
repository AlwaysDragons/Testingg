import Foundation

/// Pure Lawn Bros logic, ported from the web admin (app.js) so both compute the same numbers.
/// No network, no UI: unit-tested in LawnBrosTests.
enum LawnBrosLogic {
    // MARK: Text helpers

    /// "$1,200.50" → 1200.5; empty or unreadable → 0 (app.js `price()`).
    static func amount(_ s: String) -> Double {
        let kept = s.filter { $0.isNumber || $0 == "." }
        return Double(kept) ?? 0
    }

    /// Phone digits without a leading US 1.
    static func digits(_ p: String) -> String {
        let d = p.filter(\.isNumber)
        return d.count == 11 && d.hasPrefix("1") ? String(d.dropFirst()) : d
    }

    /// "(205) 218-9881" for 10 digits, else the input.
    static func formatPhone(_ p: String) -> String {
        let d = Array(digits(p))
        guard d.count == 10 else { return p }
        return "(\(String(d[0..<3]))) \(String(d[3..<6]))-\(String(d[6..<10]))"
    }

    static func firstName(_ n: String) -> String {
        n.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? "there"
    }

    static func shortAddress(_ a: String) -> String { a.split(separator: ",").first.map(String.init) ?? a }

    /// Fills {first} and {svc}.
    static func fill(_ template: String, first: String, service: String) -> String {
        template.replacingOccurrences(of: "{first}", with: first).replacingOccurrences(of: "{svc}", with: service)
    }

    static func money(_ n: Double) -> String {
        "$" + n.formatted(.number.precision(.fractionLength(0)).grouping(.automatic))
    }

    /// Quote amounts keep cents when there are any ("$12.50", "$200").
    static func quoteMoney(_ n: Double) -> String {
        let r = (n * 100).rounded() / 100
        return r.truncatingRemainder(dividingBy: 1) == 0 ? money(r) : "$" + String(format: "%.2f", r)
    }

    /// A job's price field from a quote total, keeping cents ("42.50", "200"), never rounded to whole dollars.
    static func priceField(_ n: Double) -> String {
        let r = (max(0, n) * 100).rounded() / 100
        return r.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(r)) : String(format: "%.2f", r)
    }

    // MARK: Days ("YYYY-MM-DD", compared as strings like app.js)

    static func day(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(fromDay s: String, calendar: Calendar = .current) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    static func addDays(_ s: String, _ n: Int, calendar: Calendar = .current) -> String {
        guard let d = date(fromDay: s, calendar: calendar), let m = calendar.date(byAdding: .day, value: n, to: d) else { return s }
        return day(m, calendar: calendar)
    }

    /// "Today", "Tomorrow", "Yesterday", else "Wed, Dec 24".
    static func dayLabel(_ s: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        let t = day(now, calendar: calendar)
        if s == t { return "Today" }
        if s == addDays(t, 1, calendar: calendar) { return "Tomorrow" }
        if s == addDays(t, -1, calendar: calendar) { return "Yesterday" }
        guard let d = date(fromDay: s, calendar: calendar) else { return s }
        return d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// "14:30" → "2:30 PM"; empty → "".
    static func timeLabel(_ t: String) -> String {
        let p = t.split(separator: ":")
        guard let h = p.first.flatMap({ Int($0) }), (0..<24).contains(h) else { return t }
        let m = p.count > 1 ? (Int(p[1]) ?? 0) : 0
        let hour12 = h % 12 == 0 ? 12 : h % 12
        return m == 0 ? "\(hour12) \(h < 12 ? "AM" : "PM")" : String(format: "%d:%02d %@", hour12, m, h < 12 ? "AM" : "PM")
    }

    /// A job's start as a Date (date + time; date only → nil time).
    static func start(of j: LBJob, calendar: Calendar = .current) -> Date? {
        guard let d = date(fromDay: j.date, calendar: calendar) else { return nil }
        let p = j.time.split(separator: ":").compactMap { Int($0) }
        guard p.count >= 1 else { return nil }
        return calendar.date(bySettingHour: p[0], minute: p.count > 1 ? p[1] : 0, second: 0, of: d)
    }

    // MARK: Timestamps from the sheet

    /// Parses the sheet's timestamps: ISO 8601, "2026-11-20 14:05(:00)", and Apps Script's
    /// `String(date)` form "Fri Nov 21 2026 09:12:33 GMT-0600 (Central Standard Time)".
    static func parseTime(_ v: String) -> Date? {
        let s = v.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }
        var cleaned = s
        if let paren = cleaned.range(of: " (") { cleaned = String(cleaned[..<paren.lowerBound]) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE MMM dd yyyy HH:mm:ss 'GMT'Z", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"] {
            f.dateFormat = format
            if let d = f.date(from: cleaned) { return d }
        }
        return nil
    }

    /// "5m ago", "3h ago", "2d ago", else "Nov 20".
    static func ago(_ v: String, now: Date = Date()) -> String {
        guard let t = parseTime(v) else { return "" }
        let s = now.timeIntervalSince(t)
        if s < 3600 { return "\(max(1, Int((s / 60).rounded())))m ago" }
        if s < 86_400 { return "\(Int((s / 3600).rounded()))h ago" }
        if s < 86_400 * 7 { return "\(Int((s / 86_400).rounded()))d ago" }
        return t.formatted(.dateTime.month(.abbreviated).day())
    }

    // MARK: Jobs

    static func byTime(_ a: LBJob, _ b: LBJob) -> Bool { (a.date + a.time) < (b.date + b.time) }

    static func jobs(on day: String, _ jobs: [LBJob]) -> [LBJob] {
        jobs.filter { $0.isActive && $0.date == day }.sorted(by: byTime)
    }

    /// The Jobs list for a view: upcoming (open from today, plus everything today), past (newest 60), all.
    static func jobList(_ jobs: [LBJob], view: String, today: String) -> [LBJob] {
        switch view {
        case "past": return Array(jobs.filter { $0.date < today }.sorted(by: byTime).reversed().prefix(60))
        case "all": return Array(jobs.sorted(by: byTime).reversed())
        default: return jobs.filter { ($0.date >= today && $0.isOpen) || $0.date == today }.sorted(by: byTime)
        }
    }

    static func overdueOpen(_ jobs: [LBJob], today: String) -> [LBJob] { jobs.filter { $0.date < today && $0.isOpen } }

    /// Best service for free text ("pine straw please" → "Pine Straw & Mulch").
    static func matchService(_ s: String) -> String {
        let l = s.lowercased()
        for svc in LBConst.services {
            if let w = svc.lowercased().split(separator: " ").first, l.contains(w) { return svc }
        }
        if l.contains("straw") || l.contains("mulch") { return "Pine Straw & Mulch" }
        if l.contains("leaf") || l.contains("leaves") { return "Leaf Removal" }
        if l.contains("bush") || l.contains("shrub") || l.contains("hedge") { return "Bush & Shrub Trimming" }
        if l.contains("wash") { return "Pressure Washing" }
        return "Lawn Mowing"
    }

    /// Visits after `base`, every `every` days, same time, price and crew (Repeat…).
    static func repeats(of base: LBJob, every: Int, count: Int, stamp: Int = Int(Date().timeIntervalSince1970 * 1000)) -> [LBJob] {
        (1...max(1, count)).map { k -> LBJob in
            var j = base
            j.id = "job_\(stamp + k)"
            j.date = addDays(base.date, every * k)
            j.status = "scheduled"
            return j
        }
    }

    // MARK: Customers and the Rebook list

    static func customerKey(name: String, phone: String) -> String {
        let d = digits(phone)
        return d.isEmpty ? name.trimmingCharacters(in: .whitespaces).lowercased() : d
    }

    static func customers(_ jobs: [LBJob], today: String) -> [LBCustomer] {
        var map: [String: LBCustomer] = [:]
        var order: [String] = []
        for j in jobs {
            let k = customerKey(name: j.customer, phone: j.phone)
            guard !k.isEmpty else { continue }
            if map[k] == nil {
                order.append(k)
                map[k] = LBCustomer(key: k, name: j.customer, phone: j.phone, address: j.address, jobs: [], services: [], spent: 0,
                                    last: "", next: "", visits: 0, oneTime: false, recurring: false, due: false)
            }
            guard var c = map[k] else { continue }
            if c.name.isEmpty { c.name = j.customer }
            if c.address.isEmpty { c.address = j.address }
            if c.phone.isEmpty { c.phone = j.phone }
            c.jobs.append(j)
            if !j.service.isEmpty, !c.services.contains(j.service) { c.services.append(j.service) }
            if j.status == "completed" {
                c.spent += j.price
                if j.date > c.last { c.last = j.date }
            }
            if j.isOpen, j.date >= today, c.next.isEmpty || j.date < c.next { c.next = j.date }
            map[k] = c
        }
        return order.compactMap { k -> LBCustomer? in
            guard var c = map[k] else { return nil }
            c.jobs.sort(by: byTime)
            c.jobs.reverse()
            let done = c.jobs.filter { $0.status == "completed" }
            c.visits = done.count
            c.oneTime = done.first?.oneTime ?? false   // the latest finished job decides
            c.recurring = done.contains { LBConst.recurringServices.contains($0.service) } || done.count >= 2
            c.due = c.next.isEmpty && !c.last.isEmpty && c.last < addDays(today, -30) && c.recurring && !c.oneTime
            return c
        }
    }

    /// Repeat customers to rebook: everyone with a finished job who isn't marked one-time.
    /// Due ones (nothing booked, last visit 30+ days ago) first, then oldest last visit first.
    static func rebookList(_ customers: [LBCustomer]) -> [LBCustomer] {
        customers.filter { !$0.oneTime && !$0.last.isEmpty }.sorted { a, b in
            if a.due != b.due { return a.due }
            return a.last < b.last
        }
    }

    // MARK: Money (profit by season = calendar year, like app.js `yearStats`)

    struct Month: Hashable, Sendable { var earned = 0.0; var booked = 0.0; var minutes = 0.0; var jobs = 0 }
    struct Season: Hashable, Sendable {
        var year: String
        var earned = 0.0, booked = 0.0, costs = 0.0, minutes = 0.0
        var done = 0, ahead = 0
        var months = Array(repeating: Month(), count: 12)
        /// Earned per service, highest first.
        var byService: [(String, Double)] = []
        /// Top customers: name, total, jobs.
        var topCustomers: [(String, Double, Int)] = []
        var hours: Double { minutes / 60 }
        var profit: Double { earned - costs }
        var perHour: Double { hours > 0 ? earned / hours : 0 }
        var average: Double { done > 0 ? earned / Double(done) : 0 }

        static func == (a: Season, b: Season) -> Bool { a.year == b.year && a.earned == b.earned && a.booked == b.booked && a.costs == b.costs && a.done == b.done }
        func hash(into h: inout Hasher) { h.combine(year); h.combine(earned); h.combine(done) }
    }

    static func season(_ year: String, jobs: [LBJob], today: String) -> Season {
        var o = Season(year: year)
        var svc: [String: Double] = [:]
        var cust: [String: (String, Double, Int)] = [:]
        for j in jobs where j.date.prefix(4) == year && j.status != "cancelled" {
            let m = max(0, min(11, (Int(j.date.dropFirst(5).prefix(2)) ?? 1) - 1))
            let p = j.price
            if j.status == "completed" {
                o.earned += p; o.costs += j.cost; o.minutes += Double(j.duration); o.done += 1
                o.months[m].earned += p; o.months[m].minutes += Double(j.duration); o.months[m].jobs += 1
                svc[j.service.isEmpty ? "Other" : j.service, default: 0] += p
                let k = customerKey(name: j.customer, phone: j.phone)
                if !k.isEmpty {
                    var c = cust[k] ?? (j.customer, 0, 0)
                    c.1 += p; c.2 += 1
                    cust[k] = c
                }
            } else if j.date >= today {
                o.booked += p; o.ahead += 1; o.months[m].booked += p
            }
        }
        o.byService = svc.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
        o.topCustomers = Array(cust.values.sorted { $0.1 > $1.1 }.prefix(6))
        return o
    }

    /// Years that have jobs, plus this year and next season.
    static func seasons(_ jobs: [LBJob], now: Date = Date(), calendar: Calendar = .current) -> [String] {
        var ys = Set(jobs.map { String($0.date.prefix(4)) }.filter { $0.count == 4 && Int($0) != nil })
        let y = calendar.component(.year, from: now)
        ys.insert(String(y)); ys.insert(String(y + 1))
        return ys.sorted()
    }

    // MARK: Nextdoor leads

    static let doneStatuses = ["replied": "Replied", "not_fit": "Not a fit", "booked": "Booked"]

    static func isHandled(_ l: LBNextdoorLead, localDone: Set<String>) -> Bool {
        localDone.contains(l.key) || doneStatuses[l.status] != nil
    }

    /// Open leads from the last 21 days (or undated), like app.js `ndOpen`.
    static func openLeads(_ leads: [LBNextdoorLead], localDone: Set<String>, now: Date = Date()) -> [LBNextdoorLead] {
        let cut = now.addingTimeInterval(-21 * 86_400)
        return leads.filter { l in
            guard !isHandled(l, localDone: localDone) else { return false }
            guard let t = parseTime(l.postDate) ?? parseTime(l.scraped) else { return true }
            return t > cut
        }
    }

    /// Hours since the scraper found the lead (nil when the time can't be read).
    static func hoursWaiting(_ l: LBNextdoorLead, now: Date = Date()) -> Double? {
        guard let t = parseTime(l.scraped) ?? parseTime(l.postDate) else { return nil }
        return now.timeIntervalSince(t) / 3600
    }

    /// Unreplied for 20+ hours (the reminder threshold).
    static func needsNudge(_ l: LBNextdoorLead, localDone: Set<String>, now: Date = Date()) -> Bool {
        guard !isHandled(l, localDone: localDone), let h = hoursWaiting(l, now: now) else { return false }
        return h >= 20 && h < 21 * 24
    }

    /// When the 20-hour reminder for an open lead is due (nil if unknown time).
    static func nudgeTime(_ l: LBNextdoorLead) -> Date? {
        (parseTime(l.scraped) ?? parseTime(l.postDate))?.addingTimeInterval(20 * 3600)
    }

    /// "New", "Waiting 5h", "Waiting 2d", or the done status.
    static func leadTag(_ l: LBNextdoorLead, localDone: Set<String>, now: Date = Date()) -> String {
        if let s = doneStatuses[l.status] { return s }
        if localDone.contains(l.key) { return "Handled" }
        let h = hoursWaiting(l, now: now) ?? 0
        return h >= 2 ? "Waiting " + (h >= 48 ? "\(Int((h / 24).rounded()))d" : "\(Int(h.rounded()))h") : "New"
    }

    /// The post to open: its URL, else built from the post id, else the author.
    static func postURL(_ l: LBNextdoorLead) -> URL? {
        if !l.postUrl.isEmpty { return URL(string: l.postUrl) }
        if !l.postId.isEmpty, l.postId.allSatisfy(\.isNumber) { return URL(string: "https://nextdoor.com/news_feed/?post=" + l.postId) }
        if l.postId.hasPrefix("s_") { return URL(string: "https://nextdoor.com/p/" + encode(String(l.postId.dropFirst(2)))) }
        return l.authorUrl.isEmpty ? nil : URL(string: l.authorUrl)
    }

    private static let lines: [String: String] = [
        "Leaf Cleanup": "We do leaf cleanups: blow, rake and haul it all off so the yard looks clean again.",
        "Lawn Mowing": "We mow weekly or every other week, with edging and blowing every visit.",
        "Pressure Washing": "We pressure wash driveways, walkways, patios and houses.",
        "Gutter Cleaning": "We clean out gutters and make sure the downspouts are flowing.",
        "Window Cleaning": "We do window cleaning and can take care of yours.",
        "Pine Straw & Mulch": "We put down fresh pine straw and mulch, and clean up the beds first.",
        "Bush & Shrub Trimming": "We trim and shape hedges and shrubs.",
        "Small Item Hauling": "We haul off junk, yard debris and small loads.",
        "Yard Work": "We handle general yard work and cleanups.",
        "Edging & Trimming": "We do crisp edging and trimming.",
        "Trash Bin Cleaning": "Our sister company Bin Bros cleans and sanitizes trash bins.",
        "Dog Waste Cleanup": "Our Poo Crew 205 does dog-waste yard cleanup, weekly or one-time.",
        "Retaining Wall": "We build small retaining walls.",
    ]
    private static let short: [String: String] = [
        "Leaf Cleanup": "leaf cleanup", "Lawn Mowing": "mowing", "Pressure Washing": "pressure washing", "Gutter Cleaning": "gutter cleaning",
        "Window Cleaning": "window cleaning", "Pine Straw & Mulch": "pine straw and mulch", "Bush & Shrub Trimming": "shrub trimming",
        "Small Item Hauling": "hauling", "Yard Work": "yard work", "Edging & Trimming": "edging", "Trash Bin Cleaning": "trash bin cleaning",
        "Dog Waste Cleanup": "dog-waste cleanup", "Retaining Wall": "retaining walls",
    ]
    private static let asks: [String: String] = [
        "Window Cleaning": "Is it a one or two story house, and about how many windows?",
        "Gutter Cleaning": "Is it a one or two story house? Send me the address and I'll take a look.",
        "Pressure Washing": "Could you send the address and a quick photo of what needs washing?",
    ]

    private static func has(_ text: String, _ words: [String]) -> Bool {
        words.contains { w in text.range(of: "\\b" + w + "\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// The reply draft: the scraper's own when it wrote one, else the same wording app.js builds.
    static func draft(for l: LBNextdoorLead, now: Date = Date()) -> String {
        if !l.draft.isEmpty { return l.draft }
        let svcs = l.services.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { lines[$0] != nil }
        let t = l.content.lowercased()
        let line: String
        if svcs.count >= 2 {
            let n = svcs.prefix(3).compactMap { short[$0] }
            line = "We can help with " + n.dropLast().joined(separator: ", ") + " and " + (n.last ?? "") + "."
        } else if let s = svcs.first {
            line = lines[s] ?? ""
        } else {
            line = "We do lawn care and exterior cleaning all around Hoover."
        }
        let posted = parseTime(l.postDate) ?? parseTime(l.scraped) ?? now
        let fresh = now.timeIntervalSince(posted) < 2 * 86_400
        var when = ""
        if fresh {
            if has(t, ["today", "asap", "this afternoon", "right away", "urgent"]) { when = "today" }
            else if has(t, ["tomorrow"]) { when = "tomorrow" }
            else if has(t, ["this week", "this weekend"]) { when = "this week" }
            else if has(t, ["thanksgiving", "christmas", "holiday", "holidays"]) { when = "before the holidays" }
        }
        let priceQ = has(t, ["how much", "price", "cost", "rate", "rates", "quote", "estimate", "charge"])
        var nm = String(l.author.filter { $0.isLetter || $0 == "'" || $0 == " " || $0 == "-" }).trimmingCharacters(in: .whitespaces)
            .split(separator: " ").first.map(String.init) ?? ""
        nm = nm.isEmpty || ["unknown", "neighbor"].contains(nm.lowercased()) ? "there" : nm.prefix(1).uppercased() + nm.dropFirst()
        return "Hey \(nm)! I'm Raoul, I run Lawn Bros here in Hoover. " + line +
            (when.isEmpty ? "" : " Let me know your timing and I'll do my best to fit you in \(when).") +
            (priceQ ? " Happy to give you a free quote, no obligation." : "") + " " +
            (svcs.first.flatMap { asks[$0] } ?? "Could you send me your address and a quick photo of the area?") +
            " I'll get you " + (priceQ ? "a price" : "a free quote") + " quickly. You can also text me at \(LBConst.phone)."
    }

    // MARK: Scraper health (ScraperRuns, newest first)

    struct ScraperHealth: Hashable, Sendable {
        /// ok | warn | bad | wait
        var level: String
        var title: String
        var message: String
        var lastChecked: String?
    }

    static func scraperHealth(_ runs: [LBScraperRun], now: Date = Date()) -> ScraperHealth {
        guard let last = runs.first else {
            return .init(level: "wait", title: "Waiting for the first check-in", message: "The scraper reports here after its next run (every 30 min while your PC is on).")
        }
        let mins = parseTime(last.time).map { now.timeIntervalSince($0) / 60 } ?? 9999
        let checked = ago(last.time, now: now)
        let why = ["signed_out": "The scraper account got signed out of Nextdoor. On the PC, open the scraper's Chrome profile and sign back in.",
                   "crash": "Last run crashed: \(last.note.isEmpty ? "unknown error" : last.note). It will retry in 30 min.",
                   "timeout": "Last run hung and was stopped. It will retry in 30 min.",
                   "no_posts": "Nextdoor loaded but no posts were read. The page layout may have changed."]
        if mins > 95 {
            let span = mins > 2880 ? "\(Int((mins / 1440).rounded())) days" : "\(Int((mins / 60).rounded())) hours"
            return .init(level: "bad", title: "Not running", message: "No check-in for \(span). Is the PC asleep, off, or offline?", lastChecked: checked)
        }
        if let msg = why[last.status] {
            let warn = last.status == "crash" || last.status == "timeout"
            return .init(level: warn ? "warn" : "bad", title: last.status == "signed_out" ? "Signed out" : "Needs a look", message: msg, lastChecked: checked)
        }
        if mins > 65 { return .init(level: "warn", title: "Running late", message: "Last check was \(Int(mins.rounded())) min ago.", lastChecked: checked) }
        return .init(level: "ok", title: "Running", message: last.note, lastChecked: checked)
    }

    // MARK: Season plan

    /// This week's plan (app.js `planCard`): due within 7 days, plus up to 21 days back while not done.
    static func seasonThisWeek(_ tasks: [LBSeasonTask], done: Set<String>, today: String) -> [LBSeasonTask] {
        let end = addDays(today, 7), from = addDays(today, -21)
        return tasks.filter { x in
            x.date <= end && (x.date >= from || !done.contains(x.key)) && x.date >= "2026-11-01" && !(done.contains(x.key) && x.date < today)
        }
    }

    /// Open season tasks due today or earlier (within 21 days): the ones for the to-do list.
    static func seasonDue(_ tasks: [LBSeasonTask], done: Set<String>, today: String) -> [LBSeasonTask] {
        let from = addDays(today, -21)
        return tasks.filter { $0.date <= today && $0.date >= from && !done.contains($0.key) }
    }

    // MARK: Quote builder

    /// Lines picked from the services the customer asked for (app.js `qbAutoAdd`).
    static func autoLines(for services: String) -> [LBQuoteLine] {
        let s = services.lowercased()
        var out: [LBQuoteLine] = []
        func add(_ g: Int, _ i: Int, qty: Double = 1) {
            let it = LBConst.catalog[g].items[i]
            out.append(LBQuoteLine(name: it.name, price: it.price, per: it.per, unit: it.unit, qty: qty))
        }
        if s.contains("mow") { add(0, 1) }
        if s.contains("straw") || s.contains("mulch") { add(1, 3, qty: 20) }
        if s.contains("shrub") || s.contains("bush") || s.contains("hedge") { add(1, 0) }
        if s.contains("leaf") || s.contains("leaves") { add(2, 0) }
        if s.contains("gutter") { add(2, 2) }
        if s.contains("wash") || s.contains("driveway") { add(3, 0) }
        if s.contains("window") { add(3, 6, qty: 15) }
        if s.contains("haul") || s.contains("junk") { add(2, 4) }
        if s.contains("bin") { add(4, 0) }
        if s.contains("dog") || s.contains("poo") || s.contains("pet") { add(4, 3) }
        return out
    }

    /// One-time total and recurring totals by period ("/visit": 55).
    static func quoteTotals(_ lines: [LBQuoteLine]) -> (once: Double, recurring: [(String, Double)]) {
        var once = 0.0
        var rec: [(String, Double)] = []
        for l in lines {
            if l.per.isEmpty { once += l.total; continue }
            if let i = rec.firstIndex(where: { $0.0 == l.per }) { rec[i].1 += l.total } else { rec.append((l.per, l.total)) }
        }
        return (once, rec)
    }

    static func quoteTotalText(_ lines: [LBQuoteLine]) -> String {
        let t = quoteTotals(lines)
        var parts: [String] = []
        if t.once > 0 { parts.append(quoteMoney(t.once)) }
        parts += t.recurring.map { quoteMoney($0.1) + $0.0 }
        return parts.isEmpty ? "$0" : parts.joined(separator: " + ")
    }

    /// The text message (app.js `qMessage`). Nothing is sent from here.
    /// `date`: offer a visit ("I can come out Sat, Jan 9 at 10 AM."); `withTime` adds the time of day.
    static func quoteMessage(_ c: LBQuoteCustomer, lines: [LBQuoteLine], date: Date? = nil, withTime: Bool = false, calendar: Calendar = .current) -> String {
        let t = quoteTotals(lines)
        let rows = lines.map { l -> String in
            let name = l.name.replacingOccurrences(of: "\\s*\\((each|per [^)]*|add-on)\\)", with: "", options: [.regularExpression, .caseInsensitive])
            let qty = !l.unit.isEmpty && l.qty > 1 ? " × \(l.qty.formatted()) \(l.unit)" : ""
            return "• " + name + qty + ": " + quoteMoney(l.total) + l.per
        }
        var tot: [String] = []
        if t.once > 0 { tot.append(quoteMoney(t.once) + (t.recurring.isEmpty ? "" : " one-time")) }
        tot += t.recurring.map { quoteMoney($0.1) + $0.0 }
        return "Hi \(firstName(c.name)), it's Raoul with Lawn Bros. Here's your quote" + (c.address.isEmpty ? "" : " for " + shortAddress(c.address)) + ":\n" +
            rows.joined(separator: "\n") + (rows.count > 1 && !tot.isEmpty ? "\nTotal: " + tot.joined(separator: " + ") : "") +
            (date.map { "\n\nI can come out " + visitText($0, withTime: withTime, calendar: calendar) + ". Does that work? Just reply here." }
                ?? "\n\nWant me to get you on the schedule? Just reply here.") +
            " – Raoul, Lawn Bros \(LBConst.phone)"
    }

    /// "Sat, Jan 9" or "Sat, Jan 9 at 10 AM" / "at 10:30 AM".
    static func visitText(_ d: Date, withTime: Bool, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "EEE, MMM d"
        var text = f.string(from: d)
        if withTime {
            f.dateFormat = calendar.component(.minute, from: d) == 0 ? "h a" : "h:mm a"
            text += " at " + f.string(from: d)
        }
        return text
    }

    /// The note saved on the lead after texting a quote.
    static func quoteNote(_ lines: [LBQuoteLine], now: Date = Date()) -> String {
        "Quoted \(quoteTotalText(lines)) on \(now.formatted(.dateTime.month(.abbreviated).day())): " +
            lines.map { $0.name + ($0.unit.isEmpty ? "" : " ×\($0.qty.formatted())") + " " + quoteMoney($0.price) }.joined(separator: "; ")
    }

    // MARK: Links (open apps; nothing is sent automatically)

    static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.!~*'()")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func telURL(_ phone: String) -> URL? { URL(string: "tel:" + digits(phone)) }

    /// Opens Messages with the text filled in; you press send.
    static func smsURL(_ phone: String, body: String? = nil) -> URL? {
        URL(string: "sms:" + digits(phone) + (body.map { "&body=" + encode($0) } ?? ""))
    }

    private static func fullAddress(_ a: String) -> String {
        let t = a.trimmingCharacters(in: .whitespaces)
        return t.range(of: "\\b(AL|Alabama)\\b|\\b\\d{5}\\b", options: [.regularExpression, .caseInsensitive]) != nil ? t : t + ", AL"
    }

    static func mapURL(_ a: String) -> URL? { URL(string: "https://maps.apple.com/?address=" + encode(fullAddress(a)) + "&sll=33.3762,-86.8113") }
    static func directionsURL(_ a: String) -> URL? { URL(string: "https://maps.apple.com/?daddr=" + encode(fullAddress(a)) + "&dirflg=d&sll=33.3762,-86.8113") }

    // MARK: Search

    struct SearchHit: Identifiable, Hashable, Sendable {
        /// job | customer | lead | quote
        var kind: String
        var id: String
        var title: String
        var subtitle: String
    }

    /// Jobs, customers and leads whose text contains every word of the query.
    static func search(_ q: String, jobs: [LBJob], customers: [LBCustomer], leads: [LBNextdoorLead], quotes: [LBQuote], limit: Int = 5) -> [SearchHit] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        func match(_ parts: [String]) -> Bool { let hay = parts.joined(separator: " ").lowercased(); return words.allSatisfy { hay.contains($0) } }
        var out: [SearchHit] = []
        out += jobs.sorted(by: byTime).reversed().filter { match([$0.customer, $0.address, $0.service, $0.notes, $0.phone]) }.prefix(limit)
            .map { SearchHit(kind: "job", id: $0.id, title: $0.customer.isEmpty ? "Job" : $0.customer, subtitle: [$0.service, dayLabel($0.date)].filter { !$0.isEmpty }.joined(separator: " · ")) }
        out += customers.filter { match([$0.name, $0.address, $0.phone] + $0.services) }.prefix(limit)
            .map { SearchHit(kind: "customer", id: $0.key, title: $0.name.isEmpty ? formatPhone($0.phone) : $0.name, subtitle: $0.services.prefix(2).joined(separator: ", ")) }
        out += leads.filter { match([$0.author, $0.location, $0.services, $0.content]) }.prefix(limit)
            .map { SearchHit(kind: "lead", id: $0.key, title: $0.author.isEmpty ? "Neighbor" : $0.author, subtitle: ["Nextdoor", $0.services].filter { !$0.isEmpty }.joined(separator: " · ")) }
        out += quotes.filter { match([$0.name, $0.address, $0.services, $0.notes, $0.phone]) }.prefix(limit)
            .map { SearchHit(kind: "quote", id: $0.id, title: $0.name.isEmpty ? "Website lead" : $0.name, subtitle: ["Website", $0.services].filter { !$0.isEmpty }.joined(separator: " · ")) }
        return out
    }
}
