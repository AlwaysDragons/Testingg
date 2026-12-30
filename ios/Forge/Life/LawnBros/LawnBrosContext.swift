import Foundation

/// The Lawn Bros block for the assistant's `device_context` (sent with each chat message).
/// Live facts from the Lawn Bros admin (Google Sheet): open website leads ("website quotes") and
/// Nextdoor leads with their ids, this week's jobs with ids, customers, and money. The ids let the
/// assistant propose `lawnbros.*` changes, which run on this phone only after Confirm.
/// Nil unless signed in, and nil while the Lawn Bros area is Face ID-locked. Test leads are left out.
@MainActor
enum LawnBrosContext {
    static func line(areas: [Area], isOpen: (Area) -> Bool = { _ in true }, now: Date = Date(), limit: Int = 1800) -> String? {
        let lb = LawnBrosStore.shared
        guard lb.isSignedIn else { return nil }
        if let a = LawnBrosToday.area(areas), !isOpen(a) { return nil }
        let year = String(LawnBrosLogic.day(now).prefix(4))
        return block(jobs: lb.jobs, quotes: lb.quotes, leads: lb.leads, localDone: lb.localDone,
                     quoted: LBLocalLeads.shared.quoted, testIds: LBLocalLeads.shared.testIds,
                     reviews: lb.reviews, goal: lb.goal(year), owed: LBPaidPrompt.shared.owed(lb.jobs), now: now, limit: limit)
    }

    /// "5h", "2d" (nil when the time is unknown).
    nonisolated static func age(_ hours: Double?) -> String? {
        guard let h = hours, h >= 0 else { return nil }
        return h >= 48 ? "\(Int((h / 24).rounded()))d" : "\(Int(h.rounded()))h"
    }

    /// "Fri Dec 26" in a fixed format (the assistant reads it, so no locale surprises).
    nonisolated static func shortDay(_ day: String) -> String {
        guard let d = LawnBrosLogic.date(fromDay: day) else { return day }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE MMM d"
        return f.string(from: d)
    }

    /// Keeps the first items that fit in `budget` characters and says how many were left out.
    nonisolated static func capped(_ items: [String], budget: Int, max: Int) -> String {
        var out: [String] = []
        var used = 0
        for item in items.prefix(max) {
            if !out.isEmpty && used + item.count + 2 > budget { break }
            out.append(item)
            used += item.count + 2
        }
        let rest = items.count - out.count
        return out.joined(separator: "; ") + (rest > 0 ? " (+\(rest) more)" : "")
    }

