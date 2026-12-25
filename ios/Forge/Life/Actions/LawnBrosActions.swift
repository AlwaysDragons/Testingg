import Foundation
import UIKit

/// Runs confirmed `lawnbros.*` chat proposals with the Lawn Bros store's own saves: the same calls the Lawn Bros
/// screen makes, against the existing Lawn Bros backend, queued on this phone when offline. Then the store reloads.
/// A drafted message only opens Messages, Mail or the Nextdoor post with the words filled in: you press send.
/// Nothing here stores or logs the PIN (the store keeps its session token as before).
@MainActor
enum LawnBrosActions {
    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static var lb: LawnBrosStore { LawnBrosStore.shared }
    private static var flags: LBLocalLeads { LBLocalLeads.shared }

    static func run(_ p: ProposedAction) async throws -> ProposalRunner.Outcome {
        guard lb.isSignedIn else { throw Failure("Sign in to Lawn Bros first (open the Lawn Bros area).") }
        if p.kind == .lbDraftMessage { return try await draft(p) }
        if !lb.hasData { await lb.refresh(force: true) }
        lb.notice = nil
        let out = try await apply(p)
        // The server refused the save (the store drops it and says so).
        if let n = lb.notice, n.hasPrefix("Couldn't save") {
            lb.notice = nil
            throw Failure(n)
        }
        let offline = lb.sync == .offline
        await lb.refresh(force: true)
        let message = offline ? out.message + ". Saved on this phone; it syncs when you're back online" : out.message
        return ProposalRunner.Outcome(message: message, undo: out.undo)
    }

    // MARK: Changes

