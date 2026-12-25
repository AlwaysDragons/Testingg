import AppIntents
import Foundation

// Lawn Bros from Siri and Shortcuts: "Add a mowing job in Forge", "What's my Lawn Bros route in Forge",
// start / stop the job timer, mark a job done, and this month's Lawn Bros income.
//
// Writes go through LawnBrosActions.run, the same path a confirmed chat proposal takes: the Lawn Bros store's own
// saves against the existing Lawn Bros backend, queued on this phone when offline. They run in the app's process
// (iOS starts it in the background for an intent), where the Lawn Bros session already lives in the Keychain, so
// nothing has to open. Siri always asks before saving.

/// Pure pieces of the Lawn Bros intents (tested in SiriIntentsTests).
enum SiriLawnPlan {
    /// The job a "start timer" / "mark done" without a named job means: the one being timed, else today's job in
    /// progress, else today's first scheduled job.
    static func nextJob(_ jobs: [LBJob], today: String, running: String?) -> LBJob? {
        let open = LawnBrosLogic.jobs(on: today, jobs).filter(\.isOpen)
        if let running, let j = open.first(where: { $0.id == running }) { return j }
        return open.first { $0.status == "in-progress" } ?? open.first
    }

    /// "3 jobs today: 9 AM Daniel, Lawn Mowing, 12 Oak St; 11 AM ...". Done jobs say so; times in order.
    static func routeLine(_ jobs: [LBJob], today: String) -> String {
        let list = LawnBrosLogic.jobs(on: today, jobs)
        guard !list.isEmpty else { return "No Lawn Bros jobs today." }
        let stops = list.map { j -> String in
            var parts: [String] = []
            parts.append((j.time.isEmpty ? "" : LawnBrosLogic.timeLabel(j.time) + " ") + who(j))
            if !j.service.isEmpty { parts.append(j.service) }
            let addr = LawnBrosLogic.shortAddress(j.address).trimmingCharacters(in: .whitespaces)
            if !addr.isEmpty { parts.append(addr) }
            if j.status == "completed" { parts.append("done") }
            return parts.joined(separator: ", ")
        }
        let left = list.filter(\.isOpen).count
        let head = SiriSpeech.count(list.count, "job") + " today" + (left < list.count ? ", \(left) left" : "")
        return head + ": " + stops.joined(separator: "; ") + "."
    }

    /// "Lawn Mowing for Daniel Ortiz tomorrow for $45".
    static func jobLine(customer: String, service: String, day: String, price: Double?, now: Date = Date(), calendar: Calendar = .current) -> String {
        let label = LawnBrosLogic.dayLabel(day, now: now, calendar: calendar)
        let when = ["Today", "Tomorrow", "Yesterday"].contains(label) ? label.lowercased() : "on " + label
        return "\(service) for \(customer) \(when)" + (price.map { " for " + LawnBrosLogic.quoteMoney($0) } ?? "")
    }

    /// The customer's first name, or "the customer" when the job has none.
    static func who(_ j: LBJob) -> String {
        j.customer.trimmingCharacters(in: .whitespaces).isEmpty ? "the customer" : LawnBrosLogic.firstName(j.customer)
    }

    /// "42 min", "1 hr 5 min".
    static func minutesText(_ seconds: TimeInterval) -> String {
        let m = max(0, Int((seconds / 60).rounded()))
        if m < 60 { return "\(m) min" }
        return "\(m / 60) hr" + (m % 60 == 0 ? "" : " \(m % 60) min")
    }
}

