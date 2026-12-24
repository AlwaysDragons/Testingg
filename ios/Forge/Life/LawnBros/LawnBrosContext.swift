import Foundation

/// One short Lawn Bros line for the assistant's `device_context` (sent with each chat message).
/// Read-only facts from the Lawn Bros admin (Google Sheet): today's and tomorrow's jobs, leads
/// waiting for a reply and this season's earned total. Nil unless signed in, and nil while the
/// Lawn Bros area is Face ID-locked.
@MainActor
enum LawnBrosContext {
    static func line(areas: [Area], isOpen: (Area) -> Bool = { _ in true }, now: Date = Date()) -> String? {
        let lb = LawnBrosStore.shared
        guard lb.isSignedIn else { return nil }
        if let a = LawnBrosToday.area(areas), !isOpen(a) { return nil }
        return text(jobs: lb.jobs, openLeads: lb.openLeads, testIds: LBLocalLeads.shared.testIds, now: now)
    }

    /// Pure formatting, kept separate so it can be reasoned about without the store.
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
        var parts = ["Lawn Bros (read-only, from the Lawn Bros admin): jobs today: " + day(today), "tomorrow: " + day(tomorrow)]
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