    /// The full block (pure, so it can be tested without the store). Ordered by what matters most:
    /// leads first, then jobs, money, customers and reviews; the end is what gets trimmed.
    nonisolated static func block(jobs: [LBJob], quotes allQuotes: [LBQuote], leads allLeads: [LBNextdoorLead],
                                  localDone: Set<String> = [], quoted: Set<String> = [], testIds: Set<String> = [],
                                  reviews: [LBReview] = [], goal: Double = 0, owed: LBPaidLogic.Owed? = nil,
                                  now: Date = Date(), limit: Int = 1800) -> String {
        let quotes = LBLeadLogic.withoutTests(allQuotes, testIds: testIds)
        let leads = LBLeadLogic.withoutTests(allLeads, testIds: testIds)
        let today = LawnBrosLogic.day(now)
        var parts = ["Lawn Bros (live from the Lawn Bros admin; change with lawnbros_* tools, by the ids in brackets)"]

        // Website leads = "website quotes" (Quotes tab), open ones by priority.
        let openQuotes = LBLeadLogic.sorted(quotes.filter { LBLeadLogic.stage($0).isOpen }, testIds: testIds, now: now)
        let qItems = openQuotes.map { q -> String in
            var s = "[q:\(q.id)] " + (q.name.isEmpty ? "lead" : q.name)
            if !q.services.isEmpty { s += " - " + q.services }
            let addr = LawnBrosLogic.shortAddress(q.address).trimmingCharacters(in: .whitespaces)
            if !addr.isEmpty { s += " - " + addr }
            s += " - " + LBLeadLogic.stage(q).label.lowercased()
            if let a = age(LBLeadLogic.hoursWaiting(q, now: now)) { s += " " + a }
            return s
        }
        let won = quotes.filter { LBLeadLogic.stage($0) == .won }.count
        let lost = quotes.filter { LBLeadLogic.stage($0) == .lost }.count
        let newCount = openQuotes.filter { LBLeadLogic.stage($0) == .new }.count
        parts.append("Website leads (website quotes): \(openQuotes.count) open, \(newCount) new, \(won) booked, \(lost) lost"
                     + (qItems.isEmpty ? "" : ": " + capped(qItems, budget: 520, max: 8)))

        // Nextdoor leads from the last 21 days that are still open (new, contacted, quoted).
        let cut = now.addingTimeInterval(-21 * 86_400)
        let recent = leads.filter { l in (LawnBrosLogic.parseTime(l.postDate) ?? LawnBrosLogic.parseTime(l.scraped)).map { $0 > cut } ?? true }
        let stageOf = { (l: LBNextdoorLead) in LBLeadLogic.stage(l, localDone: localDone, quotedLocally: quoted.contains(l.key)) }
        let openNd = LBLeadLogic.sorted(recent.filter { stageOf($0).isOpen }, localDone: localDone, quoted: quoted, testIds: testIds, now: now)
        let waiting = openNd.filter { stageOf($0) == .new }.count
        let ndItems = openNd.map { l -> String in
            var s = "[nd:\(l.key)] " + (l.author.isEmpty ? "lead" : l.author)
            if let svc = l.services.split(separator: ",").first.map(String.init), !svc.isEmpty { s += " - " + svc }
            s += " - " + stageOf(l).label.lowercased()
            if let a = age(LawnBrosLogic.hoursWaiting(l, now: now)) { s += " " + a }
            return s
        }
        parts.append("Nextdoor leads: \(openNd.count) open, \(waiting) waiting for a reply"
                     + (ndItems.isEmpty ? "" : ": " + capped(ndItems, budget: 360, max: 6)))

        // Contacted / quoted leads quiet 2+ days (the app's Follow up list; texts open Messages, never sent).
        let follow = LBPipeline.followUps(quotes: quotes, leads: leads, localDone: localDone, quoted: quoted, testIds: testIds, now: now)
        if !follow.isEmpty {
            parts.append("Follow-ups due: \(follow.count): " + capped(follow.map { "[\($0.id)] \($0.name) - \($0.detail.lowercased())" }, budget: 220, max: 4))
        }

        // Jobs: today through the next 6 days, with ids.
        func job(_ j: LBJob, day: Bool) -> String {
            var s = "[\(j.id)] "
            if day { s += shortDay(j.date) + " " }
            if !j.time.isEmpty { s += LawnBrosLogic.timeLabel(j.time) + " " }
            s += j.customer.isEmpty ? "customer?" : j.customer
            if !j.service.isEmpty { s += " " + j.service }
            if j.price > 0 { s += " " + LawnBrosLogic.quoteMoney(j.price) }
            if j.status != "scheduled" { s += " (\(j.status))" }
            return s
        }
        let tomorrow = LawnBrosLogic.addDays(today, 1)
        let weekEnd = LawnBrosLogic.addDays(today, 6)
        let todays = LawnBrosLogic.jobs(on: today, jobs).map { job($0, day: false) }
        let tomorrows = LawnBrosLogic.jobs(on: tomorrow, jobs).map { job($0, day: false) }
        let later = jobs.filter { $0.isActive && $0.date > tomorrow && $0.date <= weekEnd }.sorted(by: LawnBrosLogic.byTime).map { job($0, day: true) }
        parts.append("Jobs today: " + (todays.isEmpty ? "none" : capped(todays, budget: 300, max: 8)))
        // The Today card's numbers, so "how's my day going" / "what's next" match the screen.
        let dayProgress = LBDayPlan.progress(jobs, today: today)
        if dayProgress.total > 0 {
            var line = "today so far: " + LBDayPlan.progressText(dayProgress)
            if let next = LBDayPlan.upNext(jobs, today: today) {
                line += "; up next [\(next.id)] " + (next.customer.isEmpty ? "job" : next.customer) + " (" + LBDayPlan.whenText(next, now: now).lowercased() + ")"
            }
            parts.append(line)
        }
        parts.append("tomorrow: " + (tomorrows.isEmpty ? "none" : capped(tomorrows, budget: 240, max: 6)))
        if !later.isEmpty { parts.append("later this week: " + capped(later, budget: 300, max: 6)) }
        let overdue = LawnBrosLogic.overdueOpen(jobs, today: today).sorted(by: LawnBrosLogic.byTime)
        if !overdue.isEmpty { parts.append("past jobs not marked done: \(overdue.count): " + capped(overdue.map { job($0, day: true) }, budget: 160, max: 3)) }

        // Money from the same numbers as the Money tab.
        let year = String(today.prefix(4))
        let s = LawnBrosLogic.season(year, jobs: jobs, today: today)
        let month = max(0, min(11, (Int(today.dropFirst(5).prefix(2)) ?? 1) - 1))
        var money = "Money: this month earned \(LawnBrosLogic.money(s.months[month].earned)), season \(year) earned \(LawnBrosLogic.money(s.earned)) from \(s.done) completed jobs"
        if s.ahead > 0 { money += ", booked ahead \(LawnBrosLogic.money(s.booked)) (" + SiriSpeech.count(s.ahead, "job") + ")" }
        if goal > 0 { money += ", goal \(LawnBrosLogic.money(goal))" }
        if let owed, !owed.isEmpty {
            money += ", still owed \(LawnBrosLogic.money(owed.total)) on " + SiriSpeech.count(owed.jobs.count, "completed job") + " marked not paid yet"
        }
        parts.append(money)

        // Customers (names; the tools take the name).
        let customers = LawnBrosLogic.customers(jobs.filter { $0.status != "cancelled" }, today: today)
        if !customers.isEmpty {
            let names = customers.map { c -> String in
                var n = c.name.isEmpty ? c.key : c.name
                if c.due { n += " (due to rebook)" } else if c.oneTime { n += " (one-time)" }
                return n
            }
            parts.append("Customers (\(customers.count)): " + capped(names, budget: 300, max: 25))
        }
        if !reviews.isEmpty {
            let r = reviews.suffix(4).reversed().map { "[\($0.id)] \($0.name.isEmpty ? "review" : $0.name) \($0.rating)/5" }
            parts.append("Website reviews (\(reviews.count)): " + r.joined(separator: "; "))
        }
        let out = parts.joined(separator: ". ")
        return out.count > limit ? String(out.prefix(max(0, limit - 1))) + "…" : out
    }

