import SwiftUI

/// Glance view: greeting + briefing line, Today strip, pinned area cards. Detail is one tap deeper.
struct HomeView: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(CloudSync.self) private var cloud
    @Environment(BriefingService.self) private var briefing
    @Environment(CaptureStore.self) private var captures
    @Environment(Celebrations.self) private var celebrations
    @Environment(AreaLock.self) private var areaLock
    @Environment(CalendarService.self) private var calendar
    @Environment(AdminStore.self) private var admin
    /// Where an overview line leads (pushed), or the Today timeline (sheet) for calendar.
    @State private var overviewTarget: Overview.Target?
    @Environment(\.selectTab) private var selectTab
    @State private var nutritionArea: Area?
    @State private var path: [UUID] = []
    @State private var showNewArea = false
    @State private var showEditHome = false
    @State private var showCloud = false
    @State private var briefingExpanded = false

    private let columns = [GridItem(.flexible(), spacing: DS.Space.m), GridItem(.flexible(), spacing: DS.Space.m)]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    header
                    if let pr = celebrations.pr {
                        PRBanner(pr: pr) { withAnimation(DS.Motion.spring) { celebrations.pr = nil } }
                    }
                    if SetupCard.isNeeded(cloud: cloud, model: model) { SetupCard() }
                    if !cloud.isSignedIn {
                        EmptyView()   // the setup card covers it
                    } else if !store.hasLoaded && store.areas.isEmpty && store.lastError == nil {
                        // First load, nothing saved yet: placeholder cards instead of a blank screen.
                        LazyVGrid(columns: columns, spacing: DS.Space.m) {
                            ForEach(0..<4, id: \.self) { _ in
                                AreaCard(area: Area.placeholder, hero: Summaries.Hero(value: "0/0", label: "Loading"))
                            }
                        }
                        .redacted(reason: .placeholder)
                        .accessibilityLabel("Loading your dashboard")
                    } else if store.hasLoaded && store.homeAreas.isEmpty {
                        DSCard {
                            EmptyState(symbol: "square.grid.2x2", title: "No areas on Home",
                                       message: "Pin an area or create one to see it here.",
                                       actionTitle: "New area") { showNewArea = true }
                        }
                    } else {
                        // Everything at a glance: calendar, reminders, to-dos, gym, a friend to reach out to.
                        let lines = overviewLines
                        if lines.isEmpty { TodayStrip(today: store.today) } else { OverviewCard(lines: lines, open: open) }
                        // Cards with nothing in them fold into one quiet row instead of a grid of "–".
                        let cards = store.homeAreas.map { HomeCard(area: $0, hero: hero(for: $0)) }
                        let empty = cards.filter { $0.hero.isEmpty }.map { $0.area }
                        LazyVGrid(columns: columns, spacing: DS.Space.m) {
                            ForEach(cards.filter { !$0.hero.isEmpty }) { card in
                                NavigationLink(value: card.area.id) {
                                    AreaCard(area: card.area, hero: card.hero)
                                }
                                .buttonStyle(PressableCardStyle())
                                .contextMenu { cardMenu(card.area) }
                            }
                        }
                        if !empty.isEmpty { emptyAreasRow(empty) }
                    }
                    if let error = store.lastError {
                        // Never silent: say what's shown and how old it is, with one way to retry.
                        HStack(spacing: DS.Space.s) {
                            Image(systemName: "icloud.slash").foregroundStyle(DS.Palette.warning)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Couldn't sync").font(DS.Typo.bodyEmphasis)
                                Text(store.lastSynced.map { "Showing data from \($0.formatted(.relative(presentation: .named)))" } ?? error)
                                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Button("Retry") { Task { await store.reloadAll() } }
                                .buttonStyle(.bordered).controlSize(.small)
                        }
                        .dsCard()
                    }
                }
                .padding(.horizontal, DS.Space.m)
                .padding(.bottom, DS.Space.m)
            }
            .dsScreen()
            .safeAreaInset(edge: .bottom) { if cloud.isSignedIn { ChatBar() } }
            .refreshable {
                await model.refreshAll()   // existing Hevy + Health refresh (also pushes to Supabase)
                await store.reloadAll()
                await briefing.refreshIfNeeded(cloud.supabase, force: true)
            }
            .navigationDestination(for: UUID.self) { id in
                if let area = store.area(id) {
                    if LawnBrosView.handles(area) { LawnBrosView(area: area) } else { AreaDetailView(area: area) }   // Lawn Bros admin
                }
            }
            .navigationDestination(item: $overviewTarget) { target in
                switch target {
                case .reminders: RemindersView()
                case .item(let id): if let item = store.items.first(where: { $0.id == id }) { ItemDetailView(item: item) }
                case .person(let id): PersonDetailView(personId: id)
                case .event(let id): EventDetailHost(eventId: id)   // the exact event, not the whole Today tab
                case .calendar, .gym: EmptyView()
                }
            }
            .toolbar {
                if store.isEnabled(.capture), !captures.inbox.isEmpty {
                    // Only while something waits to be filed; the count is the badge.
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink { InboxView() } label: {
                            Label("\(captures.inbox.count)", systemImage: "tray.full").labelStyle(.titleAndIcon).font(DS.Typo.caption)
                        }
                        .accessibilityLabel("Inbox, \(captures.inbox.count) to file")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { SearchView() } label: { Image(systemName: "magnifyingglass").fontWeight(DS.symbolWeight) }
                        .accessibilityLabel("Search")
                }
                if store.isEnabled(.capture) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { captures.open() } label: { Image(systemName: "plus").fontWeight(DS.symbolWeight) }
                            .accessibilityLabel("Capture")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if store.isEnabled(.capture) {
                            NavigationLink { InboxView() } label: {
                                Label(captures.inbox.isEmpty ? "Inbox" : "Inbox (\(captures.inbox.count))", systemImage: "tray")
                            }
                        }
                        if store.isEnabled(.nutrition) {
                            Button("Log nutrition", systemImage: "drop") { Task { nutritionArea = await store.nutritionArea() } }
                        }
                        if store.isEnabled(.money) {
                            Button("Money", systemImage: "creditcard") {
                                Task { if let a = await store.financeArea() { path.append(a.id) } }
                            }
                        }
                        if store.isEnabled(.measurements) {
                            NavigationLink { MeasurementsView() } label: { Label("Measurements", systemImage: "ruler") }
                        }
                        // Lawn Bros admin: always reachable, creates the area the first time if it doesn't exist.
                        NavigationLink { AdminAreaHost(name: "Lawn Bros", icon: "leaf") { LawnBrosView(area: $0) } } label: { Label("Lawn Bros", systemImage: "leaf") }
                        PaycheckEntryLink()   // YMCA pay estimator (Life/Paycheck)
                        if store.isEnabled(.people) {
                            NavigationLink { PeopleView() } label: { Label("People", systemImage: "person.2") }
                        }
                        if store.isEnabled(.lists) {
                            NavigationLink { AdminAreaHost(name: "Shopping", icon: "cart") { ShoppingListView(area: $0) } } label: { Label("Shopping", systemImage: "cart") }
                        }
                        if store.isEnabled(.documents) {
                            NavigationLink { DocumentsView() } label: { Label("Documents", systemImage: "doc") }
                        }
                        if store.isEnabled(.travel) {
                            NavigationLink { AdminAreaHost(name: "Travel", icon: "airplane") { TravelView(area: $0) } } label: { Label("Travel", systemImage: "airplane") }
                        }
                        NavigationLink { EverythingView() } label: { Label("Everything in Forge", systemImage: "square.stack") }
                        Button("Edit Home", systemImage: "square.grid.2x2") { showEditHome = true }
                        Button("New area", systemImage: "plus") { showNewArea = true }
                    } label: {
                        Image(systemName: "ellipsis").fontWeight(DS.symbolWeight)
                    }
                    .accessibilityLabel("More")
                }
            }
            .sheet(isPresented: $showNewArea) { AreaEditor(area: nil) }
            .sheet(isPresented: $showEditHome) { HomeEditor() }
            .sheet(item: $nutritionArea) { NutritionLogSheet(area: $0) }
            .sheet(isPresented: $showCloud) { NavigationStack { CloudSettingsView() } }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(Summaries.greeting()).font(DS.Typo.title)
            if let late = Summaries.lateNightLine(events: store.isEnabled(.calendar) && calendar.authorized ? calendar.today : nil) {
                Text(late).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
            Text(briefingText)
                .font(DS.Typo.body)
                .foregroundStyle(DS.Palette.secondary)
                .lineLimit(briefingExpanded ? nil : 3)
                .onTapGesture { withAnimation(DS.Motion.spring) { briefingExpanded.toggle() } }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(briefingExpanded ? "Show less" : "Show more")
            if briefingExpanded, let detail = briefing.today?.detail, !detail.isEmpty {
                Text(detail).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).transition(.opacity)
            }
        }
        .padding(.top, DS.Space.s)
    }

    private var overviewLines: [Overview.Line] {
        // Locked areas (Face ID) stay out of the glance.
        let isOpen: (UUID?) -> Bool = { id in id.flatMap { store.area($0) }.map(areaLock.isOpen) ?? true }
        return Overview.build(
            events: store.isEnabled(.calendar) && calendar.authorized ? calendar.today : nil,
            reminders: store.reminders.filter { isOpen($0.areaId) },
            items: store.items.filter { isOpen($0.areaId) },
            gym: model.overviewGym(area: store.areas.first { $0.kind == "gym" }),
            // Someone you've actually spent time with beats a contact with nothing logged yet.
            friend: store.isEnabled(.people) ? (admin.friends.first { $0.due && $0.daysSince != nil } ?? admin.friends.first(where: \.due)) : nil,
            birthdays: store.isEnabled(.people) ? admin.birthdays : [])
    }

    private func open(_ target: Overview.Target) {
        switch target {
        case .calendar: selectTab(.today)   // one Today: the tab, not a second copy in a sheet
        case .gym: if let gym = store.areas.first(where: { $0.kind == "gym" }) { path.append(gym.id) }
        default: overviewTarget = target
        }
    }

    /// The AI briefing (Phase 6) when available, else a local summary.
    private var briefingText: String {
        briefing.today?.text ?? Summaries.line(store.today)
    }

    private func hero(for area: Area) -> Summaries.Hero {
        if !areaLock.isOpen(area) { return Summaries.Hero(value: "–", label: "locked") }
        let gym = area.kind == "gym" ? (model.analysis.workoutsThisWeek, GymTarget.effective(config: area.config, trainingDays: model.trainingDays).value) : nil
        return Summaries.hero(store.data(for: area, gym: gym, readiness: area.kind == "gym" ? model.trustedReadiness?.score : nil))
    }

    /// Pinned areas with nothing to show yet: one row naming them; tap to open one or edit Home.
    private func emptyAreasRow(_ areas: [Area]) -> some View {
        Menu {
            ForEach(areas) { area in
                Button(area.name, systemImage: area.symbol) { path.append(area.id) }
            }
            Divider()
            Button("Edit Home", systemImage: "square.grid.2x2") { showEditHome = true }
        } label: {
            ListRow(title: ListFormatter.localizedString(byJoining: areas.map(\.name)),
                    subtitle: "Nothing yet", symbol: "square.dashed") {
                Image(systemName: "chevron.right").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
            .dsCard()
        }
        .buttonStyle(PressableCardStyle())
        .accessibilityLabel("\(ListFormatter.localizedString(byJoining: areas.map(\.name))), nothing yet")
    }

    @ViewBuilder
    private func cardMenu(_ area: Area) -> some View {
        Button("Unpin from Home", systemImage: "pin.slash") {
            Task { await store.updateArea(area, ["pinned": .bool(false)]) }
        }
        Button("Hide", systemImage: "eye.slash") {
            Task { await store.updateArea(area, ["hidden": .bool(true)]) }
        }
        Button("Edit Home", systemImage: "square.grid.2x2") { showEditHome = true }
    }
}