/// "Add a Lawn Bros job in Forge": customer, service, day, optional price and notes. Asks before saving.
struct SiriAddLawnJobIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Lawn Bros job"
    static let description = IntentDescription("Book a Lawn Bros job for a customer on a day. Known customers keep their phone and address.")

    @Parameter(title: "Customer", requestValueDialog: "Who's the job for?")
    var customer: String

    @Parameter(title: "Service", requestValueDialog: "What service? Mowing, edging, hedges, mulch, leaves or something else?")
    var service: SiriLawnService

    @Parameter(title: "Day", requestValueDialog: "What day? You can say today, tomorrow or a date.")
    var date: Date

    @Parameter(title: "Price")
    var price: Double?

    @Parameter(title: "Notes")
    var notes: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$service) for \(\.$customer) on \(\.$date)") {
            \.$price
            \.$notes
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let lb = LawnBrosStore.shared
        guard lb.isSignedIn else { return .result(dialog: "Sign in to Lawn Bros in Forge first.") }
        if !lb.hasData { await lb.refresh() }
        let said = customer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return .result(dialog: "Who's the job for?") }
        if let p = price, !(p.isFinite && p >= 0 && p < 100_000) { return .result(dialog: "That price doesn't look right. Try again.") }

        // A known customer (loosely matched) keeps their phone and address; anyone else is new.
        var known: LBCustomer?
        switch SiriNameMatch.best(said, in: lb.customers.filter { !$0.name.isEmpty }, name: { $0.name }) {
        case .match(let c, let strength):
            if !strength.isStrong {
                try await requestConfirmation(result: .result(dialog: IntentDialog(stringLiteral: "Did you mean \(c.name)?")), confirmationActionName: .go)
            }
            known = c
        case .ambiguous(let list):
            let names = SiriSpeech.list(Array(Set(list.map(\.name))).sorted().prefix(4).map { $0 })
            return .result(dialog: IntentDialog(stringLiteral: "Which customer: \(names)? Try again with the full name."))
        case .none:
            known = nil
        }
        let name = known?.name ?? SiriSpeech.titleCased(said)
        let day = LawnBrosLogic.day(date)
        let cleanNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let line = SiriLawnPlan.jobLine(customer: name, service: service.sheetName, day: day, price: price)
        try await requestConfirmation(result: .result(dialog: IntentDialog(stringLiteral: "Add \(line)\(known == nil ? " as a new customer" : "")?")),
                                      confirmationActionName: .add)

        var payload: [String: JSONValue] = ["customer": .string(name), "date": .string(day), "service": .string(service.sheetName)]
        if let known {
            if !known.phone.isEmpty { payload["phone"] = .string(known.phone) }
            if !known.address.isEmpty { payload["address"] = .string(known.address) }
        }
        if let price { payload["price"] = .number(price) }
        if !cleanNotes.isEmpty { payload["notes"] = .string(cleanNotes) }
        let action = ProposedAction(id: UUID().uuidString, kind: .lbJobUpsert, summary: "Add " + line, payload: payload)
        do {
            let out = try await LawnBrosActions.run(action)
            IntentEvents.post(.dashboardChanged)
            return .result(dialog: IntentDialog(stringLiteral: out.message + ": " + line + "."))
        } catch {
            return .result(dialog: IntentDialog(stringLiteral: error.localizedDescription))
        }
    }
}

/// "What's my Lawn Bros route in Forge": today's jobs in time order with addresses. Read-only.
struct SiriLawnRouteIntent: AppIntent {
    static let title: LocalizedStringResource = "Lawn Bros route today"
    static let description = IntentDescription("Hear today's Lawn Bros jobs in order, with addresses.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let lb = LawnBrosStore.shared
        if lb.isSignedIn {
            if !lb.hasData { await lb.refresh() }
            return .result(dialog: IntentDialog(stringLiteral: SiriLawnPlan.routeLine(lb.jobs, today: lb.today)))
        }
        // Not signed in on this phone's store: the widget snapshot may still have today's list.
        if let snap = WidgetSnapshot.load(), let glance = snap.lawnBros, Calendar.current.isDateInToday(snap.updated) {
            guard !glance.jobsToday.isEmpty else { return .result(dialog: "No Lawn Bros jobs today.") }
            let stops = glance.jobsToday.map { j -> String in
                let parts: [String?] = [j.time, j.customer, j.service, j.done ? "done" : nil]
                return parts.compactMap { $0 }.joined(separator: " ")
            }
            return .result(dialog: IntentDialog(stringLiteral: SiriSpeech.count(stops.count, "job") + " today: " + stops.joined(separator: "; ") + "."))
        }
        return .result(dialog: "Sign in to Lawn Bros in Forge first.")
    }
}

/// "Start my job timer in Forge": times the named job, or today's next one. Shows on the Lock Screen.
struct SiriStartLawnTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Lawn Bros job timer"
    static let description = IntentDescription("Start timing a Lawn Bros job (today's next job if you don't pick one).")

    @Parameter(title: "Job")
    var job: SiriLawnJobEntity?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let lb = LawnBrosStore.shared
        guard lb.isSignedIn else { return .result(dialog: "Sign in to Lawn Bros in Forge first.") }
        if !lb.hasData { await lb.refresh() }
        let timer = LawnJobTimer.shared
        let picked = job.flatMap { lb.job($0.id) } ?? SiriLawnPlan.nextJob(lb.jobs, today: lb.today, running: timer.jobId)
        guard let j = picked else { return .result(dialog: "No open Lawn Bros job today to time.") }
        let who = SiriLawnPlan.who(j)
        if timer.isRunning(j.id) { return .result(dialog: IntentDialog(stringLiteral: "Already timing \(who)'s job.")) }
        await timer.start(jobId: j.id, customer: j.customer, service: j.service, price: j.price)
        return .result(dialog: IntentDialog(stringLiteral: "Timing \(who)'s \(j.service)."))
    }
}

