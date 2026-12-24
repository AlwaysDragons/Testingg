import SwiftUI

// Home's customizable cards: the card view (small or wide), where each card's numbers come from,
// and the per-card options pages in Edit Home. Logic lives in HomeCards.swift.

/// One Home card: icon + name, one hero number, one line. Wide adds the line under the number and a sparkline.
struct HomeCardView: View {
    let symbol: String
    let title: String
    let accent: Color
    let card: HomeCards.Card
    var wide = false

    private var hero: Summaries.Hero { card.hero }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Image(systemName: symbol).font(.body.weight(DS.symbolWeight)).foregroundStyle(accent)
                Text(title).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                Spacer(minLength: 0)
                if hero.status == .overdue { StatusDot(color: DS.Palette.critical).accessibilityLabel("Overdue") }
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    if wide {
                        HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                            Text(hero.value).font(DS.Typo.hero).lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
                            Text(hero.label).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                        }
                        if let s = hero.secondary, s != hero.label {
                            Text(s).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                        }
                    } else {
                        Text(hero.value).font(DS.Typo.hero).lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
                        Text(hero.secondary ?? hero.label).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let p = hero.progress {
                    ProgressRing(progress: max(p, 0.001), accent: hero.status == .behind ? DS.Palette.warning : accent, lineWidth: 5, size: 30)
                }
            }
            if wide, card.spark.count > 1, card.spark.contains(where: { $0 != 0 }) {
                TrendLine(values: card.spark, accent: accent)
            } else if !wide, hero.progress == nil, hero.trend.count > 1 {
                TrendLine(values: hero.trend, accent: accent)
            }
        }
        .frame(minHeight: wide ? nil : 128, alignment: .topLeading)
        .dsCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(hero.value) \(hero.label)" + (hero.secondary.map { ", " + $0 } ?? ""))
    }
}

/// Where the numbers on Home's cards come from (the stores already loaded; nothing fetched here).
@MainActor
enum HomeCardSource {
    /// An area card: locked areas say so; the Lawn Bros area on Automatic shows today's jobs and leads.
    static func card(for area: Area, store: LifeStore, model: AppModel, habits: HabitsStore, lock: AreaLock) -> HomeCards.Card {
        if !lock.isOpen(area) { return HomeCards.Card(hero: Summaries.Hero(value: "–", label: "locked")) }
        let choice = HomeCards.choice(area.config)
        if choice.show == .auto, LawnBrosView.handles(area) { return HomeWidget.lawnBros.card(lawnBrosInputs()) }
        let gym = area.kind == "gym" ? (model.analysis.workoutsThisWeek, GymTarget.effective(config: area.config, trainingDays: model.trainingDays).value) : nil
        let data = store.data(for: area, gym: gym, readiness: area.kind == "gym" ? model.trustedReadiness?.score : nil)
        return HomeCards.content(data, choice: choice, streaks: Array(habits.streaks.values))
    }

    /// Lawn Bros numbers only (signed in, today's jobs, leads waiting).
    static func lawnBrosInputs() -> HomeWidget.Inputs {
        let lb = LawnBrosStore.shared
        var i = HomeWidget.Inputs()
        i.lawnBrosSignedIn = lb.isSignedIn
        if lb.isSignedIn {
            i.lawnBrosJobsToday = LawnBrosLogic.jobs(on: lb.today, lb.jobs).count
            i.lawnBrosLeads = lb.openLeads.count + lb.newQuotes.count
        }
        return i
    }
}

/// Edit Home → an area card: what it shows and how big it is, with a live preview.
struct AreaCardOptions: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(HabitsStore.self) private var habits
    @Environment(AreaLock.self) private var areaLock
    let areaId: UUID

    var body: some View {
        Group {
            if let area = store.area(areaId) {
                form(area)
            } else {
                EmptyState(symbol: "square.dashed", title: "Area not found", message: "It may have been deleted.")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func form(_ area: Area) -> some View {
        let choice = HomeCards.choice(area.config)
        let metrics = HomeCards.metricNames(store.metrics(in: area))
        let accent = DS.Palette.area(hex: area.color, kind: area.kind)
        return List {
            Section {
                let card = HomeCardSource.card(for: area, store: store, model: model, habits: habits, lock: areaLock)
                HomeCardView(symbol: area.symbol, title: area.name, accent: accent, card: card, wide: choice.size == .wide)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } header: { SectionHeader(title: "Preview") }

            Section {
                Picker("Shows", selection: Binding(get: { choice.show }, set: { show in
                    var c = choice
                    c.show = show
                    if show == .metric, c.metric == nil { c.metric = metrics.first }
                    save(area, c)
                })) {
                    ForEach(HomeCards.Show.allCases.filter { $0 != .metric || !metrics.isEmpty }) { Text($0.title).tag($0) }
                }
                if choice.show == .metric, !metrics.isEmpty {
                    Picker("Metric", selection: Binding(get: { choice.metric ?? metrics[0] }, set: { name in
                        var c = choice
                        c.metric = name
                        save(area, c)
                    })) {
                        ForEach(metrics, id: \.self) { Text(MetricNames.name($0)).tag($0) }
                    }
                }
                Picker("Size", selection: Binding(get: { choice.size }, set: { size in
                    var c = choice
                    c.size = size
                    save(area, c)
                })) {
                    ForEach(HomeCards.Size.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Automatic picks the most useful number for this area. Nothing is estimated: with no data the card shows a dash.")
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(area.name)
    }

    private func save(_ area: Area, _ c: HomeCards.Choice) {
        DS.Haptics.tap()
        // Read the latest config so a quick second change doesn't drop the first.
        let current = store.area(area.id) ?? area
        Task { await store.updateArea(current, ["config": HomeCards.config(current.config, with: c)]) }
    }
}

/// Edit Home → a widget card: its size, or remove it.
struct WidgetCardOptions: View {
    let widget: HomeWidget
    @Binding var saved: HomeLayout.Saved
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                Picker("Size", selection: Binding(get: { saved.wide.contains(widget) ? HomeCards.Size.wide : .small },
                                                  set: { saved.setWide(widget, $0 == .wide) })) {
                    ForEach(HomeCards.Size.allCases) { Text($0.title).tag($0) }
                }
            } footer: { Text(widget.blurb + ". Saved on this phone.") }
            .listRowBackground(DS.Palette.surface)
            Section {
                Button("Remove from Home", role: .destructive) { saved.remove(widget); dismiss() }
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(widget.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Wide light") {
    HomeCardView(symbol: "flame", title: "meep", accent: DS.Palette.accent,
                 card: .init(hero: .init(value: "2/3", label: "habits today", secondary: "1 left today · 6-day streak", progress: 0.66),
                             spark: [1, 2, 3, 2, 3, 3, 1, 2, 3, 3, 2, 3, 3, 2]), wide: true)
        .padding().dsScreen().preferredColorScheme(.light)
}

#Preview("Small dark") {
    HStack(spacing: DS.Space.m) {
        HomeCardView(symbol: "leaf", title: "Lawn Bros", accent: DS.Palette.accent,
                     card: .init(hero: .init(value: "3", label: "jobs today", secondary: "2 leads waiting")))
        HomeCardView(symbol: "tray", title: "Inbox", accent: DS.Palette.accent,
                     card: .init(hero: .init(value: "0", label: "to file", secondary: "Inbox clear")))
    }
    .padding().dsScreen().preferredColorScheme(.dark)
}
