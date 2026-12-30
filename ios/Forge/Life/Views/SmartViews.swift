import SwiftUI

/// Search everything: items, logs, reminders, journal, captures, workouts, people, documents, subscriptions.
struct SearchView: View {
    @Environment(SmartStore.self) private var smart
    @Environment(LifeStore.self) private var store
    @Environment(ChatStore.self) private var chat
    @Environment(AreaLock.self) private var areaLock
    @Environment(AdminStore.self) private var admin
    @State private var query = ""
    @State private var filter: String?
    /// Sections showing every row (else the top 8).
    @State private var expanded: Set<String> = []
    @State private var searching = false   // opens with the keyboard up
    /// Search field was shown once (so Cancel can mean "close Search").
    @State private var didActivate = false
    /// False while a result is pushed on top, so leaving for a result never closes Search.
    @State private var onScreen = false
    /// A reminder result opens that reminder (it used to open the whole Reminders list).
    @State private var editingReminder: Reminder?
    @Environment(\.dismiss) private var dismiss
    /// Last few searches, newest first (on this device only).
    @AppStorage("search.recents") private var recentsRaw = ""
    private var recents: [String] { recentsRaw.split(separator: "\n").map(String.init) }

    private func remember(_ q: String) {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return }
        recentsRaw = ([q] + recents.filter { $0.caseInsensitiveCompare(q) != .orderedSame }).prefix(6).joined(separator: "\n")
    }

    /// On-device matches (instant, offline too) merged with the server's, ranked, minus anything in a
    /// Face ID-locked area.
    private func rankedResults() -> [GlobalSearch.Ranked] {
        guard SearchQuery.isSearchable(query) else { return [] }
        let concerts = ConcertsStore.shared.hasLoaded ? ConcertsStore.shared.concerts : []
        let local = GlobalSearch.local(query, items: store.items, reminders: store.reminders, people: admin.people,
                                       documents: admin.documents, concerts: concerts)
        // While a new query runs, rows from the previous one stay only if they still match.
        let server = smart.resultsQuery == query.trimmingCharacters(in: .whitespacesAndNewlines) ? smart.results
            : smart.results.filter { GlobalSearch.score(title: $0.title ?? "", other: $0.snippet ?? "", query: query) != nil }
        let all = GlobalSearch.merged(server: server, local: local, query: query)
        let locked = Set(store.areas.filter { !areaLock.isOpen($0) }.map(\.id))
        return locked.isEmpty ? all : all.filter { $0.result.areaId.map { !locked.contains($0) } ?? true }
    }

    var body: some View {
        let ranked = rankedResults()
        let results = ranked.map(\.result)
        List {
            if !SearchQuery.isSearchable(query) {
                if !recents.isEmpty {
                    Section {
                        ForEach(recents, id: \.self) { r in
                            Button { query = r } label: { ListRow(title: r, symbol: "clock.arrow.circlepath") }
                                .buttonStyle(.plain)
                        }
                        Button("Clear recent searches", role: .destructive) { recentsRaw = "" }.font(DS.Typo.caption)
                    } header: { SectionHeader(title: "Recent") }
                    .listRowBackground(DS.Palette.surface)
                }
                Section {
                    EmptyState(symbol: "magnifyingglass", title: "Search everything",
                               message: "Tasks, reminders, logs, workouts, people, documents and concerts. For questions like \"when did I last deadlift 200?\", ask the assistant.",
                               actionTitle: "Ask the assistant") { chat.open() }
                }
                .listRowBackground(DS.Palette.surface)
            } else if results.isEmpty && smart.isSearching && !LawnBrosSearchSection.hasHits(query) {
                // First search still running: a skeleton instead of a blank page.
                Section { DSSkeleton(lines: 2, showsBadge: false).padding(.vertical, DS.Space.xs) }
                    .listRowBackground(DS.Palette.surface)
                    .accessibilityLabel("Searching")
            } else if results.isEmpty && !smart.isSearching && !LawnBrosSearchSection.hasHits(query) {   // Lawn Bros results count as matches
                Section {
                    EmptyState(symbol: "magnifyingglass", title: "No matches for \"\(query)\"", message: "The assistant can look across everything and answer questions.",
                               actionTitle: "Ask the assistant") { chat.open(prefill: query) }
                }
                .listRowBackground(DS.Palette.surface)
            }
            let sections = GlobalSearch.sections(ranked)
            let types = sections.map(\.type)
            if SearchQuery.isSearchable(query), types.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.s) {
                        chip("All", selected: filter == nil) { filter = nil }
                        ForEach(types, id: \.self) { t in chip(label(t), selected: filter == t) { filter = t } }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: DS.Space.m, bottom: 0, trailing: DS.Space.m))
            }
            // Best section first, best row first; a long section shows its top 8 until "Show all".
            let shown = !SearchQuery.isSearchable(query) ? [] : sections.filter { filter == nil || $0.type == filter }
            ForEach(shown, id: \.type) { section in
                Section {
                    let limit = filter == nil && !expanded.contains(section.type) ? 8 : Int.max
                    ForEach(section.results.prefix(limit), id: \.rowId) { r in row(r) }
                    if section.results.count > limit {
                        Button("Show all \(section.results.count)") { expanded.insert(section.type) }
                            .font(DS.Typo.caption)
                    }
                } header: { SectionHeader(title: label(section.type)) }
                .listRowBackground(DS.Palette.surface)
            }
            LawnBrosSearchSection(query: query)   // Lawn Bros jobs, customers, leads (only when signed in)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search everything")
        .task {
            guard !didActivate else { return }   // only the first time; coming back from a result keeps the field as it was
            try? await Task.sleep(for: .milliseconds(350))
            searching = true
        }
        .onChange(of: searching) { was, now in
            if now { didActivate = true }
            // Cancel in the search field closes Search in one tap instead of leaving an empty Search page.
            if was, !now, didActivate, onScreen { dismiss() }
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .task(id: query) {
            try? await Task.sleep(nanoseconds: 250_000_000)   // debounce typing
            guard !Task.isCancelled else { return }
            filter = nil
            expanded = []
            await smart.search(query)
        }
        .onSubmit(of: .search) { remember(query) }
        .sheet(item: $editingReminder, onDismiss: { onScreen = true }) { ReminderEditor(reminder: $0) }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(DS.Typo.caption)
                .padding(.horizontal, DS.Space.m).padding(.vertical, DS.Space.s)
                .foregroundStyle(selected ? Color.white : DS.Palette.primary)
                .background(selected ? DS.Palette.accent : DS.Palette.surface, in: Capsule())
                .frame(minHeight: DS.Layout.minTouch)   // 44 pt touch target around the chip
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func row(_ r: SearchResult) -> some View {
        let subtitle = [r.snippet, r.date.flatMap(LifeCoding.parse)?.formatted(date: .abbreviated, time: .omitted)].compactMap { $0 }.joined(separator: " · ")
        if r.type == "item", let item = store.items.first(where: { $0.id == r.id }) {
            NavigationLink { ItemDetailView(item: item) } label: { ListRow(title: r.title ?? "", subtitle: subtitle.nilIfEmpty, symbol: symbol(r.type)) }
                .simultaneousGesture(TapGesture().onEnded { remember(query); onScreen = false })
        } else if r.type == "reminder", let reminder = store.reminders.first(where: { $0.id == r.id }) {
            Button {
                remember(query)
                onScreen = false   // a sheet over Search must not read as "Cancel" and close it
                editingReminder = reminder
            } label: {
                ListRow(title: r.title ?? "", subtitle: subtitle.nilIfEmpty, symbol: symbol(r.type), isDone: reminder.isDone)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the reminder")
        } else if r.type == "reminder" {
            NavigationLink { RemindersView() } label: { ListRow(title: r.title ?? "", subtitle: subtitle.nilIfEmpty, symbol: symbol(r.type)) }
                .simultaneousGesture(TapGesture().onEnded { remember(query); onScreen = false })
        } else if r.type == "person" {
            NavigationLink { PersonDetailView(personId: r.id) } label: { ListRow(title: r.title ?? "", subtitle: subtitle.nilIfEmpty, symbol: symbol(r.type)) }
                .simultaneousGesture(TapGesture().onEnded { remember(query); onScreen = false })
        } else if let destination = Self.destination(r.type) {
            // Documents, journal, captures and concerts open their screen (they used to be dead rows).
            NavigationLink { destination } label: { ListRow(title: r.title ?? "", subtitle: subtitle.nilIfEmpty, symbol: symbol(r.type)) }
                .simultaneousGesture(TapGesture().onEnded { remember(query); onScreen = false })
        } else {
            ListRow(title: r.title ?? "", subtitle: subtitle.nilIfEmpty, symbol: symbol(r.type))
        }
    }

    /// The screen a result type lives on, when it has one.
    private static func destination(_ type: String) -> AnyView? {
        switch type {
        case "document": return AnyView(DocumentsView())
        case "journal": return AnyView(JournalView())
        case "capture": return AnyView(InboxView())
        case "concert": return AnyView(ConcertsView())
        default: return nil
        }
    }

    private func label(_ type: String) -> String {
        ["item": "Items", "log": "Logs", "reminder": "Reminders", "journal": "Journal", "capture": "Captures", "workout": "Workouts",
         "exercise": "Exercises", "person": "People", "document": "Documents", "subscription": "Subscriptions", "concert": "Concerts"][type] ?? type.capitalizedFirst
    }

    private func symbol(_ type: String) -> String {
        ["item": "circle", "log": "text.alignleft", "reminder": "bell", "journal": "book", "capture": "tray", "workout": "dumbbell",
         "exercise": "figure.strengthtraining.traditional", "person": "person", "document": "doc", "subscription": "creditcard", "concert": "music.mic"][type] ?? "circle"
    }
}

/// Insights on Today: only real findings with their sample size. Swipe to dismiss.
struct InsightsSection: View {
    @Environment(SmartStore.self) private var smart

    var body: some View {
        if !smart.insights.isEmpty {
            Section {
                ForEach(smart.insights.prefix(3)) { i in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.text).font(DS.Typo.body)
                        if let n = i.sampleSize { Text("Based on \(n) data points").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
                    }
                    .padding(.vertical, DS.Space.xs)
                    .swipeActions(edge: .trailing) {
                        Button("Dismiss", systemImage: "xmark") { Task { await smart.dismiss(i) } }
                    }
                }
            } header: { SectionHeader(title: "Insights") }
            .listRowBackground(DS.Palette.surface)
        }
    }
}