/// One pinned area and its hero stat, as Home shows it.
private struct HomeCard: Identifiable {
    let area: Area
    let hero: Summaries.Hero
    var id: UUID { area.id }
}

/// What's due, overdue, reminders and habits left, in one quiet line of numbers.
struct TodayStrip: View {
    let today: Summaries.Today

    var body: some View {
        HStack(spacing: 0) {
            cell(today.dueToday, "due", color: DS.Palette.primary)
            cell(today.allOverdue, "overdue", color: today.allOverdue > 0 ? DS.Palette.critical : DS.Palette.primary)
            cell(today.remindersAhead, "reminders", color: DS.Palette.primary)
            cell(today.habitsLeft, "habits left", color: DS.Palette.primary)
        }
        .dsCard(padding: DS.Space.hero)   // Home's most important card when there's no overview
        .animation(DS.Motion.spring, value: [today.dueToday, today.allOverdue, today.remindersAhead, today.habitsLeft])
    }

    private func cell(_ n: Int, _ label: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(n)").font(DS.Typo.bodyEmphasis).monospacedDigit().contentTransition(.numericText()).foregroundStyle(n == 0 ? DS.Palette.secondary : color)
            Text(label).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Icon, name, one hero stat, a slim ring or sparkline, one status dot.
struct AreaCard: View {
    let area: Area
    let hero: Summaries.Hero

    var body: some View {
        let accent = DS.Palette.area(hex: area.color, kind: area.kind)
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Image(systemName: area.symbol).font(.body.weight(DS.symbolWeight)).foregroundStyle(accent)
                Text(area.name).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                Spacer(minLength: 0)
                if hero.status == .overdue { StatusDot(color: DS.Palette.critical).accessibilityLabel("Overdue") }
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(hero.value).font(DS.Typo.hero).lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
                    Text(hero.secondary ?? hero.label).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                }
                Spacer(minLength: 0)
                if let p = hero.progress {
                    // Behind schedule shows in the ring itself (amber), not as an unlabeled dot.
                    ProgressRing(progress: max(p, 0.001), accent: hero.status == .behind ? DS.Palette.warning : accent, lineWidth: 5, size: 30)
                }
            }
            if hero.progress == nil, hero.trend.count > 1 { TrendLine(values: hero.trend, accent: accent) }
        }
        .frame(minHeight: 128, alignment: .topLeading)
        .dsCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(area.name), \(hero.value) \(hero.secondary ?? hero.label)")
    }

}