/// "Stop my job timer in Forge".
struct SiriStopLawnTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Lawn Bros job timer"
    static let description = IntentDescription("Stop the Lawn Bros job timer and hear how long it ran.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let timer = LawnJobTimer.shared
        guard let id = timer.jobId else { return .result(dialog: "No job timer is running.") }
        let who = LawnBrosStore.shared.job(id).map(SiriLawnPlan.who)
        guard let elapsed = await timer.stop() else { return .result(dialog: "Timer stopped.") }
        let on = who.map { " on \($0)'s job" } ?? ""
        return .result(dialog: IntentDialog(stringLiteral: "Stopped at \(SiriLawnPlan.minutesText(elapsed))\(on)."))
    }
}

/// "Mark my Lawn Bros job done in Forge": the named job or today's current one, optionally with what they paid.
struct SiriMarkLawnJobDoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Lawn Bros job done"
    static let description = IntentDescription("Mark a Lawn Bros job completed (today's current job if you don't pick one). Add what they paid to set the price.")

    @Parameter(title: "Job")
    var job: SiriLawnJobEntity?

    @Parameter(title: "Amount paid")
    var paid: Double?

    static var parameterSummary: some ParameterSummary {
        Summary("Mark \(\.$job) done") { \.$paid }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let lb = LawnBrosStore.shared
        guard lb.isSignedIn else { return .result(dialog: "Sign in to Lawn Bros in Forge first.") }
        if !lb.hasData { await lb.refresh() }
        let timer = LawnJobTimer.shared
        let picked = job.flatMap { lb.job($0.id) } ?? SiriLawnPlan.nextJob(lb.jobs, today: lb.today, running: timer.jobId)
        guard let j = picked else { return .result(dialog: "No open Lawn Bros job today.") }
        if let p = paid, !(p.isFinite && p >= 0 && p < 100_000) { return .result(dialog: "That amount doesn't look right. Try again.") }
        let who = SiriLawnPlan.who(j)
        let money = paid.map { " for " + LawnBrosLogic.quoteMoney($0) } ?? (j.price > 0 ? " (" + LawnBrosLogic.quoteMoney(j.price) + ")" : "")
        try await requestConfirmation(result: .result(dialog: IntentDialog(stringLiteral: "Mark \(who)'s \(j.service) done\(money)?")),
                                      confirmationActionName: .go)
        do {
            if let paid {
                _ = try await LawnBrosActions.run(ProposedAction(id: UUID().uuidString, kind: .lbJobUpsert, summary: "Set the price",
                                                                 payload: ["job_id": .string(j.id), "price": .number(paid)]))
            }
            let out = try await LawnBrosActions.run(ProposedAction(id: UUID().uuidString, kind: .lbJobStatus, summary: "Mark completed",
                                                                   payload: ["job_id": .string(j.id), "status": .string("completed")]))
            if timer.isRunning(j.id) { await timer.stop() }
            IntentEvents.post(.dashboardChanged)
            return .result(dialog: IntentDialog(stringLiteral: out.message + "."))
        } catch {
            return .result(dialog: IntentDialog(stringLiteral: error.localizedDescription))
        }
    }
}

/// "How much has Lawn Bros made this month in Forge": completed jobs' prices this month. Read-only.
struct SiriLawnIncomeIntent: AppIntent {
    static let title: LocalizedStringResource = "Lawn Bros income this month"
    static let description = IntentDescription("Hear what completed Lawn Bros jobs brought in this month.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let lb = LawnBrosStore.shared
        guard lb.isSignedIn else { return .result(dialog: "Sign in to Lawn Bros in Forge first.") }
        if !lb.hasData { await lb.refresh() }
        let line = MoneyIncome.lawnBrosLine(lb.jobs, month: String(lb.today.prefix(7)))
        return .result(dialog: IntentDialog(stringLiteral: "Lawn Bros made \(LawnBrosLogic.money(line.amount)) this month: \(line.source.components(separatedBy: " · ").first ?? "")."))
    }
}
