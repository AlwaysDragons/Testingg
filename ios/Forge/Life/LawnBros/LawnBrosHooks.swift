import SwiftUI

// The small pieces other screens show (each hooked in with one line): today's Lawn Bros jobs and
// due season-plan tasks on Today, Lawn Bros matches in Search, and the refresh + lead alerts.
// All of them stay hidden unless the Lawn Bros section is signed in.

/// Today's Lawn Bros jobs (marked "Lawn Bros") and season-plan tasks that are due, on the Today tab.
struct LawnBrosTodaySection: View {
    @Environment(LifeStore.self) private var store
    @State private var sheet: LBSheet?
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    private var area: Area? { store.areas.first(where: LawnBrosView.handles) }
    private var accent: Color { DS.Palette.area(hex: area?.color, kind: area?.kind ?? "custom") }

    var body: some View {
        if lb.isSignedIn {
            let jobs = LawnBrosLogic.jobs(on: lb.today, lb.jobs)
            let tasks = Array(LawnBrosLogic.seasonDue(LBSeasonTask.all, done: lb.tasksDone, today: lb.today).prefix(3))
            if !jobs.isEmpty || !tasks.isEmpty {
                Section {
                    ForEach(jobs) { j in
                        Button { sheet = .job(j.id) } label: { LBTodayJobRow(job: j, accent: accent) }.buttonStyle(.plain)
                    }
                    ForEach(tasks) { t in LBTaskRow(task: t, accent: accent) }
                    if let area {
                        NavigationLink { LawnBrosView(area: area) } label: {
                            Text("Open Lawn Bros").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary)
                        }
                    }
                } header: { SectionHeader(title: "Lawn Bros") }
                .listRowBackground(DS.Palette.surface)
                .sheet(item: $sheet) { s in LBSheetView(sheet: s, accent: accent).tint(accent) }
            }
        }
    }
}

/// A job in the Today list: time, then customer, marked as Lawn Bros.
private struct LBTodayJobRow: View {
    let job: LBJob
    let accent: Color
    @ScaledMetric(relativeTo: .footnote) private var timeWidth: CGFloat = 64

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
            Text(LawnBrosLogic.timeLabel(job.time).nilIfEmpty ?? "Any time")
                .font(DS.Typo.caption).monospacedDigit()
                .foregroundStyle(DS.Palette.secondary)
                .frame(width: timeWidth, alignment: .leading)
            ListRow(title: job.customer.nilIfEmpty ?? "Job",
                    subtitle: (["Lawn Bros", job.service].filter { !$0.isEmpty }).joined(separator: " · "),
                    symbol: LBJobRow.symbol(job.status),
                    accent: accent, isDone: job.status == "completed")
        }
        .accessibilityElement(children: .combine)
    }
}

/// Lawn Bros jobs, customers and leads that match the search (searched on this phone).
struct LawnBrosSearchSection: View {
    let query: String
    @Environment(LifeStore.self) private var store
    @State private var sheet: LBSheet?
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    private var accent: Color {
        let a = store.areas.first(where: LawnBrosView.handles)
        return DS.Palette.area(hex: a?.color, kind: a?.kind ?? "custom")
    }

    var body: some View {
        if lb.isSignedIn, query.trimmingCharacters(in: .whitespaces).count >= 2 {
            let hits = LawnBrosLogic.search(query, jobs: lb.jobs, customers: lb.customers, leads: lb.leads, quotes: lb.quotes)
            if !hits.isEmpty {
                Section {
                    ForEach(hits) { h in
                        Button { sheet = Self.sheet(for: h) } label: {
                            ListRow(title: h.title, subtitle: h.subtitle.nilIfEmpty, symbol: Self.symbol(h.kind))
                        }
                        .buttonStyle(.plain)
                    }
                } header: { SectionHeader(title: "Lawn Bros") }
                .listRowBackground(DS.Palette.surface)
                .sheet(item: $sheet) { s in LBSheetView(sheet: s, accent: accent).tint(accent) }
            }
        }
    }

    static func sheet(for h: LawnBrosLogic.SearchHit) -> LBSheet {
        switch h.kind {
        case "job": return .job(h.id)
        case "customer": return .customer(h.id)
        case "lead": return .nextdoor(h.id)
        default: return .quote(h.id)
        }
    }

    static func symbol(_ kind: String) -> String {
        ["job": "calendar", "customer": "person", "lead": "house", "quote": "globe"][kind] ?? "circle"
    }
}

/// Loads Lawn Bros on launch and when the app comes forward, then updates the lead alerts.
private struct LawnBrosRefresh: ViewModifier {
    @Environment(LifeStore.self) private var store
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .task { await run() }
            .onChange(of: phase) { _, new in if new == .active { Task { await run() } } }
    }

    @MainActor private func run() async {
        let lb = LawnBrosStore.shared
        guard lb.isSignedIn else { return }
        await lb.refresh()
        await lb.scheduleAlerts(settings: store.settings)
    }
}

extension View {
    /// Keeps the Lawn Bros section fresh (only while it's signed in).
    func lawnBrosRefresh() -> some View { modifier(LawnBrosRefresh()) }
}