    private static func apply(_ p: ProposedAction) async throws -> ProposalRunner.Outcome {
        switch p.kind {
        case .lbJobUpsert:
            if let id = p.string("job_id") {
                let old = try await job(id)
                var j = old
                fill(&j, p)
                await lb.saveJob(j)
                return .init(message: "Saved to Lawn Bros", undo: .lawnBros(.restoreJobs([old])))
            }
            guard let customer = p.string("customer"), let date = p.string("date") else { throw Failure("A new job needs a customer and a date.") }
            let crew = p.payload["assigned"]?.array.compactMap(\.string) ?? []
            var j = LBJob.new(customer: customer, date: date, assigned: crew.isEmpty ? [lb.me] : crew)
            fill(&j, p)
            await lb.saveJob(j)
            return .init(message: "Added to Lawn Bros jobs", undo: .lawnBros(.deleteJobs([j.id])))

        case .lbJobStatus:
            guard let id = p.string("job_id"), let status = p.string("status"),
                  ["scheduled", "in-progress", "completed", "cancelled"].contains(status) else { throw Failure("That job status isn't one Lawn Bros uses.") }
            let old = try await job(id)
            await lb.setStatus(old, status, askPaid: false)
            let word = ["scheduled": "Scheduled again", "in-progress": "Marked in progress", "completed": "Marked completed", "cancelled": "Cancelled"][status] ?? "Updated"
            return .init(message: word + " in Lawn Bros", undo: .lawnBros(.restoreJobs([old])))

        case .lbJobDelete:
            let old = try await job(p.string("job_id") ?? "")
            await lb.deleteJob(old.id)
            return .init(message: "Deleted from Lawn Bros jobs", undo: .lawnBros(.restoreJobs([old])))

        case .lbJobRepeat:
            let base = try await job(p.string("job_id") ?? "")
            let every = max(1, min(90, p.payload["every_days"]?.int ?? 7))
            let count = max(1, min(26, p.payload["count"]?.int ?? 1))
            let added = LawnBrosLogic.repeats(of: base, every: every, count: count)
            await lb.addJobs(added)
            return .init(message: "Added \(added.count) visit\(added.count == 1 ? "" : "s") to Lawn Bros", undo: .lawnBros(.deleteJobs(added.map(\.id))))

        case .lbMarkPastDone:
            let before = LawnBrosLogic.overdueOpen(lb.jobs, today: lb.today)
            guard !before.isEmpty else { return .init(message: "No past Lawn Bros jobs were still open", undo: nil) }
            await lb.markPastDone()
            return .init(message: "Marked \(before.count) past job\(before.count == 1 ? "" : "s") completed", undo: .lawnBros(.restoreJobs(before)))

        case .lbQuoteAdd:
            guard let name = p.string("name") else { throw Failure("A new lead needs a name.") }
            await lb.addLead(name: name, phone: p.string("phone") ?? "", address: p.string("address") ?? "",
                             services: p.string("services") ?? "", notes: p.string("notes") ?? "")
            // The new row gets its id from the server, so there's no cheap undo; delete it from Leads if needed.
            return .init(message: "Added to Lawn Bros website leads", undo: nil)

        case .lbQuoteUpdate:
            let q = try await quote(p.string("quote_id") ?? "")
            var stage: LBLeadStage?
            if let raw = p.string("stage") {
                guard let s = LBLeadStage(rawValue: raw) else { throw Failure("That lead stage isn't one Lawn Bros uses.") }
                stage = s
            }
            let status = stage.map { LBLeadLogic.quoteStatus(for: $0) }
            var notes: String?
            if let add = p.string("add_note") {
                notes = [q.adminNotes, add].filter { !$0.isEmpty }.joined(separator: "\n")
            } else if p.has("admin_notes") {
                notes = p.payload["admin_notes"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            guard status != nil || notes != nil else { throw Failure("Nothing to change on that lead.") }
            await lb.updateQuote(q, status: status, adminNotes: notes)
            let msg = stage.map { "Moved to " + $0.label } ?? "Notes saved"
            return .init(message: msg + " in Lawn Bros", undo: .lawnBros(.quote(id: q.id, status: q.status, adminNotes: q.adminNotes)))

        case .lbQuoteDelete:
            let q = try await quote(p.string("quote_id") ?? "")
            await lb.deleteQuote(q)
            return .init(message: "Deleted from Lawn Bros website leads", undo: nil)

        case .lbLeadStage:
            let l = try await lead(p.string("lead_key") ?? "")
            guard let s = p.string("stage").flatMap(LBLeadStage.init(rawValue:)) else { throw Failure("That lead stage isn't one Lawn Bros uses.") }
            let old = lb.stage(l)
            await lb.setStage(l, s)
            return .init(message: "Moved to \(s.label) in Lawn Bros", undo: .lawnBros(.leadStage(key: l.key, stage: old.rawValue)))

        case .lbLeadDelete:
            let l = try await lead(p.string("lead_key") ?? "")
            guard await lb.deleteLead(l) else { throw Failure("That Nextdoor lead has no post id, so it can't be deleted from the sheet.") }
            return .init(message: "Deleted from Nextdoor leads", undo: nil)

        case .lbLeadTest:
            let id: String
            if let qid = p.string("quote_id") {
                let q = try await quote(qid)
                id = LBLeadLogic.id(quote: q)
            } else {
                let l = try await lead(p.string("lead_key") ?? "")
                id = LBLeadLogic.id(lead: l)
            }
            let on = p.bool("is_test") ?? true
            let was = flags.testIds.contains(id)
            flags.setTest(id, on)
            return .init(message: on ? "Marked as a test lead" : "No longer a test lead", undo: .lawnBros(.testFlag(id: id, on: was)))

        case .lbCustomerOneTime:
            let c = try await customer(p.string("customer") ?? "")
            guard c.jobs.contains(where: { $0.status == "completed" }) else {
                throw Failure("\(c.name.isEmpty ? "That customer" : c.name) has no finished job yet, so there's nothing to mark.")
            }
            let value = p.bool("one_time") ?? true
            let was = c.oneTime
            await lb.setOneTime(c, value)
            return .init(message: value ? "Marked one-time" : "Marked as a repeat customer", undo: .lawnBros(.oneTime(customerKey: c.key, value: was)))

        case .lbReviewUpsert:
            if let id = p.string("review_id") {
                guard let old = lb.review(id) else { throw Failure("Couldn't find that review. It may have been deleted.") }
                var r = old
                fill(&r, p)
                await lb.saveReview(r)
                return .init(message: "Review saved", undo: .lawnBros(.restoreReview(old)))
            }
            var r = LBReview.new()
            fill(&r, p)
            await lb.saveReview(r)
            return .init(message: "Review added to the website list", undo: .lawnBros(.deleteReview(r.id)))

        case .lbReviewDelete:
            guard let id = p.string("review_id"), let old = lb.review(id) else { throw Failure("Couldn't find that review. It may have been deleted.") }
            await lb.deleteReview(id)
            return .init(message: "Review deleted", undo: .lawnBros(.restoreReview(old)))

        case .lbGoalSet:
            guard let y = p.payload["year"]?.int else { throw Failure("Which year is the goal for?") }
            let year = String(y)
            let amount = max(0, p.payload["amount"]?.double ?? 0)
            let was = lb.goal(year)
            lb.setGoal(year, amount)
            return .init(message: amount > 0 ? "Goal set to \(LawnBrosLogic.money(amount))" : "Goal cleared", undo: .lawnBros(.goal(year: year, amount: was)))

        default:
            throw Failure("This change can't run here.")
        }
    }

    // MARK: Undo

    static func undo(_ u: LBUndo) async throws {
        guard lb.isSignedIn else { throw Failure("Sign in to Lawn Bros first (open the Lawn Bros area).") }
        switch u {
        case .restoreJobs(let jobs):
            for j in jobs { await lb.saveJob(j) }
        case .deleteJobs(let ids):
            for id in ids { await lb.deleteJob(id) }
        case .quote(let id, let status, let notes):
            guard let q = lb.quote(id) else { throw Failure("Couldn't find that lead. It may have been deleted.") }
            await lb.updateQuote(q, status: status, adminNotes: notes)
        case .leadStage(let key, let stage):
            guard let l = lb.lead(key), let s = LBLeadStage(rawValue: stage) else { throw Failure("Couldn't find that lead. It may have been deleted.") }
            await lb.setStage(l, s)
        case .testFlag(let id, let on):
            flags.setTest(id, on)
        case .oneTime(let key, let value):
            guard let c = lb.customer(key) else { throw Failure("Couldn't find that customer.") }
            await lb.setOneTime(c, value)
        case .restoreReview(let r):
            await lb.saveReview(r)
        case .deleteReview(let id):
            await lb.deleteReview(id)
        case .goal(let year, let amount):
            lb.setGoal(year, amount)
        }
        await lb.refresh(force: true)
    }

    // MARK: Drafts (opened prefilled, never sent)

    private static func draft(_ p: ProposedAction) async throws -> ProposalRunner.Outcome {
        let body = p.string("body") ?? ""
        let q = p.string("quote_id").flatMap { lb.quote(bare($0, "q:")) }
        let l = p.string("lead_key").flatMap { lb.lead(bare($0, "nd:")) }
        let c = p.string("customer").flatMap { findCustomer($0) }
        let j = p.string("job_id").flatMap { lb.job($0) }
        switch p.string("channel") ?? "text" {
        case "nextdoor":
            guard let l else { throw Failure("Couldn't find that Nextdoor lead. It may have been deleted.") }
            UIPasteboard.general.string = body
            guard let url = LawnBrosLogic.postURL(l) ?? URL(string: "https://nextdoor.com/") else { throw Failure("Couldn't open Nextdoor.") }
            _ = await UIApplication.shared.open(url)
            return .init(message: "Reply copied. Paste it in Nextdoor and send it yourself", undo: nil)
        case "email":
            let email = (p.string("email") ?? q?.email ?? "").trimmingCharacters(in: .whitespaces)
            guard !email.isEmpty, !email.contains(where: \.isWhitespace) else { throw Failure("There's no email address for them. Ask for one, or send a text.") }
            var url = "mailto:" + email + "?body=" + LawnBrosLogic.encode(body)
            if let subject = p.string("subject") { url += "&subject=" + LawnBrosLogic.encode(subject) }
            guard let u = URL(string: url), await UIApplication.shared.open(u) else { throw Failure("Couldn't open Mail.") }
            return .init(message: "Opened Mail with your draft. Press send yourself", undo: nil)
        default:
            let phone = [p.string("phone"), q?.phone, l?.phone, c?.phone, j?.phone].compactMap { $0 }
                .first { !LawnBrosLogic.digits($0).isEmpty } ?? ""
            guard let u = LawnBrosLogic.smsURL(phone, body: body), await UIApplication.shared.open(u) else { throw Failure("Couldn't open Messages.") }
            return .init(message: phone.isEmpty ? "Opened Messages with your draft. Add who it's to and press send yourself"
                                                : "Opened Messages with your draft. Press send yourself", undo: nil)
        }
    }

    // MARK: Lookups (reload once before saying it's gone)

    private static func bare(_ s: String, _ prefix: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix(prefix) ? String(t.dropFirst(prefix.count)) : t
    }

    private static func find<T>(_ get: () -> T?, _ missing: String) async throws -> T {
        if let v = get() { return v }
        await lb.refresh(force: true)
        if let v = get() { return v }
        throw Failure(missing)
    }

    private static func job(_ id: String) async throws -> LBJob {
        try await find({ lb.job(id) }, "Couldn't find that Lawn Bros job. It may have been deleted.")
    }

    private static func quote(_ ref: String) async throws -> LBQuote {
        let id = bare(ref, "q:")
        return try await find({ lb.quote(id) }, "Couldn't find that website lead. It may have been deleted.")
    }

    private static func lead(_ ref: String) async throws -> LBNextdoorLead {
        let key = bare(ref, "nd:")
        return try await find({ lb.lead(key) }, "Couldn't find that Nextdoor lead. It may have been deleted.")
    }

    private static func customer(_ ref: String) async throws -> LBCustomer {
        try await find({ findCustomer(ref) }, "Couldn't find a Lawn Bros customer named \"\(ref)\".")
    }

    /// By key, exact name, or a name that only one customer contains.
    private static func findCustomer(_ ref: String) -> LBCustomer? {
        let r = ref.trimmingCharacters(in: .whitespaces).lowercased()
        guard !r.isEmpty else { return nil }
        if let c = lb.customer(r) ?? lb.customers.first(where: { $0.name.lowercased() == r }) { return c }
        let partial = lb.customers.filter { $0.name.lowercased().contains(r) }
        return partial.count == 1 ? partial[0] : nil
    }

    // MARK: Fields

    /// Copies the proposal's job fields onto a job (only the keys that were sent; "" clears a text field).
    static func fill(_ j: inout LBJob, _ p: ProposedAction) {
        func text(_ k: String) -> String? { p.has(k) ? (p.payload[k]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : nil }
        if let v = text("customer"), !v.isEmpty { j.customer = v }
        if let v = text("phone") { j.phone = v }
        if let v = text("address") { j.address = v }
        if let v = text("service"), !v.isEmpty { j.service = v }
        if let v = text("date"), !v.isEmpty { j.date = v }
        if let v = text("time") { j.time = v }
        if let v = text("notes") { j.notes = v }
        if let v = p.payload["price"]?.double { j.priceText = amountText(v) }
        if let v = p.payload["cost"]?.double { j.costText = amountText(v) }
        if let v = p.payload["duration_minutes"]?.int, v > 0 { j.duration = v }
        if p.has("assigned") {
            let crew = p.payload["assigned"]?.array.compactMap(\.string) ?? []
            if !crew.isEmpty { j.assigned = crew }
        }
    }

    static func fill(_ r: inout LBReview, _ p: ProposedAction) {
        if let v = p.string("name") { r.name = v }
        if let v = p.string("area") { r.area = v }
        if let v = p.string("text") { r.body = v }
        if let v = p.string("services") { r.services = v }
        if let v = p.string("source") { r.source = v }
        if let v = p.payload["rating"]?.int { r.rating = v }
    }

    /// 85 → "85", 42.5 → "42.50" (the sheet keeps prices as text, like the web admin).
    nonisolated static func amountText(_ v: Double) -> String {
        v.rounded() == v ? String(Int(v)) : String(format: "%.2f", v)
    }
}
