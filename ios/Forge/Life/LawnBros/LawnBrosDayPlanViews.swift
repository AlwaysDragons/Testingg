import SwiftUI

// Lawn Bros → Today "Up next" card and the shared job-row actions (swipe + long-press).
// Texts and calls only open Messages / Phone with the words filled in: you press send.

/// The next job today, big: when (live "In 25 min" / "15 min late"), who, where, price, then
/// Directions and a filled-in "On my way" / "Running late" text, and one main button (Start / Done).
/// Shows the day's progress ("2 of 5 done · $120 of $300"). With nothing left today it says so and
/// names the next booked job.
struct LBUpNextSection: View {
    let accent: Color
    let open: (LBSheet) -> Void
    @Environment(\.openURL) private var openURL
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        let t = lb.today
        let progress = LBDayPlan.progress(lb.jobs, today: t)
        if let job = LBDayPlan.upNext(lb.jobs, today: t) {
            Section {
                // Re-reads the clock each minute so "In 25 min" counts down on its own.
                TimelineView(.everyMinute) { ctx in
                    card(job, now: ctx.date, progress: progress, then: LBDayPlan.after(job, in: lb.jobs, today: t).first)
                }
            } header: { SectionHeader(title: job.status == "in-progress" ? "Working on" : "Up next") }
            .listRowBackground(DS.Palette.surface)
        } else if progress.total > 0 {   // an empty day says so in the Today list instead
            Section {
                clearRow(progress, next: LBDayPlan.nextDayJob(lb.jobs, after: t))
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    // MARK: Card

    @ViewBuilder
    private func card(_ j: LBJob, now: Date, progress: LBDayPlan.Progress, then next: LBJob?) -> some View {
        let late = LBDayPlan.isLate(j, now: now)
        let when = LBDayPlan.whenText(j, now: now)
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Button { open(.job(j.id)) } label: {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(when)
                            .font(DS.Typo.bodyEmphasis)
                            .foregroundStyle(late ? DS.Palette.warning : accent)
                            .monospacedDigit()
                        if !j.time.isEmpty && j.status != "in-progress" && !when.hasPrefix("At ") {
                            Text(LawnBrosLogic.timeLabel(j.time)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                        Spacer(minLength: DS.Space.s)
                        if j.price > 0 {
                            Text(LawnBrosLogic.money(j.price)).font(DS.Typo.bodyEmphasis).monospacedDigit()
                        }
                    }
                    Text(j.customer.nilIfEmpty ?? "(no name)").font(DS.Typo.title).dsLineLimit(2)
                    let detail = [j.service, LawnBrosLogic.shortAddress(j.address)].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !detail.isEmpty {
                        Text(detail).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(a11y(j, when: when))
            .accessibilityHint("Opens the job")

            quickButtons(j, now: now)

            Button { advance(j) } label: {
                Label(j.status == "in-progress" ? "Mark done" : "Start job",
                      systemImage: j.status == "in-progress" ? "checkmark" : "play.fill")
            }
            .buttonStyle(PrimaryButtonStyle(accent: accent))
            .accessibilityHint(j.status == "in-progress" ? "Marks this job done" : "Marks this job in progress")

            if progress.total > 1 || next != nil {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    ProgressView(value: progress.fraction).tint(accent)
                    Text([LBDayPlan.progressText(progress), next.map(thenText)].compactMap { $0?.nilIfEmpty }.joined(separator: " · "))
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, DS.Space.xs)
    }

    @ViewBuilder
    private func quickButtons(_ j: LBJob, now: Date) -> some View {
        let hasPhone = !LawnBrosLogic.digits(j.phone).isEmpty
        let hasAddress = !j.address.trimmingCharacters(in: .whitespaces).isEmpty
        if hasPhone || hasAddress {
            HStack(spacing: DS.Space.s) {
                if hasAddress, let u = LBRouteLogic.appleMapsURL(to: j.address) {
                    Button { openURL(u) } label: { Label("Directions", systemImage: "car").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                }
                if hasPhone, let tpl = LBDayPlan.arrivalTemplate(j, now: now) {
                    let body = LawnBrosLogic.fill(tpl.text, first: LawnBrosLogic.firstName(j.customer),
                                                  service: j.service.lowercased().nilIfEmpty ?? "service")
                    Button {
                        if let u = LawnBrosLogic.smsURL(j.phone, body: body) { openURL(u) }
                    } label: { Label(tpl.label, systemImage: "message").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                        .accessibilityHint("Opens Messages with the text filled in. You press send.")
                }
            }
            .font(DS.Typo.caption)
            .lineLimit(1)
            .tint(accent)
        }
    }

    // MARK: Nothing left today

    private func clearRow(_ p: LBDayPlan.Progress, next: LBJob?) -> some View {
        let title = p.isFinished ? "Done for today" : "Nothing else open today"
        let sub = [p.total > 0 ? LBDayPlan.progressText(p) : "",
                   next.map { "Next: " + LBDayPlan.shortWhen($0) } ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return Group {
            if let next {
                Button { open(.job(next.id)) } label: {
                    ListRow(title: title, subtitle: sub.nilIfEmpty, symbol: p.isFinished ? "checkmark.seal" : "calendar", accent: p.isFinished ? DS.Palette.positive : accent)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the next job")
            } else {
                ListRow(title: title, subtitle: sub.nilIfEmpty, symbol: p.isFinished ? "checkmark.seal" : "calendar", accent: p.isFinished ? DS.Palette.positive : accent)
            }
        }
    }

    // MARK: Helpers

    private func thenText(_ j: LBJob) -> String {
        "then " + LawnBrosLogic.firstName(j.customer.nilIfEmpty ?? "next job") + (LawnBrosLogic.timeLabel(j.time).nilIfEmpty.map { " at " + $0 } ?? "")
    }

    private func a11y(_ j: LBJob, when: String) -> String {
        [when, j.customer.nilIfEmpty ?? "No name", j.service, LawnBrosLogic.shortAddress(j.address),
         j.price > 0 ? LawnBrosLogic.money(j.price) : ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func advance(_ j: LBJob) {
        let next = j.status == "in-progress" ? "completed" : "in-progress"
        if next == "in-progress" { DS.Haptics.tap() }
        Task { await lb.setStatus(j, next) }
    }
}

// MARK: - Row actions

@MainActor
private struct LBJobActions: ViewModifier {
    let job: LBJob
    let accent: Color
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        let lb = LawnBrosStore.shared
        let open = job.isOpen
        let first = LawnBrosLogic.firstName(job.customer)
        let svc = job.service.lowercased().nilIfEmpty ?? "service"
        return content
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if job.status != "completed" && job.status != "cancelled" {
                    Button("Done", systemImage: "checkmark") { Task { await lb.setStatus(job, "completed") } }.tint(accent)
                }
            }
            .swipeActions(edge: .trailing) {
                if job.status == "scheduled" {
                    Button("Start", systemImage: "play.fill") { DS.Haptics.tap(); Task { await lb.setStatus(job, "in-progress") } }
                        .tint(DS.Palette.warning)
                }
                LBStartJobSwipe(job: job, accent: accent)   // job timer + Live Activity
            }
            .contextMenu {
                if open {
                    if job.status == "scheduled" {
                        Button("Start job", systemImage: "play.fill") { Task { await lb.setStatus(job, "in-progress") } }
                    }
                    Button("Mark done", systemImage: "checkmark") { Task { await lb.setStatus(job, "completed") } }
                }
                if !LawnBrosLogic.digits(job.phone).isEmpty {
                    if let u = LawnBrosLogic.telURL(job.phone) { Button("Call", systemImage: "phone") { openURL(u) } }
                    ForEach(LBConst.jobTemplates, id: \.label) { t in
                        Button("Text: " + t.label, systemImage: "message") {
                            if let u = LawnBrosLogic.smsURL(job.phone, body: LawnBrosLogic.fill(t.text, first: first, service: svc)) { openURL(u) }
                        }
                    }
                }
                if !job.address.trimmingCharacters(in: .whitespaces).isEmpty, let u = LBRouteLogic.appleMapsURL(to: job.address) {
                    Button("Directions", systemImage: "car") { openURL(u) }
                }
            }
    }
}

extension View {
    /// Swipe right: Done. Swipe left: Start. Long-press: start / done, call, quick texts, directions.
    func lbJobActions(_ job: LBJob, accent: Color) -> some View { modifier(LBJobActions(job: job, accent: accent)) }
}
