import SwiftUI

/// Home: one smart "right now" card (greeting, briefing, the single most relevant now/next item), then
/// the widgets and area cards in a grid you can edit like the iPhone Home Screen. Widgets act in place
/// (with Undo); tapping one opens its page. Long-press empty space to edit.
struct HomeView: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(CloudSync.self) private var cloud
    @Environment(BriefingService.self) private var briefing
    @Environment(CaptureStore.self) private var captures
    @Environment(Celebrations.self) private var celebrations
    @Environment(AreaLock.self) private var areaLock
    @Environment(CalendarService.self) private var calendar
    @Environment(EverydayStore.self) private var everyday
    @Environment(ChatStore.self) private var chat
    @Environment(MoneyStore.self) private var money
    @Environment(\.openURL) private var openURL
    /// Where an overview line leads (pushed), or the Today timeline (sheet) for calendar.
    @State private var overviewTarget: Overview.Target?
    @State private var nutritionArea: Area?
    @State private var path: [UUID] = []
    @State private var showNewArea = false
    @State private var showEditHome = false
    @State private var showSearch = false
    @Environment(HabitsStore.self) private var habits
    @Environment(FocusStore.self) private var focus
    /// Home's widgets and order (phone + cloud). Replaces the `home.layout` AppStorage (same key, migrated).
    private var layoutStore: HomeLayoutStore { .shared }
    @State private var undo = WidgetUndo()
    @State private var editing = false
    @State private var showGallery = false
    @State private var configuring: ForgeWidgetSpec?
    @State private var widgetRoute: WidgetRoute?
    /// Re-tapping Home in the tab bar: back to Home, or scroll to the top (`TabReselects`).
    @Environment(\.tabReselects) private var reselects
    /// Home itself is on screen (nothing pushed over it).
    @State private var atRoot = true
    /// Bumped to rebuild the stack when a re-tap must close a page that isn't in `path`.
    @State private var stackId = 0
    private static let topId = "home.top"

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Space.l) {
                        if let pr = celebrations.pr {
                            PRBanner(pr: pr) { withAnimation(DS.Motion.spring) { celebrations.pr = nil } }
                        }
                        if SetupCard.isNeeded(cloud: cloud, model: model, assistantWorked: assistantWorked) { SetupCard(assistantWorked: assistantWorked) }
                        if !cloud.isSignedIn {
                            header   // the setup card covers the rest
                        } else if !store.hasLoaded && store.areas.isEmpty && store.lastError == nil {
                            // First load, nothing saved yet: skeleton widgets instead of a blank screen.
                            header
                            VStack(spacing: WidgetMetrics.spacing) {
                                ForEach(0..<3, id: \.self) { _ in DSSkeleton(lines: 3, showsHero: true).dsCard() }
                            }
                            .accessibilityLabel("Loading your dashboard")
                        } else {
                            // Redrawn every minute so "25m left", progress bars and now/next roll over while Home stays open.
                            TimelineView(.everyMinute) { context in
                                VStack(alignment: .leading, spacing: DS.Space.l) {
                                    // Built once per redraw: the card, its facts and the Smart order all read the same tasks
                                    // (each used to rebuild them from every item and reminder).
                                    let tasks = todayTasks
                                    let top = topActions(tasks)
                                    RightNowCard(greeting: Summaries.greeting(now: context.date), note: lateNote ?? HomeDateLine.text(context.date), briefing: briefingText,
                                                 detail: briefing.today?.detail, status: briefingStatus, facts: liveFacts(tasks), actions: top,
                                                 tomorrow: tomorrowLine, calmLine: calendarOn ? "Free the rest of today" : "Nothing urgent",
                                                 onTap: openAction)
                                    if editing {
                                        HomeEditBar(editing: $editing) { showGallery = true }
                                    }
                                    let home = homeEntries(tasks)
                                    let wide = areaWide
                                    let entries = home.entries
                                    let empty = home.empty
                                    if entries.isEmpty && !editing && !store.hasLoaded {
                                        // The first load failed (offline, server down) with nothing saved: the sync line
                                        // below says so; "Nothing on Home · Add widget" would be wrong here.
                                        EmptyView()
                                    } else if entries.isEmpty && !editing {
                                        DSEmptyState(symbol: "square.grid.2x2", title: "Nothing on Home",
                                                     message: "Add widgets or pin an area.", actionTitle: "Add widget") { showGallery = true }
                                            .dsCard()
                                    } else {
                                        HomeWidgetGrid(entries: entries, editing: $editing, covered: top.reduce(into: Set<String>()) { $0.formUnion($1.covered) }, areaWide: wide, now: context.date,
                                                       open: openRoute, configure: { configuring = $0 }) { id in areaTile(id, wide: wide) }
                                    }
                                    if !empty.isEmpty, !editing { emptyAreasRow(empty) }
                                }
                            }
                        }
                        if cloud.isSignedIn, !NetworkStatus.shared.isOnline {
                            // Offline explains a failed sync, so this line stands in for the error card.
                            Label(NetworkStatus.offlineLine(lastSynced: store.lastSynced), systemImage: "wifi.slash")
                                .font(DS.Typo.caption)
                                .foregroundStyle(DS.Palette.secondary)
                                .padding(.horizontal, DS.Space.xs)
                                .transition(.opacity)
                        } else if let error = store.lastError {
                            // Never silent: say what's shown and how old it is, with one way to retry.
                            DSErrorState(title: "Couldn't sync",
                                         message: store.lastSynced.map { "Showing data from \($0.formatted(.relative(presentation: .named)))" } ?? error,
                                         compact: true, retryTitle: "Retry") { await store.reloadAll() }
                                .dsCard()
                        }
                    }
                    .padding(.horizontal, DS.Space.m)
                    .padding(.bottom, DS.Space.m)
                    .id(Self.topId)
                    .background {
                        // Long-press empty space to edit Home (like the iPhone Home Screen).
                        Color.clear.contentShape(Rectangle())
                            .onLongPressGesture(minimumDuration: 0.5) {
                                guard cloud.isSignedIn, !editing else { return }
                                DS.Haptics.selection()
                                withAnimation(DS.Motion.spring) { editing = true }
                            }
                    }
                }
                .dsScreen()
                .duplicateLinkSync()
                .briefingAutoRefresh()   // regenerates the briefing when an event starts/ends, something's done, or the time of day changes
                // Undo for in-place widget actions sits right above the ask bar; ask bar + tab bar are one solid bottom area.
                .dsBottomDock(isPresented: cloud.isSignedIn) {
                    VStack(spacing: 0) {
                        WidgetUndoBar(undo: undo)
                        ChatBar()
                    }
                }
                .environment(undo)
                .refreshable {
                    await model.refreshAll()   // existing Hevy + Health refresh (also pushes to Supabase)
                    await store.reloadAll()
                    PaycheckStore.shared.reload()
                    await briefing.refreshIfNeeded(cloud.supabase, deviceContext: LifeTabs.deviceContext(store: store, calendar: calendar, model: model, areaLock: areaLock), force: true)
                }
                .navigationDestination(for: UUID.self) { id in
                    if let area = store.area(id) {
                        if LawnBrosView.handles(area) { LawnBrosView(area: area) } else if OrdersView.handles(area) { OrdersView() } else { AreaDetailView(area: area) }   // Lawn Bros admin, Packages
                    }
                }
                .navigationDestination(isPresented: $showSearch) { SearchView() }
                .navigationDestination(item: $overviewTarget) { target in
                    switch target {
                    case .reminders: RemindersView()
                    case .item(let id): if let item = store.items.first(where: { $0.id == id }) { ItemDetailView(item: item) }
                    case .person(let id): PersonDetailView(personId: id)
                    case .event(let id): EventDetailHost(eventId: id)   // the exact event, not the whole Today tab
                    case .calendar, .gym: EmptyView()
                    }
                }
                .navigationDestination(item: $widgetRoute) { route in
                    switch route {
                    case .reminders: RemindersView()
                    case .lawnBros: AdminAreaHost(name: "Lawn Bros", icon: "leaf") { LawnBrosView(area: $0) }
                    case .paycheck: PaycheckView()
                    case .people: PeopleView()
                    case .inbox: InboxView()
                    case .cloud: CloudSettingsView()
                    case .area: EmptyView()   // areas push by id (below)
                    }
                }
                .toolbar { toolbar }
                .onChange(of: store.settings, initial: true) { _, settings in
                    layoutStore.store = store
                    layoutStore.adoptCloud(settings)   // another device changed Home
                }
                .onAppear { PaycheckStore.shared.reload() }
                .sheet(isPresented: $showNewArea) { AreaEditor(area: nil) }
                .sheet(isPresented: $showEditHome) { HomeEditor() }
                .sheet(isPresented: $showGallery) { WidgetGallery() }
                .sheet(item: $configuring) { WidgetSettingsSheet(widgetId: $0.id) }
                .sheet(item: $nutritionArea) { NutritionLogSheet(area: $0) }
                .onChange(of: assistantAnswered, initial: true) { _, answered in if answered { SetupProgress.markAssistantWorked() } }
                .onAppear { atRoot = true }
                .onDisappear { atRoot = false }
                .onChange(of: reselects.count(.home)) { _, _ in reselected(proxy) }
            }
        }
        .id(stackId)
    }

    /// Home re-tapped in the tab bar: close whatever is open over Home, else scroll back to the top.
    private func reselected(_ proxy: ScrollViewProxy) {
        let pushed = !path.isEmpty || overviewTarget != nil || widgetRoute != nil || showSearch
        switch TabReselectAction.decide(atRoot: atRoot, pushed: pushed, busy: editing) {
        case .popToRoot:
            path = []
            overviewTarget = nil
            widgetRoute = nil
            showSearch = false
            // A page opened by a plain link (Inbox, People…) isn't in `path`: if Home still isn't back, rebuild the stack.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(650))
                if !atRoot { stackId += 1 }
            }
        case .scrollToTop:
            withAnimation(DS.Motion.emphasized) { proxy.scrollTo(Self.topId, anchor: .top) }
        case .stay:
            break
        }
    }

    /// The assistant answered on this phone (an AI briefing or a chat reply), so it works without a key here.
    private var assistantAnswered: Bool {
        briefing.today != nil || chat.messages.contains { $0.role == "assistant" && !$0.isError }
    }

    /// Answered now or before (remembered, so clearing the chat doesn't bring the setup card back).
    private var assistantWorked: Bool { assistantAnswered || SetupProgress.assistantWorked() }

    // MARK: Header (signed out / loading)

    private var header: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(Summaries.greeting()).font(DS.Typo.title)
            Text(lateNote ?? HomeDateLine.text(Date())).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
        }
        .padding(.top, DS.Space.s)
    }

    private var lateNote: String? {
        Summaries.lateNightLine(events: store.isEnabled(.calendar) && calendar.authorized ? calendar.today : nil)
    }

    /// The AI briefing (Phase 6) when available, else a local summary.
    private var briefingText: String {
        briefing.today?.text ?? Summaries.line(store.today)
    }

    /// When the shown briefing was written, and whether the last refresh failed. Nothing for the local summary.
    private var briefingStatus: String? {
        guard let entry = briefing.today else { return nil }
        return BriefingService.statusLine(createdAt: entry.createdAt, failedAt: briefing.lastFailure)
    }

    // MARK: ••• menu: quick actions, areas, customize

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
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
            // A button + one destination, not a NavigationLink in the toolbar: toolbar links can push twice,
            // which left a second, empty Search page behind when closing Search.
            Button { showSearch = true } label: { Image(systemName: "magnifyingglass").fontWeight(DS.symbolWeight) }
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
                Section("Quick actions") {
                    if store.isEnabled(.capture) {
                        Button("Quick add", systemImage: "plus") { captures.open() }
                    }
                    if store.isEnabled(.nutrition) {
                        Button("Log nutrition", systemImage: "drop") { Task { nutritionArea = await store.nutritionArea() } }
                    }
                    if store.isEnabled(.checkins) {
                        Button("Check in", systemImage: "sun.horizon") { everyday.showCheckin = true }
                    }
                    if store.isEnabled(.nextAction) {
                        Button("What should I do now?", systemImage: "sparkle") { focus.showNextAction = true }
                    }
                    if store.isEnabled(.capture) {
                        NavigationLink { InboxView() } label: {
                            Label(captures.inbox.isEmpty ? "Inbox" : "Inbox (\(captures.inbox.count))", systemImage: "tray")
                        }
                    }
                }
                Section("Areas") {
                    // Lawn Bros admin: always reachable, creates the area the first time if it doesn't exist.
                    NavigationLink { AdminAreaHost(name: "Lawn Bros", icon: "leaf") { LawnBrosView(area: $0) } } label: { Label("Lawn Bros", systemImage: "leaf") }
                    PaycheckEntryLink()   // YMCA pay estimator (Life/Paycheck)
                    if store.isEnabled(.money) {
                        Button("Money", systemImage: "creditcard") {
                            Task { if let a = await store.financeArea() { path.append(a.id) } }
                        }
                    }
                    if store.isEnabled(.people) {
                        NavigationLink { PeopleView() } label: { Label("People", systemImage: "person.2") }
                    }
                    if store.isEnabled(.measurements) {
                        NavigationLink { MeasurementsView() } label: { Label("Measurements", systemImage: "ruler") }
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
                }
                Section("Customize") {
                    Button("Edit widgets", systemImage: "square.grid.2x2") { withAnimation(DS.Motion.spring) { editing = true } }
                    Button("Add widget", systemImage: "plus.square") { showGallery = true }
                    Button("Home cards and areas", systemImage: "list.bullet") { showEditHome = true }
                    Button("New area", systemImage: "plus") { showNewArea = true }
                    NavigationLink { EverythingView() } label: { Label("Everything in Forge", systemImage: "square.stack") }
                }
            } label: {
                Image(systemName: "ellipsis").fontWeight(DS.symbolWeight)
            }
            .accessibilityLabel("More")
        }
    }

    // MARK: Right now

    private var calendarOn: Bool { store.isEnabled(.calendar) && calendar.authorized }

    private var upcomingShifts: [PayShift] {
        let pay = PaycheckStore.shared
        guard pay.authorized else { return [] }
        return ((pay.next?.shifts ?? []) + (pay.following?.shifts ?? [])).filter { $0.end > Date() }.sorted { $0.start < $1.start }
    }

    /// Today's open to-dos and reminders (overdue first), the same rows and counts as the Tasks widget.
    private var todayTasks: TasksSnapshot {
        let isOpen: (UUID?) -> Bool = { id in id.flatMap { store.area($0) }.map(areaLock.isOpen) ?? true }
        return TasksSnapshot.build(items: store.items.filter { isOpen($0.areaId) }, reminders: store.reminders.filter { isOpen($0.areaId) },
                                   metric: "all", now: Date(), calendar: .current, limit: 50)
    }


    private var gymArea: Area? { store.areas.first(where: { $0.kind == "gym" }) }
    // Face ID-locked Gym, Money or Lawn Bros areas stay out of the card, like their widgets.
    private var gymLocked: Bool { gymArea.map { !areaLock.isOpen($0) } ?? false }
    private var moneyLocked: Bool { store.areas.first(where: { $0.kind == "finance" }).map { !areaLock.isOpen($0) } ?? false }
    private var lawnBrosLocked: Bool { store.areas.first(where: LawnBrosView.handles).map { !areaLock.isOpen($0) } ?? false }

    /// The top 3 things to do now across areas, each with one button.
    private func topActions(_ tasks: TasksSnapshot) -> [TopAction] {
        let now = Date()
        let gym = gymLocked ? nil : GymSnapshot.build(workouts: model.countedWorkouts.map { (title: $0.title, start: $0.startTime) },
                                                       suggestion: model.nextWorkout, thisWeek: model.analysis.workoutsThisWeek,
                                                       target: nil, swap: nil, now: now, calendar: .current)
        // The gym plan is the single source for today's workout; the next-workout suggestion is the fallback.
        let workout: TopActions.Workout? = gymLocked ? nil
            : GymPlan.recommended(model: model).map { TopActions.Workout(title: $0.title, reason: $0.reason) }
            ?? gym.map { TopActions.Workout(title: "\($0.focus.display) day", reason: $0.reason) }
        let lb = LawnBrosStore.shared
        let leads = lb.isSignedIn && !lawnBrosLocked
            ? LawnBrosSnapshot.build(openLeads: lb.openLeads, newQuotes: lb.newQuotes, jobs: [], now: now, calendar: .current).leads : []
        let weekday = Calendar.current.component(.weekday, from: now)
        return TopActions.rank(events: calendarOn ? calendar.today : nil, shifts: upcomingShifts, tasks: tasks.rows, leads: leads,
                               workout: workout, trainedToday: gym?.trainedToday ?? false, isTrainingDay: model.trainingDays.contains(weekday),
                               now: now, calendar: .current, hidePay: moneyLocked)
    }

    /// "Tomorrow: 8:00 AM YMCA shift".
    private var tomorrowLine: String? {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        return TopActions.tomorrowLine(tomorrowEvents: calendarOn ? calendar.events(on: tomorrow) : nil, shifts: upcomingShifts,
                                       now: Date(), calendar: .current)
    }

    /// Live numbers under the briefing; the AI text never carries counts.
    private func liveFacts(_ t: TasksSnapshot) -> [String] {
        let target = gymLocked ? nil : gymArea.map { GymTarget.effective(config: $0.config, trainingDays: model.trainingDays).value }
        let base = TopActions.facts(workoutsThisWeek: model.analysis.workoutsThisWeek, gymTarget: target, overdue: t.overdue, dueToday: t.dueToday)
        // Money and payday stay out while the Money area is Face ID-locked, like its widgets.
        guard !moneyLocked else { return base }
        let now = Date()
        let glance = money.status.flatMap { WidgetSnapshot.Money.make(spent: $0.spent, budget: $0.monthlyBudget, currency: $0.currency, now: now) }
        let pay = PaycheckStore.shared
        let payday = pay.authorized ? pay.next.flatMap { HomeGlance.paydayFact(payday: $0.payday, gross: $0.gross, now: now) } : nil
        return HomeGlance.facts(base: base, money: MoneyGlanceText.homeFact(glance, at: now), payday: payday)
    }

    private func openAction(_ action: TopAction) {
        switch action.target {
        case .event(let id): overviewTarget = .event(id)
        case .shift: widgetRoute = .paycheck
        case .task(let t):
            switch t.source {
            case .item(let id): overviewTarget = .item(id)
            case .reminder: overviewTarget = .reminders
            }
        case .gym: if let g = gymArea { path.append(g.id) }
        case .lawnBros: widgetRoute = .lawnBros
        case .call(let phone):
            let digits = phone.filter { $0.isNumber || $0 == "+" }
            if let url = URL(string: "tel:" + digits) { openURL(url) }   // opens the phone app; nothing is sent
        }
    }

    // MARK: Widgets and area cards

    private func smartContext(_ tasks: TasksSnapshot) -> SmartOrder.Context {
        let now = Date()
        let shifts = upcomingShifts
        let lb = LawnBrosStore.shared
        let current = calendarOn ? calendar.today.first { !$0.isAllDay && $0.start <= now && $0.end > now } : nil
        return SmartOrder.Context(
            minutesToShift: shifts.first { $0.start > now }.map { WidgetFormat.minutes(now, $0.start) },
            inShift: shifts.contains { $0.start <= now && $0.end > now },
            isFree: current == nil,
            leadsWaiting: lb.isSignedIn ? lb.openLeads.count + lb.newQuotes.count : 0,
            overdueTasks: tasks.rows.filter(\.isOverdue).count,
            hour: Calendar.current.component(.hour, from: now))
    }

    private var areaWide: Set<UUID> {
        Set(store.homeAreas.filter { HomeCards.choice($0.config).size == .wide }.map(\.id))
    }

    /// Home's entries in order (Smart order applied outside edit mode), and the Automatic area cards with
    /// nothing to show yet (folded into one quiet row instead of a grid of dashes).
    private func homeEntries(_ tasks: TasksSnapshot) -> (entries: [HomeEntry], empty: [Area]) {
        let layout = layoutStore.layout
        let shown = Set(store.homeAreas.map(\.id))
        // A Lawn Bros widget stands in for the Lawn Bros area card, so it never shows twice.
        let lawnBrosWidget = layout.widgets.contains { $0.kind == .lawnBros }
        var out: [HomeEntry] = []
        var empty: [Area] = []
        for entry in layout.entries(areas: store.visibleAreas.map(\.id)) {
            switch entry {
            case .area(let id):
                guard shown.contains(id), let area = store.area(id), !(lawnBrosWidget && LawnBrosView.handles(area)) else { continue }
                let choice = HomeCards.choice(area.config)
                if choice.show == .auto, !editing,
                   HomeCardSource.card(for: area, store: store, model: model, habits: habits, lock: areaLock).hero.isEmpty {
                    empty.append(area)
                    continue
                }
                out.append(entry)
            case .widget:
                out.append(entry)
            }
        }
        if layout.smartOrder, !editing { out = SmartOrder.apply(out, smartContext(tasks)) }
        return (out, empty)
    }

    @ViewBuilder private func areaTile(_ id: UUID, wide: Set<UUID>) -> some View {
        if let area = store.area(id) {
            let card = HomeCardSource.card(for: area, store: store, model: model, habits: habits, lock: areaLock)
            NavigationLink(value: area.id) {
                if wide.contains(id) {
                    HomeCardView(symbol: area.symbol, title: area.name, accent: DS.Palette.area(for: area), card: card, wide: true)
                } else {
                    AreaCard(area: area, hero: card.hero)
                }
            }
            .buttonStyle(PressableCardStyle())
            .frame(minHeight: WidgetMetrics.rowHeight)
            .contextMenu { cardMenu(area) }
        }
    }

    private func openRoute(_ route: WidgetRoute) {
        if case .area(let id) = route { path.append(id) } else { widgetRoute = route }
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
        Button("Card options", systemImage: "slider.horizontal.3") { showEditHome = true }
        Button("Edit Home", systemImage: "square.grid.2x2") { withAnimation(DS.Motion.spring) { editing = true } }
    }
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
        VStack(spacing: DS.Space.xxs) {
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
        let accent = DS.Palette.area(for: area)
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Image(systemName: area.symbol).font(.body.weight(DS.symbolWeight)).foregroundStyle(accent)
                Text(area.name).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                Spacer(minLength: 0)
                if hero.status == .overdue { StatusDot(color: DS.Palette.critical).accessibilityLabel("Overdue") }
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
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
    /// `createdAt` nil: written by an older build or by the background refresh (no calendar), so Home rewrites it once open.
    struct Entry: Codable { var day: String; var text: String; var detail: String?; var createdAt: Date? = nil }
    private static let key = "life.briefing"

    static func today(now: Date = Date()) -> Entry? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let e = try? JSONDecoder().decode(Entry.self, from: data),
              e.day == LifeCoding.dayString(now) else { return nil }
        return e
    }

    static func save(_ text: String, detail: String? = nil, now: Date = Date(), withPhoneContext: Bool = true) {
        let e = Entry(day: LifeCoding.dayString(now), text: text, detail: detail, createdAt: withPhoneContext ? now : nil)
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
