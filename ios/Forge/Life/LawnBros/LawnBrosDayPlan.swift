import Foundation

/// Lawn Bros → Today: which job is up next, how the day is going, and the words for a job's time
/// ("In 25 min", "15 min late"). Pure rules, so they are tested without the app.
enum LBDayPlan {
    struct Progress: Equatable, Sendable {
        var done: Int
        var total: Int
        var earned: Double
        var expected: Double
        var fraction: Double { total == 0 ? 0 : min(1, Double(done) / Double(total)) }
        var isFinished: Bool { total > 0 && done >= total }
    }

    /// Minutes past midnight for "HH:mm" / "H:mm" / "9"; nil when empty or unreadable.
    static func minutes(_ time: String) -> Int? {
        let p = time.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard let h = p.first.flatMap({ Int($0) }), (0..<24).contains(h) else { return nil }
        let m = p.count > 1 ? (Int(p[1].prefix(2)) ?? 0) : 0
        return h * 60 + min(59, max(0, m))
    }

    /// Day, then timed jobs by clock time (so "9:00" comes before "10:00"), then untimed jobs.
    static func order(_ a: LBJob, _ b: LBJob) -> Bool {
        if a.date != b.date { return a.date < b.date }
        switch (minutes(a.time), minutes(b.time)) {
        case let (x?, y?): return x != y ? x < y : a.customer < b.customer
        case (.some, nil): return true
        case (nil, .some): return false
        default: return a.customer < b.customer
        }
    }

    /// Today's jobs (cancelled left out): how many are done and what they bring in.
    static func progress(_ jobs: [LBJob], today: String) -> Progress {
        let list = jobs.filter { $0.isActive && $0.date == today }
        let done = list.filter { $0.status == "completed" }
        return Progress(done: done.count, total: list.count,
                        earned: done.reduce(0) { $0 + $1.price },
                        expected: list.reduce(0) { $0 + $1.price })
    }

    /// The job for the "Up next" card: one already in progress, else the earliest open job today.
    static func upNext(_ jobs: [LBJob], today: String) -> LBJob? {
        let open = jobs.filter { $0.date == today && $0.isOpen }
        if let going = open.filter({ $0.status == "in-progress" }).sorted(by: order).first { return going }
        return open.sorted(by: order).first
    }

    /// The first open job after today (the card's "Next: Fri 9 AM · Smith" once today is clear).
    static func nextDayJob(_ jobs: [LBJob], after today: String) -> LBJob? {
        jobs.filter { $0.isOpen && $0.date > today }.sorted(by: order).first
    }

    /// Open jobs today after `job`, in order (the card's "then Smith at 11 AM").
    static func after(_ job: LBJob, in jobs: [LBJob], today: String) -> [LBJob] {
        jobs.filter { $0.date == today && $0.isOpen && $0.id != job.id && $0.status != "in-progress" }
            .sorted(by: order)
            .filter { !order($0, job) }
    }

    /// Minutes from `now` to the job's start (negative once it has passed); nil without a time.
    static func minutesUntil(_ j: LBJob, now: Date, calendar: Calendar = .current) -> Int? {
        guard minutes(j.time) != nil, let start = LawnBrosLogic.start(of: j, calendar: calendar) else { return nil }
        return Int((start.timeIntervalSince(now) / 60).rounded(.down))
    }

    /// An open job whose start was more than 10 minutes ago and that isn't under way yet.
    static func isLate(_ j: LBJob, now: Date, calendar: Calendar = .current) -> Bool {
        guard j.status == "scheduled", let m = minutesUntil(j, now: now, calendar: calendar) else { return false }
        return m < -10
    }

    /// "25 min", "1 h", "1 h 5 min".
    static func durationText(_ minutes: Int) -> String {
        let m = max(0, minutes)
        if m < 60 { return "\(m) min" }
        let h = m / 60, r = m % 60
        return r == 0 ? "\(h) h" : "\(h) h \(r) min"
    }

    /// The card's time line: "In progress", "Now", "In 25 min", "At 2 PM", "15 min late", "Any time today".
    static func whenText(_ j: LBJob, now: Date, calendar: Calendar = .current) -> String {
        if j.status == "in-progress" { return "In progress" }
        guard let m = minutesUntil(j, now: now, calendar: calendar) else { return "Any time today" }
        if m > 180 { return "At " + LawnBrosLogic.timeLabel(j.time) }
        if m >= 1 { return "In " + durationText(m) }
        if m >= -10 { return "Now" }
        return durationText(-m) + " late"
    }

    /// The quick text the card offers: "Running late" once the job is late, else "On my way".
    static func arrivalTemplate(_ j: LBJob, now: Date, templates: [LBConst.Template] = LBConst.jobTemplates,
                                calendar: Calendar = .current) -> LBConst.Template? {
        let label = isLate(j, now: now, calendar: calendar) ? "Running late" : "On my way"
        return templates.first { $0.label == label } ?? templates.first
    }

    /// "2 of 5 done · $120 of $300"; "All 3 done · $180"; "" with no jobs.
    static func progressText(_ p: Progress) -> String {
        guard p.total > 0 else { return "" }
        let money: String
        if p.expected <= 0 { money = "" }
        else if p.isFinished { money = " · " + LawnBrosLogic.money(p.earned) }
        else { money = " · " + LawnBrosLogic.money(p.earned) + " of " + LawnBrosLogic.money(p.expected) }
        let count = p.isFinished ? (p.total == 1 ? "Done" : "All \(p.total) done") : "\(p.done) of \(p.total) done"
        return count + money
    }

