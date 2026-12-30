import SwiftUI
import Charts

/// Deep view of one area: hero stat + tabs. Gym: Today | History | Progress. Health: Overview | Trends | Log.
/// Every other area: Overview | Items | Logs | Charts.
struct AreaDetailView: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(ChatStore.self) private var chat
    @Environment(AreaLock.self) private var areaLock
    let area: Area

    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview", items = "Items", logs = "Logs", charts = "Charts"
        case today = "Today", history = "History", progress = "Progress"
        case trends = "Trends", log = "Log"
        var id: String { rawValue }
    }

    static func tabs(for area: Area) -> [Tab] {
        if area.kind == "gym" { return [.today, .history, .progress] }
        if Summaries.isHealthArea(area) { return [.overview, .trends, .log] }
        if isNutritionPage(area) { return [.overview] }   // one scrolling page; sections show only with data
        return [.overview, .items, .logs, .charts]
    }

    /// A Nutrition area (one with `config.targets`): items, logs and charts merge into its single page.
    static func isNutritionPage(_ area: Area) -> Bool {
        area.config["targets"] != nil && area.kind != "gym" && !Summaries.isHealthArea(area)
    }

    @State private var tab: Tab
    @State private var pendingDelete: Item?
    @FocusState private var itemFieldFocused: Bool

    init(area: Area) {
        self.area = area
        _tab = State(initialValue: Self.tabs(for: area)[0])
    }
    @State private var showEditor = false
    @State private var showLegacy = false
    @State private var newItem = ""
    @State private var newLog = ""
    @State private var search = ""
    @State private var statusFilter: String?
    @State private var tagFilter: String?
    @State private var priorityFilter: Int?
    @State private var confirmDelete = false
    @State private var showLogSheet = false
    @State private var editingLog: LogEntry?
    @AppStorage("life.chartRange") private var chartRange: ChartRange = .month

    private var current: Area { store.area(area.id) ?? area }
    private var accent: Color { DS.Palette.area(for: current) }

    var body: some View {
        if areaLock.isOpen(current) {
            content
        } else {
            EmptyState(symbol: "lock", title: "\(current.name) is locked", actionTitle: "Unlock") { Task { _ = await areaLock.unlock(current) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .dsScreen()
                .navigationTitle(current.name)
                .navigationBarTitleDisplayMode(.inline)
                .task { _ = await areaLock.unlock(current) }
        }
    }

    private var content: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    let h = hero
                    StatView(value: h.value, label: h.label, secondary: h.secondary)
                    if Self.tabs(for: current).count > 1 {
                        Picker("Section", selection: $tab) {
                            ForEach(Self.tabs(for: current)) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: DS.Space.s, leading: DS.Space.xs, bottom: DS.Space.s, trailing: DS.Space.xs))
            }
            switch tab {
            case .overview: if Self.isNutritionPage(current) { nutritionPage } else { overview }
            case .items: itemsSection
            case .logs: logsSection
            case .charts, .trends: chartsSection
            case .today: gymToday
            case .history: gymHistory
            case .progress: gymProgress
            case .log:
                logsSection
                itemsList(showEmpty: false)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search \(current.name)")
        .refreshable {
            // Gym and Health pull Hevy and Apple Health first (same as Home), then every area reloads.
            if current.kind == "gym" || Summaries.isHealthArea(current) { await model.refreshAll() }
            await store.reloadAll()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Ask about this", systemImage: "sparkle") { chat.open(prefill: "About my \(current.name) area: ") }
                    if current.kind == "gym" {
                        Button("Ask the coach", systemImage: "figure.strengthtraining.traditional") { chat.open(prefill: "Analyze my training and tell me what to change this week.") }
                        Button("Classic training view", systemImage: "clock.arrow.circlepath") { showLegacy = true }
                    }
                    Button("Edit area", systemImage: "pencil") { showEditor = true }
                    Button(current.pinned ? "Unpin from Home" : "Pin to Home", systemImage: current.pinned ? "pin.slash" : "pin") {
                        Task { await store.updateArea(current, ["pinned": .bool(!current.pinned)]) }
                    }
                    if tab == .items || tab == .log || Self.isNutritionPage(current) { filterMenu }
                    Button("Delete area", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: {
                    Image(systemName: "ellipsis").fontWeight(DS.symbolWeight)
                }
                .accessibilityLabel("More")
            }
        }
        // Editing the area can change its tabs (e.g. goals turn it into the Nutrition page): never stay on a hidden tab.
        .onChange(of: Self.tabs(for: current)) { _, tabs in
            if !tabs.contains(tab), let first = tabs.first { tab = first }
        }
        .sheet(isPresented: $showEditor) { AreaEditor(area: current) }
        .sheet(isPresented: $showLegacy) { LegacyForgeView() }
        .sheet(isPresented: $showLogSheet) { LogEntrySheet(area: current) }
        .sheet(item: $editingLog) { log in LogEntrySheet(area: current, editing: log) }
        .confirmationDialog("Delete this item?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { item in
            Button("Delete \u{201C}\(item.title)\u{201D}", role: .destructive) {
                pendingDelete = nil
                Task { await store.delete(item) }
            }
        } message: { _ in Text("This can't be undone. Swipe right instead to mark it done.") }
        .confirmationDialog("Delete \(current.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete area and its items", role: .destructive) {
                Task {
                    await store.deleteArea(current)
                    if store.lastError == nil { dismiss() }   // stay if the delete failed; the error shows on Home
                }
            }
        } message: {
            Text("Items, logs and metrics in this area are deleted. Workouts and reminders are kept.")
        }
    }

    private var hero: Summaries.Hero {
        let gym = current.kind == "gym" ? (model.analysis.workoutsThisWeek, GymTarget.effective(config: current.config, trainingDays: model.trainingDays).value) : nil
        return Summaries.hero(store.data(for: current, gym: gym, readiness: Summaries.isHealthArea(current) ? model.trustedReadiness?.score : nil))
    }

    // MARK: Overview

    @ViewBuilder
    private var overview: some View {
        if Summaries.isHealthArea(current) { HealthOverviewSections(area: current, accent: accent) }
        HabitsSection(area: current)
        if current.config["targets"] != nil { NutritionSection(area: current) }
        if current.kind == "finance" { MoneySection(area: current) }
        let upcoming = store.items(in: current).filter { !$0.isDone && !$0.isHabit && !Savings.isGoal($0) }.prefix(3)
        if !upcoming.isEmpty {
            Section {
                ForEach(Array(upcoming)) { item in itemRow(item) }
            } header: { SectionHeader(title: "Next up") }
        }
        let reminders = store.reminders(in: current).filter { !$0.isDone }
        if !reminders.isEmpty {
            Section {
                ForEach(reminders.prefix(5)) { r in
                    ListRow(title: r.title, subtitle: r.remindAt.map { ReminderDates.label($0) }, symbol: "bell")
                }
            } header: { SectionHeader(title: "Reminders") }
            .listRowBackground(DS.Palette.surface)
        }
        let recentLogs = store.logs(in: current).prefix(3)
        if !recentLogs.isEmpty {
            Section {
                ForEach(Array(recentLogs)) { log in logRow(log) }
            } header: { SectionHeader(title: "Recent") }
            .listRowBackground(DS.Palette.surface)
        }
        if current.kind != "gym", !Summaries.isHealthArea(current), upcoming.isEmpty, reminders.isEmpty, recentLogs.isEmpty, store.metrics(in: current).isEmpty {
            Section {
                EmptyState(symbol: current.symbol, title: "Nothing here yet", message: "Add an item, or ask the assistant to track something.",
                           actionTitle: "Add item") { tab = .items }
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    // MARK: Nutrition (one page)

    /// Goals, water, meals and supplements first; then habits, to-dos, other notes and charts only when
    /// they have something; then a way to add an item or log a number (nothing the old tabs did is lost).
    @ViewBuilder
    private var nutritionPage: some View {
        NutritionPageSections(area: current, accent: accent)
        HabitsSection(area: current)
        if !store.items(in: current).isEmpty {
            let groups = Summaries.group(filteredItems)
            ForEach(groups, id: \.0) { group, items in
                Section {
                    ForEach(items) { item in itemRow(item) }
                } header: { SectionHeader(title: group.rawValue) }
            }
        }
        let reminders = store.reminders(in: current).filter { !$0.isDone }
        if !reminders.isEmpty {
            Section {
                ForEach(reminders.prefix(5)) { r in
                    ListRow(title: r.title, subtitle: r.remindAt.map { ReminderDates.label($0) }, symbol: "bell")
                }
            } header: { SectionHeader(title: "Reminders") }
            .listRowBackground(DS.Palette.surface)
        }
        // Notes that aren't meals or supplements (those already show above).
        let notes = store.logs(in: current).filter {
            !RecentMeals.isMeal($0) && $0.data["supplement"] == nil &&
                (search.isEmpty || ($0.note ?? "").localizedCaseInsensitiveContains(search))
        }
        if !notes.isEmpty {
            Section {
                ForEach(Array(notes.prefix(5))) { log in logRow(log) }
            } header: { SectionHeader(title: "Notes") }
            .listRowBackground(DS.Palette.surface)
        }
        if !store.metrics(in: current).isEmpty { chartsSection }
        Section {
            TextField("Add item", text: $newItem, prompt: Text.dsPrompt("Add item"))
                .autocorrectionDisabled()
                .focused($itemFieldFocused)
                .submitLabel(.done)
                .onSubmit {
                    let title = newItem
                    newItem = ""
                    Task { if !(await store.addItem(to: current, title: title)), newItem.isEmpty { newItem = title } }
                }
            Button("Log a note, number or photo", systemImage: "plus") { showLogSheet = true }
        } header: { SectionHeader(title: "Add") }
        .listRowBackground(DS.Palette.surface)
    }

    // MARK: Gym (Today | History | Progress)

    @ViewBuilder
    private var gymToday: some View {
        // One "Next workout" card (GymPlan: same workout and numbers as Home and the assistant), Start / Resume,
        // Other routine and Empty workout. Lifts, balance, gaps, PRs, physique, recovery, readiness, coach and
        // the classic view moved to Progress (see PROGRESS.md "Gym Today redesign").
        GymSyncStatusSection()   // only when the Hevy sync failed or is days old
        GymNextWorkoutCard(accent: accent)
        GymSorenessCard(accent: accent)   // one tap, only while today's soreness is missing
        GymWeeklyGoalCard(area: current, accent: accent)
        GymPendingUploadsSection(accent: accent)   // finished workouts Hevy didn't take yet (Retry)
        HabitsSection(area: current)
        itemsList(showEmpty: false)
        let reminders = store.reminders(in: current).filter { !$0.isDone }
        if !reminders.isEmpty {
            Section {
                ForEach(reminders.prefix(5)) { r in
                    ListRow(title: r.title, subtitle: r.remindAt.map { ReminderDates.label($0) }, symbol: "bell")
                }
            } header: { SectionHeader(title: "Reminders") }
            .listRowBackground(DS.Palette.surface)
        }
    }

    @ViewBuilder
    private var gymHistory: some View {
        let recent = model.workouts.sorted { $0.startTime > $1.startTime }.prefix(20)
        if recent.isEmpty {
            Section { connectHevyRow }.listRowBackground(DS.Palette.surface)
        } else {
            Section {
                // Each workout opens its sets; swipe to mark it "Not counted" (left out of goal and progress).
                ForEach(Array(recent)) { w in GymWorkoutRow(workout: w) }
                if model.workouts.count > recent.count {
                    NavigationLink { WorkoutHistoryView(accent: accent) } label: {
                        ListRow(title: "All workouts", subtitle: SiriSpeech.count(model.workouts.count, "workout"), symbol: "clock.arrow.circlepath", accent: accent)
                    }
                }
            } header: { SectionHeader(title: "Workouts") } footer: { Text("Swipe a workout to leave it out of your weekly goal and progress.") }
            .listRowBackground(DS.Palette.surface)
        }
        logsSection
    }

    /// Hevy data: weekly volume, recent PRs with the previous best, and lift trends; then any gym-area metrics.
    @ViewBuilder
    private var gymProgress: some View {
        let a = model.analysis
        if a.totalWorkouts == 0 {
            Section { connectHevyRow }.listRowBackground(DS.Palette.surface)
        } else {
            let weeks = Array(a.weeks.suffix(8))
            if !weeks.isEmpty {
                Section {
                    WeeklyVolumeChart(weeks: weeks, accent: accent)
                } header: { SectionHeader(title: "Weekly volume (\(model.useLbs ? "lb" : "kg"))") }
                .listRowBackground(DS.Palette.surface)
            }
            let prs = a.recentPRs.sorted { $0.date > $1.date }.prefix(5)
            if !prs.isEmpty {
                Section {
                    ForEach(Array(prs)) { pr in prRow(pr) }
                } header: { SectionHeader(title: "Recent PRs") } footer: { Text("Estimated one-rep max from your best set.") }
                .listRowBackground(DS.Palette.surface)
            }
            let lifts = a.lifts.sorted { $0.lastDate > $1.lastDate }.prefix(5)
            if !lifts.isEmpty {
                Section {
                    ForEach(Array(lifts)) { l in
                        // Opens the lift's chart, like the Lifts list; same "no change" rule (under 0.5% shows nothing).
                        NavigationLink { GymLiftDetailView(lift: l, accent: accent) } label: {
                            ListRow(title: l.title, subtitle: "Best \(Fmt.weight(l.bestE1RM, lbs: model.useLbs)) · last " + l.lastDate.formatted(.dateTime.month(.abbreviated).day())) {
                                if l.isStalled {
                                    RowValue(text: "Stalled")
                                } else if let t = l.trendPct, abs(t) >= 0.5 {
                                    RowValue(text: String(format: "%+.0f%%", t), color: GymTrend.color(t))
                                }
                            }
                        }
                    }
                } header: { SectionHeader(title: "Lifts") } footer: { Text("Change compares the best of the last 4 weeks with the 4 weeks before.") }
                .listRowBackground(DS.Palette.surface)
            }
        }
        GymProgressMoreSections(accent: accent) { showLegacy = true }   // moved from Today: lifts, balance, gaps, last workout, more
        if !store.metrics(in: current).isEmpty { chartsSection }
    }

    private func prRow(_ pr: PRRecord) -> some View {
        let lbs = model.useLbs
        let date = pr.date.formatted(.dateTime.month(.abbreviated).day())
        let hasPrevious = pr.previousBest > 0
        let gain = Fmt.weightValue(pr.e1rm - pr.previousBest, lbs: lbs)
        return ListRow(title: pr.title,
                       subtitle: hasPrevious ? "\(date) · previous best \(Fmt.weight(pr.previousBest, lbs: lbs))" : "\(date) · first record",
                       symbol: "trophy", accent: DS.Palette.positive) {
            RowValue(text: Fmt.weight(pr.e1rm, lbs: lbs) + (hasPrevious ? String(format: " (+%.0f)", gain) : ""), color: DS.Palette.positive)
        }
    }

    private var connectHevyRow: some View {
        NavigationLink { TrainingSettingsView() } label: {
            ListRow(title: model.hasHevy ? "No workouts synced yet" : "Connect Hevy",
                    subtitle: "Workouts, weekly volume and PRs come from Hevy", symbol: "figure.strengthtraining.traditional")
        }
    }

    // MARK: Items

    private var filteredItems: [Item] {
        store.items(in: current).filter { item in
            (statusFilter == nil || item.status == statusFilter) &&
            (tagFilter == nil || item.tags.contains(tagFilter!)) &&
            (priorityFilter == nil || item.priority == priorityFilter) &&
            (search.isEmpty || item.title.localizedCaseInsensitiveContains(search) || item.tags.contains { $0.localizedCaseInsensitiveContains(search) })
        }
    }

    private var itemsSection: some View { itemsList(showEmpty: true) }

    /// Add field + items grouped by due date. Autocorrect is off so pressing return never swaps the typed text.
    @ViewBuilder
    private func itemsList(showEmpty: Bool) -> some View {
        Section {
            TextField("Add item", text: $newItem, prompt: Text.dsPrompt("Add item"))
                .autocorrectionDisabled()
                .focused($itemFieldFocused)
                .submitLabel(.done)
                .onSubmit {
                    let title = newItem
                    newItem = ""
                    Task { if !(await store.addItem(to: current, title: title)), newItem.isEmpty { newItem = title } }
                }
        } header: {
            if tab == .log || tab == .today { SectionHeader(title: "To do") }
        }
        .listRowBackground(DS.Palette.surface)
        let groups = Summaries.group(filteredItems)
        if groups.isEmpty, showEmpty || !search.isEmpty {
            Section {
                if search.isEmpty {
                    EmptyState(symbol: "checklist", title: "No items yet",
                               message: "Things to do or track in \(current.name). Swipe right on one to finish it.",
                               actionTitle: "Add item") { itemFieldFocused = true }
                } else {
                    EmptyState(symbol: "checklist", title: "No matches")
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
        ForEach(groups, id: \.0) { group, items in
            Section {
                ForEach(items) { item in itemRow(item) }
            } header: { SectionHeader(title: group.rawValue) }
        }
    }

    @ViewBuilder
    private var filterMenu: some View {
        Menu("Filter", systemImage: "line.3.horizontal.decrease") {
            Picker("Status", selection: $statusFilter) {
                Text("Any status").tag(String?.none)
                ForEach(ItemStatus.all, id: \.0) { Text($0.1).tag(String?.some($0.0)) }
            }
            Picker("Priority", selection: $priorityFilter) {
                Text("Any priority").tag(Int?.none)
                ForEach(ItemStatus.priorities, id: \.0) { Text($0.1).tag(Int?.some($0.0)) }
            }
            let tags = Array(Set(store.items(in: current).flatMap(\.tags))).sorted()
            if !tags.isEmpty {
                Picker("Tag", selection: $tagFilter) {
                    Text("Any tag").tag(String?.none)
                    ForEach(tags, id: \.self) { Text($0).tag(String?.some($0)) }
                }
            }
        }
    }

    private func itemRow(_ item: Item) -> some View {
        NavigationLink {
            ItemDetailView(item: item)
        } label: {
            ListRow(title: item.title, subtitle: subtitle(item), symbol: item.isDone ? "checkmark.circle.fill" : "circle",
                    accent: item.isDone ? accent : DS.Palette.secondary, isDone: item.isDone) {
                if item.progress > 0, !item.isDone { ProgressRing(progress: Double(item.progress) / 100, accent: accent, lineWidth: 3, size: 20) }
            }
        }
        .listRowBackground(DS.Palette.surface)
        .swipeActions(edge: .leading) {
            Button(item.isDone ? "Reopen" : "Done", systemImage: item.isDone ? "arrow.uturn.backward" : "checkmark") {
                if !item.isDone { DS.Haptics.success() }
                Task { await store.setDone(item, !item.isDone) }
            }
            .tint(accent)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = item }
        }
    }

    private func subtitle(_ item: Item) -> String? {
        var parts: [String] = []
        if let due = item.dueDate { parts.append(due.formatted(.relative(presentation: .named))) }
        if ItemStatus.priorities.indices.contains(item.priority), item.priority > 0 { parts.append(ItemStatus.priorities[item.priority].1) }
        if !item.tags.isEmpty { parts.append(item.tags.joined(separator: ", ")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Logs

    /// Quick note field, a Log button for a number with a unit (feeds Charts), then logs by day. Tap a log to edit it.
    @ViewBuilder
    private var logsSection: some View {
        Section {
            TextField("Add a note", text: $newLog, prompt: Text.dsPrompt("Add a note"))   // single line: a vertical field never calls onSubmit
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit {
                    let note = newLog.trimmingCharacters(in: .whitespacesAndNewlines)
                    newLog = ""
                    guard !note.isEmpty else { return }
                    Task { if !(await store.addLog(to: current, note: note)), newLog.isEmpty { newLog = note } }
                }
            Button("Log a number or photo", systemImage: "plus") { showLogSheet = true }
        } header: {
            if tab == .log || tab == .history { SectionHeader(title: "Log") }
        }
        .listRowBackground(DS.Palette.surface)
        let logs = store.logs(in: current).filter { search.isEmpty || ($0.note ?? "").localizedCaseInsensitiveContains(search) }
        if logs.isEmpty {
            Section {
                if search.isEmpty {
                    EmptyState(symbol: "text.alignleft", title: "No logs yet",
                               message: "A diary for \(current.name): notes, and numbers like sleep quality or weight that become charts.",
                               actionTitle: "Log something") { showLogSheet = true }
                } else {
                    EmptyState(symbol: "text.alignleft", title: "No matches")
                }
            }
            .listRowBackground(DS.Palette.surface)
        } else {
            let byDay = Dictionary(grouping: logs) { Calendar.current.startOfDay(for: $0.loggedAt) }
            ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                Section {
                    ForEach(byDay[day] ?? []) { log in logRow(log) }
                } header: { SectionHeader(title: day.formatted(date: .abbreviated, time: .omitted)) }
                .listRowBackground(DS.Palette.surface)
            }
        }
    }

    private func logRow(_ log: LogEntry) -> some View {
        let itemTitle = log.itemId.flatMap { id in store.items.first { $0.id == id }?.title }
        let number: String? = log.data["value"]?.double.map { v in
            Summaries.number(v) + (log.data["unit"]?.string.map { Summaries.unitSuffix($0) } ?? "")
        }
        let hasPhoto = LogPhotos.name(log) != nil
        let title = log.note ?? log.data["metric"]?.string.map { MetricNames.name($0) } ?? itemTitle ?? (hasPhoto ? "Photo" : "Logged")
        return Button { editingLog = log } label: {
            ListRow(title: title, subtitle: [itemTitle, ReminderDates.clock(log.loggedAt)].compactMap { $0 }.joined(separator: " · "),
                    symbol: hasPhoto ? "photo" : nil) {
                if let number { RowValue(text: number) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) {
                Task {
                    if await store.perform({ try await $0.deleteLog(log.id) }) { LogPhotos.remove(LogPhotos.name(log)) }
                    await store.reload(["logs"])
                }
            }
        }
    }

    // MARK: Charts

    /// Metric names in display order: Health signals first, then the rest alphabetically.
    private var chartNames: [String] {
        let names = Set(store.metrics(in: current).map(\.name))
        let preferred = ["readiness", "sleep_hours", "steps", "active_energy", "resting_hr", "hrv", "bodyweight"]
        return preferred.filter(names.contains) + names.subtracting(preferred).sorted()
    }

    /// One range control for the whole page; each metric is a chart, or one line when it has nothing in range.
    @ViewBuilder
    private var chartsSection: some View {
        let names = chartNames
        if names.isEmpty {
            Section { emptyChartsRow }
                .listRowBackground(DS.Palette.surface)
        } else {
            Section { ChartRangePicker(range: $chartRange) }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: DS.Space.xs, bottom: 0, trailing: DS.Space.xs))
            let all = store.metrics(in: current)
            ForEach(names, id: \.self) { name in
                Section {
                    MetricChart(name: name, metrics: all.filter { $0.name == name }, range: chartRange, accent: accent)
                } header: { SectionHeader(title: MetricNames.name(name)) }
                .listRowBackground(DS.Palette.surface)
            }
        }
    }

    /// No metrics at all: one line with the way to get some.
    @ViewBuilder
    private var emptyChartsRow: some View {
        if Summaries.isHealthArea(current) {
            NavigationLink { TrainingSettingsView() } label: {
                ListRow(title: "Connect Apple Health", subtitle: "Steps, sleep, heart rate and weight show up here", symbol: "heart")
            }
        } else {
            Button { showLogSheet = true } label: {
                ListRow(title: "Log a number", subtitle: "Numbers you log here show up as charts", symbol: "chart.xyaxis.line")
            }
            .buttonStyle(.plain)
        }
    }
}

/// Labels for item status and priority.
enum ItemStatus {
    static let all: [(String, String)] = [("not_started", "Not started"), ("in_progress", "In progress"), ("blocked", "Blocked"), ("done", "Done")]
    static let priorities: [(Int, String)] = [(0, "No priority"), (1, "Low"), (2, "Medium"), (3, "High")]
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