/// Today's AI briefing, cached on device for the day (written in Phase 6).
enum BriefingCache {
    struct Entry: Codable { var day: String; var text: String; var detail: String? }
    private static let key = "life.briefing"

    static func today(now: Date = Date()) -> Entry? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let e = try? JSONDecoder().decode(Entry.self, from: data),
              e.day == LifeCoding.dayString(now) else { return nil }
        return e
    }

    static func save(_ text: String, detail: String? = nil, now: Date = Date()) {
        let e = Entry(day: LifeCoding.dayString(now), text: text, detail: detail)
        if let data = try? JSONEncoder().encode(e) { UserDefaults.standard.set(data, forKey: key) }
    }

    /// Drops the cached briefing (on sign-out, so the next account doesn't see it).
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

#Preview("Light") {
    AreaCard(area: .preview, hero: .init(value: "3/4", label: "workouts this week", progress: 0.75, status: .good))
        .padding().dsScreen().preferredColorScheme(.light)
}

#Preview("Dark") {
    AreaCard(area: .preview, hero: .init(value: "7.4h", label: "sleep hours", trend: [6.9, 7.2, 8, 6.4, 7.4]))
        .padding().dsScreen().preferredColorScheme(.dark)
}

extension Area {
    static let preview = Area(id: UUID(), name: "Gym", icon: nil, color: nil, kind: "gym", config: .emptyObject,
                              sortOrder: 0, pinned: true, hidden: false, createdAt: Date(), updatedAt: Date())
}
