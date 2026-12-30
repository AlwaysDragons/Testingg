import Charts
import SwiftUI

// The five Lawn Bros screens, as List sections (same look as an area's detail screen).

/// A job as one row: time on the left, customer and service, price trailing.
struct LBJobRow: View {
    let job: LBJob
    var showDay = false
    @ScaledMetric(relativeTo: .footnote) private var timeWidth: CGFloat = 64

    static func symbol(_ status: String) -> String {
        switch status {
        case "in-progress": return "circle.lefthalf.filled"
        case "completed": return "checkmark.circle.fill"
        case "cancelled": return "xmark.circle"
        default: return "circle"
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
            Text(showDay ? LawnBrosLogic.dayLabel(job.date) : (LawnBrosLogic.timeLabel(job.time).nilIfEmpty ?? "Any time"))
                .font(DS.Typo.caption).monospacedDigit()
                .foregroundStyle(DS.Palette.secondary)
                .frame(width: timeWidth, alignment: .leading)
            ListRow(title: job.customer.nilIfEmpty ?? "(no name)",
                    subtitle: [job.service, LawnBrosLogic.shortAddress(job.address)].filter { !$0.isEmpty }.joined(separator: " · ").nilIfEmpty,
                    symbol: Self.symbol(job.status),
                    accent: job.status == "completed" ? DS.Palette.positive : (job.status == "in-progress" ? DS.Palette.warning : DS.Palette.secondary),
                    isDone: job.status == "cancelled") {
                VStack(alignment: .trailing, spacing: DS.Space.xxs) {
                    if job.price > 0 { RowValue(text: LawnBrosLogic.money(job.price)) }
                    if job.status == "in-progress" {
                        LBBadge(text: "Working", color: DS.Palette.warning)
                    } else if !showDay && LBDayPlan.isLate(job, now: Date()) && job.date == LawnBrosLogic.day(Date()) {
                        LBBadge(text: "Late", color: DS.Palette.warning)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A season-plan task with its date and a local done flag.
struct LBTaskRow: View {
    let task: LBSeasonTask
    let accent: Color
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        let done = lb.tasksDone.contains(task.key)
        let late = !done && task.date < lb.today
        Button { withAnimation(DS.Motion.quick) { lb.toggleTask(task) } } label: {
            ListRow(title: task.title,
                    subtitle: LawnBrosLogic.dayLabel(task.date) + " · " + task.brand + (late ? " · overdue" : ""),
                    symbol: done ? "checkmark.circle.fill" : "circle",
                    accent: done ? accent : (late ? DS.Palette.warning : DS.Palette.secondary),
                    isDone: done)
        }
        .buttonStyle(.plain)
        .contextMenu { Text(task.detail) }
        .accessibilityHint(task.detail)
    }
}

// MARK: - Today

struct LBTodaySections: View {
    let accent: Color
    @Binding var tab: LBTab
    let open: (LBSheet) -> Void
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        let t = lb.today
        let todays = LawnBrosLogic.jobs(on: t, lb.jobs)
        let week = lb.jobs.filter { $0.isActive && $0.date >= t && $0.date <= LawnBrosLogic.addDays(t, 6) }
        let month = String(t.prefix(7))
        let earned = lb.jobs.filter { $0.status == "completed" && $0.date.prefix(7) == month }.reduce(0) { $0 + $1.price }
        let booked = lb.jobs.filter { $0.isActive && $0.status != "completed" && $0.date >= t && $0.date.prefix(7) == month }.reduce(0) { $0 + $1.price }
        let upcoming = Array(lb.jobs.filter { $0.isActive && $0.date > t && $0.status != "completed" }.sorted(by: LawnBrosLogic.byTime).prefix(4))
        let health = LawnBrosLogic.scraperHealth(lb.runs)
        let nextUp = LBSeasonTask.all.first { $0.date > LawnBrosLogic.addDays(t, 7) }

        Section {
            HStack(alignment: .top, spacing: DS.Space.m) {
                StatView(value: "\(todays.count)", label: todays.count == 1 ? "Job today" : "Jobs today", secondary: "\(week.count) this week")
                    .frame(maxWidth: .infinity, alignment: .leading)
                StatView(value: LawnBrosLogic.money(earned), label: "Earned in " + Date().formatted(.dateTime.month(.abbreviated)),
                         secondary: booked > 0 ? LawnBrosLogic.money(booked) + " more booked" : nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, DS.Space.xs)
        }
        .listRowBackground(DS.Palette.surface)

        LBUpNextSection(accent: accent, open: open)   // next job today, big, with Directions / On my way / Start (LawnBrosDayPlanViews)
        LBWeatherSection(day: t, accent: accent, showUpcoming: true)   // weather check (LawnBrosWeatherViews)
        LBSocialTodayRow(tab: $tab)   // this week's social posts, when any (LawnBrosSocialViews)
        LBOwedTodayRow(tab: $tab)     // completed jobs answered "Not yet" (LawnBrosPipelineViews)

        if health.level == "bad" {
            Section {
                Button { tab = .leads } label: {
                    ListRow(title: "Nextdoor scraper: " + health.title, subtitle: health.message, symbol: "exclamationmark.triangle", accent: DS.Palette.warning)
                }
                .buttonStyle(.plain)
            }
            .listRowBackground(DS.Palette.surface)
        }

        Section {
            if todays.isEmpty {
                // Names the next booked job, so an empty day still says what's coming.
                let next = LBDayPlan.nextDayJob(lb.jobs, after: t)
                Text("No jobs today." + (next.map { " Next: " + LBDayPlan.shortWhen($0) + "." } ?? ""))
                    .font(DS.Typo.body).foregroundStyle(DS.Palette.secondary)
            }
            ForEach(todays) { j in Button { open(.job(j.id)) } label: { LBJobRow(job: j) }.buttonStyle(.plain).lbJobActions(j, accent: accent) }
        } header: { SectionHeader(title: "Today", actionTitle: "All jobs") { tab = .jobs } }
        .listRowBackground(DS.Palette.surface)

        // Route day: today's jobs (plus any extras) in driving order.
        Section {
            Button { open(.routeDay) } label: {
                ListRow(title: "Route day",
                        subtitle: todays.isEmpty ? "Plan stops in driving order" : "\(todays.filter(\.isActive).count) stop\(todays.filter(\.isActive).count == 1 ? "" : "s") today in driving order",
                        symbol: "map", accent: accent)
            }
            .buttonStyle(.plain)
        }
        .listRowBackground(DS.Palette.surface)

        if !upcoming.isEmpty {
            Section {
                ForEach(upcoming) { j in Button { open(.job(j.id)) } label: { LBJobRow(job: j, showDay: true) }.buttonStyle(.plain).lbJobActions(j, accent: accent) }
            } header: { SectionHeader(title: "Coming up") }
            .listRowBackground(DS.Palette.surface)
        }

        let web = Array(lb.prioritizedNewQuotes.prefix(3))
        let nd = Array(lb.prioritizedOpenLeads.prefix(max(0, 3 - min(3, web.count))))
        if !web.isEmpty || !nd.isEmpty {
            Section {
                // One visible control per row: call / text live in the long-press menu and a leading swipe.
                ForEach(web) { q in
                    Button { open(.quote(q.id)) } label: { LBWebLeadRow(quote: q) }.buttonStyle(.plain)
                        .lbContactActions(phone: q.phone, text: LBLeadLogic.leadText(q))
                }
                ForEach(nd) { l in
                    Button { open(.nextdoor(l.key)) } label: { LBNextdoorRow(lead: l) }.buttonStyle(.plain)
                        .lbContactActions(phone: l.phone, text: LBLeadLogic.leadText(l))
                }
            } header: {
                SectionHeader(title: "Waiting on you", actionTitle: "All leads (\(lb.newQuotes.count + lb.openLeads.count))") { tab = .leads }
            }
            .listRowBackground(DS.Palette.surface)
        }

        // Contacted / quoted leads gone quiet 2+ days: one tap to a filled-in follow-up text.
        LBFollowUpSection(items: lb.followUps, open: open)

        // Season plan split into Overdue / This week / Later (each section only when it has tasks).
        let groups = DueBuckets.seasonGroups(LBSeasonTask.all, done: lb.tasksDone, today: t)
        if DueBuckets.Bucket.allCases.allSatisfy({ groups.items($0).isEmpty }) {
            Section {
                Text("Nothing due this week.").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary)
            } header: { SectionHeader(title: "Season plan") } footer: {
                if let nextUp { Text("Next: \(nextUp.title) (\(LawnBrosLogic.dayLabel(nextUp.date))).") }
            }
            .listRowBackground(DS.Palette.surface)
        } else {
            SeasonPlanBucketSections(groups: groups, accent: accent)
        }
    }
}

// MARK: - Leads

struct LBWebLeadRow: View {
    let quote: LBQuote
    @MainActor private var flags: LBLocalLeads { LBLocalLeads.shared }
    var body: some View {
        let test = flags.isTest(quote)
        let stage = LBLeadLogic.stage(quote)
        // Name and address wrap to two lines instead of cutting off.
        LBWrapRow(title: quote.name.nilIfEmpty ?? "(no name)",
                  subtitle: [quote.services.nilIfEmpty ?? "No service listed", LawnBrosLogic.shortAddress(quote.address), LawnBrosLogic.ago(quote.timestamp)]
                      .filter { !$0.isEmpty }.joined(separator: " · "),
                  symbol: "globe", dimmed: test) {
            LBBadge(text: test ? "Test" : stage.label, color: test ? DS.Palette.secondary : stage.color)
        }
    }
}

struct LBNextdoorRow: View {
    let lead: LBNextdoorLead
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }
    var body: some View {
        let test = LBLocalLeads.shared.isTest(lead)
        let stage = lb.stage(lead)
        // Open leads show how long they've waited; the rest show their stage.
        let tag = stage == .new ? LawnBrosLogic.leadTag(lead, localDone: lb.localDone) : stage.label
        LBWrapRow(title: lead.author.nilIfEmpty ?? "Neighbor",
                  subtitle: [String((lead.services.nilIfEmpty ?? lead.intent).prefix(60)), lead.location].filter { !$0.isEmpty }.joined(separator: " · ").nilIfEmpty,
                  symbol: "house", dimmed: test) {
            LBBadge(text: test ? "Test" : tag, color: test ? DS.Palette.secondary : stage.color)
        }
    }
}

struct LBLeadsSections: View {
    let query: String
    let accent: Color
    let open: (LBSheet) -> Void
    @AppStorage("lawnbros.leadSeg") private var seg = "nd"
    @AppStorage("lawnbros.leadFilter") private var filter = "open"
    /// "newest" (latest request / contact / quote / open first, the default) or "priority".
    @AppStorage("lawnbros.leadSort") private var sort = "newest"
    @State private var showHandled = false
    @MainActor private var recents: LBRecents { LBRecents.shared }

    private var newest: Bool { sort != "priority" }
    private var sortTitle: String { newest ? "Newest first" : "By priority" }
    private func toggleSort() {
        DS.Haptics.selection()
        withAnimation(DS.Motion.quick) { sort = newest ? "priority" : "newest" }
    }
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    /// Name, address, phone (any format) and the other text.
    private func matches(name: String, address: String, phone: String, _ extra: [String]) -> Bool {
        LBRecency.matches(query, name: name, address: address, phone: phone, extra: extra)
    }

    var body: some View {
        Section {
            Picker("Source", selection: $seg) {
                Text("Nextdoor" + (lb.openLeads.isEmpty ? "" : " \(lb.openLeads.count)")).tag("nd")
                Text("Website" + (lb.newQuotes.isEmpty ? "" : " \(lb.newQuotes.count)")).tag("web")
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: DS.Space.xs, bottom: 0, trailing: DS.Space.xs))
        }
        pipeline
        LBTestSuggestionSection()
        if seg == "web" { website } else { nextdoor }
    }

    /// Stage counts for the source on screen. On Website, tapping a stage filters the list to it.
    @ViewBuilder private var pipeline: some View {
        let flags = LBLocalLeads.shared
        if seg == "web" {
            LBPipelineSection(summary: LBPipeline.summary(quotes: lb.quotes, testIds: flags.testIds), accent: accent,
                              selected: LBLeadStage.allCases.first { LBLeadLogic.quoteStatus(for: $0) == filter },
                              onSelect: { s in filter = s.map { LBLeadLogic.quoteStatus(for: $0) } ?? "open" })
        } else {
            LBPipelineSection(summary: LBPipeline.summary(leads: lb.leads, localDone: lb.localDone, quoted: flags.quoted, testIds: flags.testIds),
                              accent: accent)
        }
    }

    /// A lead row: tap opens it; call and text sit on the row (they open Phone / Messages, you press send);
    /// swipe to mark or unmark it as a test.
    @MainActor private func leadRow<Row: View>(id: String, phone: String, text: String, open: @escaping () -> Void, @ViewBuilder row: () -> Row) -> some View {
        let test = LBLocalLeads.shared.testIds.contains(id)
        let label = row()
        return HStack(spacing: DS.Space.s) {
            Button(action: open) { label }.buttonStyle(.plain)
            LBCallTextButtons(phone: phone, text: text)
        }
        .swipeActions(edge: .trailing) {
            Button(test ? "Not a test" : "Test", systemImage: "testtube.2") {
                withAnimation(DS.Motion.quick) { LBLocalLeads.shared.setTest(id, !test) }
            }
            .tint(DS.Palette.secondary)
        }
    }

    @ViewBuilder private var website: some View {
        let ranked = LBLeadLogic.sorted(lb.quotes, testIds: LBLocalLeads.shared.testIds).filter { q in
            let s = q.status
            if filter == "open" && !["new", "contacted", "quoted"].contains(s) { return false }
            if filter != "open" && filter != "all" && s != filter { return false }
            return matches(name: q.name, address: q.address, phone: q.phone, [q.services, q.notes])
        }
        let list = newest ? LBRecency.newestFirst(ranked) { LBRecency.activity($0, touched: recents.touched(.quote, $0.id)) } : ranked
        Section {
            Picker("Show", selection: $filter) {
                Text("Open").tag("open")
                ForEach(LBConst.leadStatuses) { Text($0.label).tag($0.id) }
                Text("All").tag("all")
            }
            .pickerStyle(.menu)
            if list.isEmpty { EmptyState(symbol: "tray", title: "No leads here", message: "Website quote requests land here.") }
            ForEach(list) { q in
                leadRow(id: LBLeadLogic.id(quote: q), phone: q.phone, text: LBLeadLogic.leadText(q), open: { open(.quote(q.id)) }) { LBWebLeadRow(quote: q) }
            }
        } header: { SectionHeader(title: "\(list.count) lead\(list.count == 1 ? "" : "s")", actionTitle: sortTitle, action: toggleSort) }
        .listRowBackground(DS.Palette.surface)
    }

    @ViewBuilder private var nextdoor: some View {
        let flags = LBLocalLeads.shared
        let ranked = LBLeadLogic.sorted(lb.leads, localDone: lb.localDone, quoted: flags.quoted, testIds: flags.testIds)
            .filter { matches(name: $0.author, address: $0.location, phone: $0.phone, [$0.services, $0.content]) }
        let all = newest ? LBRecency.newestFirst(ranked) { LBRecency.activity($0, touched: recents.touched(.nextdoor, $0.key)) } : ranked
        let open = all.filter { !LawnBrosLogic.isHandled($0, localDone: lb.localDone) && !flags.isTest($0) }
        let done = all.filter { LawnBrosLogic.isHandled($0, localDone: lb.localDone) && !flags.isTest($0) }
        let tests = all.filter { flags.isTest($0) }
        let h = LawnBrosLogic.scraperHealth(lb.runs)
        Section {
            ListRow(title: "Nextdoor scraper: " + h.title,
                    subtitle: [h.message.nilIfEmpty, h.lastChecked.map { "checked " + $0 }].compactMap { $0 }.joined(separator: " · ").nilIfEmpty,
                    symbol: h.level == "ok" ? "checkmark.circle" : (h.level == "wait" ? "clock" : "exclamationmark.triangle"),
                    accent: h.level == "ok" ? DS.Palette.positive : (h.level == "wait" ? DS.Palette.secondary : DS.Palette.warning))
        }
        .listRowBackground(DS.Palette.surface)
        Section {
            if open.isEmpty { EmptyState(symbol: "house", title: "No open Nextdoor leads", message: "New posts from the scraper show up here.") }
            ForEach(open) { l in ndRow(l) }
        } header: { SectionHeader(title: "Open", actionTitle: open.isEmpty ? nil : sortTitle, action: toggleSort) }
        .listRowBackground(DS.Palette.surface)
        if !done.isEmpty {
            Section {
                DisclosureGroup("Handled (\(done.count))", isExpanded: $showHandled) {
                    ForEach(done) { l in ndRow(l) }
                }
                .font(DS.Typo.body)
            }
            .listRowBackground(DS.Palette.surface)
        }
        if !tests.isEmpty {
            Section {
                ForEach(tests) { l in ndRow(l) }
            } header: { SectionHeader(title: "Test leads (\(tests.count))") } footer: { Text("Not counted anywhere. Swipe a lead to change it.") }
            .listRowBackground(DS.Palette.surface)
        }
    }

    @MainActor private func ndRow(_ l: LBNextdoorLead) -> some View {
        leadRow(id: LBLeadLogic.id(lead: l), phone: l.phone, text: LBLeadLogic.leadText(l), open: { self.open(.nextdoor(l.key)) }) { LBNextdoorRow(lead: l) }
    }
}

// MARK: - Jobs

struct LBJobsSections: View {
    let query: String
    let accent: Color
    let open: (LBSheet) -> Void
    /// "recent" (newest first: last opened here, else the job's day; the default), "upcoming", "past" or "all".
    @AppStorage("lawnbros.jobView") private var view = "recent"
    @State private var day: String?
    @MainActor private var recents: LBRecents { LBRecents.shared }
    @State private var confirmPastDone = false
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    /// Days in the order the list shows them.
    static func dayOrder(_ list: [LBJob]) -> [String] {
        var seen = Set<String>()
        return list.compactMap { seen.insert($0.date).inserted ? $0.date : nil }
    }

    var body: some View {
        let t = lb.today
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let recentView = day == nil && view == "recent"
        let base = day.map { LawnBrosLogic.allJobs(on: $0, lb.jobs) }
            ?? (recentView ? LBRecency.newestFirst(lb.jobs) { LBRecency.activity($0, touched: recents.touched(.job, $0.id)) }
                           : LawnBrosLogic.jobList(lb.jobs, view: view, today: t))
        let list = base.filter { j in
            q.isEmpty || LBRecency.matches(q, name: j.customer, address: j.address, phone: j.phone, extra: [j.service, j.notes])
        }
        let recentList = Array(list.prefix(q.isEmpty ? 40 : 100))
        let overdue = LawnBrosLogic.overdueOpen(lb.jobs, today: t)
        let groups = Dictionary(grouping: list, by: \.date)
        let order = Self.dayOrder(list)

        Section {
            Picker("Jobs", selection: $view) {
                Text("Recent").tag("recent"); Text("Upcoming").tag("upcoming"); Text("Past").tag("past"); Text("All").tag("all")
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: DS.Space.xs, bottom: 0, trailing: DS.Space.xs))
            .onChange(of: view) { _, _ in day = nil }
        }
        Section {
            LBDayStrip(jobs: lb.jobs, today: t, accent: accent, selected: $day)
        } footer: { if day != nil { Text("Showing one day. Tap it again for the full list.") } }
        .listRowBackground(DS.Palette.surface)
        if day == nil && (view == "upcoming" || view == "recent") && !overdue.isEmpty {
            Section {
                Button { confirmPastDone = true } label: {
                    ListRow(title: "\(overdue.count) past job\(overdue.count == 1 ? " is" : "s are") still open", subtitle: "Mark them done", symbol: "clock.badge.exclamationmark", accent: DS.Palette.warning)
                }
                .buttonStyle(.plain)
                .confirmationDialog("Mark \(overdue.count) past job\(overdue.count == 1 ? "" : "s") as done?", isPresented: $confirmPastDone, titleVisibility: .visible) {
                    Button("Mark done") { Task { await lb.markPastDone() } }
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
        if order.isEmpty {
            Section { EmptyState(symbol: "calendar", title: "No jobs here", message: "Add one with the plus button.") }
                .listRowBackground(DS.Palette.surface)
        }
        if recentView && !recentList.isEmpty {
            // Newest first in one list: the jobs you opened or saved last, then by day.
            Section {
                ForEach(recentList) { j in jobButton(j, showDay: true) }
            } header: { SectionHeader(title: "Newest first") }
            .listRowBackground(DS.Palette.surface)
        }
        ForEach(recentView ? [] : order, id: \.self) { d in
            let js = groups[d] ?? []
            let sum = js.filter(\.isActive).reduce(0) { $0 + $1.price }
            Section {
                ForEach(js) { j in jobButton(j, showDay: false) }
            } header: {
                SectionHeader(title: LawnBrosLogic.dayLabel(d) + " · \(js.count) job\(js.count == 1 ? "" : "s")" + (sum > 0 ? " · " + LawnBrosLogic.money(sum) : ""))
            }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

extension LBJobsSections {
    /// A job row: tap opens it, swipe right marks it done.
    @MainActor func jobButton(_ j: LBJob, showDay: Bool) -> some View {
        Button { open(.job(j.id)) } label: { LBJobRow(job: j, showDay: showDay) }
            .buttonStyle(.plain)
            .lbJobActions(j, accent: accent)   // swipe Done / Start, long-press call, texts, directions
    }
}

// MARK: - Customers

struct LBCustomersSections: View {
    let query: String
    let accent: Color
    let open: (LBSheet) -> Void
    @State private var seg = "all"
    @State private var sort = "recent"
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = lb.customers.filter { c in LBRecency.matches(q, name: c.name, address: c.address, phone: c.phone, extra: c.services) }
        let rebook = LawnBrosLogic.rebookList(all)
        let sorted: [LBCustomer] = {
            switch sort {
            case "spent": return all.sorted { $0.spent > $1.spent }
            case "name": return all.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            default:
                // Newest first: opened / quoted here last, then the latest visit.
                let byDay = all.sorted { ($0.next.isEmpty ? $0.last : $0.next) > ($1.next.isEmpty ? $1.last : $1.next) }
                return LBRecency.newestFirst(byDay) { LBRecents.shared.touched(.customer, $0.key) }
            }
        }()

        Section {
            Picker("Customers", selection: $seg) {
                Text("All").tag("all")
                Text("Rebook" + (rebook.isEmpty ? "" : " \(rebook.count)")).tag("rebook")
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: DS.Space.xs, bottom: 0, trailing: DS.Space.xs))
        }
        if seg == "rebook" {
            Section {
                if rebook.isEmpty { EmptyState(symbol: "arrow.triangle.2.circlepath", title: "Nobody to rebook", message: "Repeat customers show up here after their first finished job.") }
                ForEach(rebook) { c in
                    HStack(spacing: DS.Space.s) {
                        Button { open(.customer(c.key)) } label: {
                            LBWrapRow(title: c.name.nilIfEmpty ?? LawnBrosLogic.formatPhone(c.phone),
                                      subtitle: "Last " + LawnBrosLogic.dayLabel(c.last) + " · \(c.visits) visit\(c.visits == 1 ? "" : "s")" + (c.next.isEmpty ? "" : " · next " + LawnBrosLogic.dayLabel(c.next)),
                                      symbol: "arrow.triangle.2.circlepath", accent: c.due ? DS.Palette.warning : DS.Palette.secondary) {
                                if c.due { LBBadge(text: "Due", color: DS.Palette.warning) }
                            }
                        }
                        .buttonStyle(.plain)
                        // "Book again" text, filled in for this customer; you press send in Messages.
                        LBCallTextButtons(phone: c.phone, text: LBLeadLogic.rebookText(c), showCall: false)
                    }
                }
            } header: { SectionHeader(title: "Rebook") } footer: {
                Text("Repeat customers, not marked one-time. Due means nothing booked and the last visit was 30+ days ago. The text button opens Messages with a rebook note filled in.")
            }
            .listRowBackground(DS.Palette.surface)
        } else {
            Section {
                Picker("Sort", selection: $sort) {
                    Text("Recent").tag("recent"); Text("Top spend").tag("spent"); Text("A–Z").tag("name")
                }
                .pickerStyle(.menu)
                if sorted.isEmpty { EmptyState(symbol: "person.2", title: "No customers yet", message: "Customers show up here once you add jobs.") }
                ForEach(sorted) { c in
                    Button { open(.customer(c.key)) } label: {
                        ListRow(title: c.name.nilIfEmpty ?? LawnBrosLogic.formatPhone(c.phone),
                                subtitle: [c.services.prefix(2).joined(separator: ", "), LawnBrosLogic.shortAddress(c.address)].filter { !$0.isEmpty }.joined(separator: " · ").nilIfEmpty,
                                symbol: "person") {
                            RowValue(text: LawnBrosLogic.money(c.spent))
                        }
                    }
                    .buttonStyle(.plain)
                }
            } header: { SectionHeader(title: "\(sorted.count) customer\(sorted.count == 1 ? "" : "s")") }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

// MARK: - Money (profit by season)

struct LBMoneySections: View {
    let accent: Color
    /// Opens a job from "Still owed".
    var open: (LBSheet) -> Void = { _ in }
    @State private var year = String(Calendar.current.component(.year, from: Date()))
    @State private var selectedMonth: String?
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    private struct Bar: Identifiable { var month: String; var earned: Double; var jobs: Int; var id: String { month } }

    var body: some View {
        let t = lb.today
        let s = LawnBrosLogic.season(year, jobs: lb.jobs, today: t)
        let prev = LawnBrosLogic.season(String((Int(year) ?? 0) - 1), jobs: lb.jobs, today: t)
        let bars = s.months.enumerated().map { Bar(month: Self.months[$0.offset], earned: $0.element.earned, jobs: $0.element.jobs) }
        let sel = bars.first { $0.month == selectedMonth }

        Section {
            Picker("Season", selection: $year) {
                ForEach(LawnBrosLogic.seasons(lb.jobs), id: \.self) { Text($0 + " season").tag($0) }
            }
            .pickerStyle(.menu)
            // "Profit" only once costs are logged; before that it's what was earned (calling it profit overstates it).
            StatView(value: LawnBrosLogic.money(s.costs > 0 ? s.profit : s.earned), label: (s.costs > 0 ? "Profit " : "Earned ") + year,
                     secondary: s.costs > 0 ? LawnBrosLogic.money(s.earned) + " earned − " + LawnBrosLogic.money(s.costs) + " costs" : "No costs logged yet")
                .padding(.vertical, DS.Space.xs)
        }
        .listRowBackground(DS.Palette.surface)

        LBOwedSection(accent: accent, open: open)
        LBGoalSection(year: year, season: s, accent: accent)

        Section {
            ListRow(title: "Jobs done", subtitle: "\(Int(s.hours.rounded())) hours logged") { RowValue(text: "\(s.done)") }
            ListRow(title: "Booked ahead", subtitle: "\(SiriSpeech.count(s.ahead, "job")) scheduled") { RowValue(text: LawnBrosLogic.money(s.booked)) }
            ListRow(title: "Per hour", subtitle: "From each job's minutes on site") { RowValue(text: s.perHour > 0 ? LawnBrosLogic.money(s.perHour) + "/hr" : "—") }
            ListRow(title: "Average job") { RowValue(text: s.done > 0 ? LawnBrosLogic.money(s.average) : "—") }
            if prev.earned > 0 {
                ListRow(title: "vs \(prev.year) season", subtitle: LawnBrosLogic.money(prev.earned) + " earned, " + SiriSpeech.count(prev.done, "job")) {
                    RowValue(text: "\(Int(((s.earned + s.booked) / prev.earned * 100).rounded()))%")
                }
            }
        } header: { SectionHeader(title: "Season " + year) }
        .listRowBackground(DS.Palette.surface)

        Section {
            if s.earned == 0 {
                Text("Nothing earned in \(year) yet.").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary)
            } else {
                Text(sel.map { "\($0.month): \(LawnBrosLogic.money($0.earned)) · \($0.jobs) job\($0.jobs == 1 ? "" : "s")" } ?? "Tap a month for its total")
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                Chart(bars) { b in
                    BarMark(x: .value("Month", b.month), y: .value("Earned", b.earned))
                        .foregroundStyle(accent.opacity(sel == nil || sel?.month == b.month ? 1 : 0.4))
                }
                .chartXSelection(value: $selectedMonth)
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in AxisGridLine().foregroundStyle(DS.Palette.secondary.opacity(0.15)); AxisValueLabel() } }
                .frame(height: 160)
                .accessibilityLabel("Earned by month in \(year)")
            }
            ForEach(bars.filter { $0.earned > 0 }) { b in
                ListRow(title: b.month, subtitle: "\(b.jobs) job\(b.jobs == 1 ? "" : "s")") { RowValue(text: LawnBrosLogic.money(b.earned)) }
            }
        } header: { SectionHeader(title: "Earned by month") }
        .listRowBackground(DS.Palette.surface)

        if !s.byService.isEmpty {
            Section {
                ForEach(Array(s.byService.enumerated()), id: \.offset) { _, row in
                    ListRow(title: row.0, subtitle: "\(Int((row.1 / max(s.earned, 1) * 100).rounded()))% of earned") { RowValue(text: LawnBrosLogic.money(row.1)) }
                }
            } header: { SectionHeader(title: "By service") }
            .listRowBackground(DS.Palette.surface)
        }
        if !s.topCustomers.isEmpty {
            Section {
                ForEach(Array(s.topCustomers.enumerated()), id: \.offset) { _, c in
                    ListRow(title: c.0, subtitle: "\(c.2) job\(c.2 == 1 ? "" : "s")") { RowValue(text: LawnBrosLogic.money(c.1)) }
                }
            } header: { SectionHeader(title: "Top customers") }
            .listRowBackground(DS.Palette.surface)
        }
    }
}