    /// "Fri 9 AM · Smith" (day, time when set, customer).
    static func shortWhen(_ j: LBJob, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = LawnBrosLogic.timeLabel(j.time)
        return LawnBrosLogic.dayLabel(j.date, now: now, calendar: calendar) + (time.isEmpty ? "" : " " + time)
            + " · " + (j.customer.isEmpty ? "job" : j.customer)
    }
}

/// New job: typing a name you've worked for before offers that customer, and one tap fills in their
/// phone, address, usual service and last price (only fields still empty, never over what you typed).
enum LBCustomerFill {
    struct Fill: Equatable, Sendable {
        var phone: String
        var address: String
        var service: String
        var price: String
    }

    /// Up to `limit` known customers for what's typed: a name word starting with it, or 3+ phone digits.
    /// Most recent visit first. Nothing until 2 letters are typed.
    static func suggestions(_ typed: String, customers: [LBCustomer], limit: Int = 3) -> [LBCustomer] {
        let q = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 2 else { return [] }
        let qd = q.filter(\.isNumber)
        let hits = customers.filter { c in
            let name = c.name.lowercased()
            if name == q { return true }
            let words = name.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
            if name.hasPrefix(q) || words.contains(where: { $0.hasPrefix(q) }) { return true }
            return qd.count >= 3 && qd.count == q.count && LawnBrosLogic.digits(c.phone).contains(qd)
        }
        return Array(hits.sorted { a, b in
            let la = a.jobs.first?.date ?? "", lb = b.jobs.first?.date ?? ""
            return la != lb ? la > lb : a.name < b.name
        }.prefix(limit))
    }

    /// What one tap fills: their phone and address, the service of their latest job and the price of
    /// their latest finished job for that service (else their latest job's price).
    static func fill(from c: LBCustomer) -> Fill {
        let latest = c.jobs.first { $0.isActive } ?? c.jobs.first
        let service = latest?.service ?? ""
        let paid = c.jobs.first { $0.status == "completed" && $0.service == service && $0.price > 0 }
            ?? c.jobs.first { $0.isActive && $0.price > 0 }
        return Fill(phone: c.phone, address: c.address, service: service, price: paid?.priceText ?? "")
    }

    /// The suggestion's second line: "Lawn Mowing $45 · 12 Oak St · last Dec 3".
    static func summary(_ c: LBCustomer, now: Date = Date(), calendar: Calendar = .current) -> String {
        let f = fill(from: c)
        let price = LawnBrosLogic.amount(f.price)
        return [f.service + (price > 0 ? " " + LawnBrosLogic.quoteMoney(price) : ""),
                LawnBrosLogic.shortAddress(c.address),
                c.last.isEmpty ? "" : "last " + LawnBrosLogic.dayLabel(c.last, now: now, calendar: calendar)]
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// A finished repeat job: "Book next visit · Tue, Jan 13". The day comes from how often this customer
/// has had this service (median gap between finished visits, 7–42 days), else 2 weeks. Opens the job
/// editor filled in; nothing is saved until you tap Save.
enum LBNextVisit {
    /// Days between this customer's finished visits of `service`, or nil with fewer than two.
    static func usualGap(_ history: [LBJob], service: String, calendar: Calendar = .current) -> Int? {
        let days = Array(Set(history.filter { $0.status == "completed" && $0.service == service }.map(\.date))).sorted()
            .compactMap { LawnBrosLogic.date(fromDay: $0, calendar: calendar) }
        guard days.count >= 2 else { return nil }
        let gaps = zip(days, days.dropFirst()).compactMap { calendar.dateComponents([.day], from: $0, to: $1).day }.filter { $0 > 0 }.sorted()
        guard !gaps.isEmpty else { return nil }
        let median = gaps[gaps.count / 2]
        return min(42, max(7, median))
    }

    /// The suggested day ("YYYY-MM-DD") for the next visit after finished job `j`, or nil when it isn't a
    /// repeat job (one-time, not a recurring service and no history) or something is already booked after it.
    static func suggestion(for j: LBJob, jobs: [LBJob], today: String, calendar: Calendar = .current) -> String? {
        guard j.status == "completed", !j.oneTime, !j.service.isEmpty else { return nil }
        let key = LawnBrosLogic.customerKey(name: j.customer, phone: j.phone)
        guard !key.isEmpty else { return nil }
        let mine = jobs.filter { LawnBrosLogic.customerKey(name: $0.customer, phone: $0.phone) == key }
        if mine.contains(where: { $0.isOpen && $0.date > j.date }) { return nil }   // already booked
        let gap = usualGap(mine, service: j.service, calendar: calendar)
            ?? (LBConst.recurringServices.contains(j.service) ? 14 : nil)
        guard let gap else { return nil }
        let fromJob = LawnBrosLogic.addDays(j.date, gap, calendar: calendar)
        let tomorrow = LawnBrosLogic.addDays(today, 1, calendar: calendar)
        return fromJob > tomorrow ? fromJob : tomorrow
    }

    /// The new job: same customer, service, address, price, time and crew on `day`, notes and costs left out.
    static func job(after j: LBJob, on day: String) -> LBJob {
        var n = LBJob.new(customer: j.customer, phone: j.phone, address: j.address, service: j.service,
                          date: day, time: j.time.isEmpty ? "09:00" : j.time, price: j.priceText, assigned: j.assigned)
        if j.duration > 0 { n.duration = j.duration }
        return n
    }
}