    /// The older short line (today's and tomorrow's jobs, waiting leads, season total), kept for its callers and tests.
    /// Leads marked as tests (`testIds`) are never mentioned to the assistant.
    nonisolated static func text(jobs: [LBJob], openLeads allOpen: [LBNextdoorLead], testIds: Set<String> = [], now: Date = Date(), limit: Int = 600) -> String {
        let openLeads = LBLeadLogic.withoutTests(allOpen, testIds: testIds)
        let today = LawnBrosLogic.day(now)
        let tomorrow = LawnBrosLogic.addDays(today, 1)
        func job(_ j: LBJob) -> String {
            var s = j.time.isEmpty ? "" : LawnBrosLogic.timeLabel(j.time) + " "
            s += j.customer.isEmpty ? "customer?" : j.customer
            if !j.service.isEmpty { s += " " + j.service }
            if j.price > 0 { s += " " + LawnBrosLogic.quoteMoney(j.price) }
            if j.status != "scheduled" { s += " (\(j.status))" }
            return s
        }
        func day(_ d: String) -> String {
            let js = LawnBrosLogic.jobs(on: d, jobs)
            return js.isEmpty ? "none" : js.map(job).joined(separator: "; ")
        }
        var parts = ["Lawn Bros (from the Lawn Bros admin): jobs today: " + day(today), "tomorrow: " + day(tomorrow)]
        if openLeads.isEmpty {
            parts.append("leads waiting for a reply: 0")
        } else {
            let oldest = openLeads
                .map { ($0, LawnBrosLogic.hoursWaiting($0, now: now)) }
                .sorted { ($0.1 ?? -1) > ($1.1 ?? -1) }
                .prefix(3)
                .map { pair -> String in
                    let who = pair.0.author.isEmpty ? "lead" : pair.0.author
                    return pair.1.map { who + " \(Int($0))h" } ?? who
                }
            parts.append("leads waiting for a reply: \(openLeads.count) (oldest: " + oldest.joined(separator: ", ") + ")")
        }
        let s = LawnBrosLogic.season(String(today.prefix(4)), jobs: jobs, today: today)
        if s.done > 0 { parts.append("season \(s.year) earned so far: " + LawnBrosLogic.money(s.earned) + " from \(s.done) completed jobs") }
        let out = parts.joined(separator: ", ")
        return out.count > limit ? String(out.prefix(limit - 1)) + "…" : out
    }
}
