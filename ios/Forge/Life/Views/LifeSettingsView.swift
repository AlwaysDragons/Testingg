import SwiftUI

/// Settings for the life dashboard. The existing Forge settings (Hevy, Apple Health, coach) open from here unchanged.
struct LifeSettingsView: View {
    @Environment(LifeStore.self) private var store
    @Environment(CloudSync.self) private var cloud
    @Environment(AppModel.self) private var model
    @AppStorage(ChatStore.hevyAutoApplyKey) private var hevyAutoApply = false
    /// On by default (the user asked for it); `AutoApply.isOn` reads the same default.
    @AppStorage(AutoApply.key) private var autoApplyEdits = true
    @Environment(EverydayStore.self) private var everyday
    @Environment(AdminStore.self) private var admin
    @Environment(ReminderSync.self) private var reminderSync
    @Environment(CalendarService.self) private var calendar
    @State private var exportURL: URL?
    @State private var exportFailed = false
    @State private var lockError: String?
    @State private var search = ""
    /// Re-tapping Settings in the tab bar goes back to the first Settings page (`TabReselects`).
    @Environment(\.tabReselects) private var reselects
    @State private var atRoot = true
    @State private var stackId = 0

    var body: some View {
        NavigationStack {
            Form {
                if !search.trimmingCharacters(in: .whitespaces).isEmpty {
                    searchResults
                } else {
                    Section {
                        NavigationLink { CloudSettingsView() } label: {
                            row("Cloud sync", "icloud", detail: cloudDetail)
                        }
                    } header: { Text("Account and sync") }
                    .listRowBackground(DS.Palette.surface)

                    Section {
                        NavigationLink { AreasSettingsView() } label: { row("Areas", "square.grid.2x2") }
                        NavigationLink { FeaturesSettingsView() } label: { row("Features", "switch.2") }
                    } header: { Text("Home") }
                    .listRowBackground(DS.Palette.surface)

                    Section {
                        NavigationLink { RemindersSettingsView() } label: {
                            row("Reminders and notifications", "bell", detail: remindersDetail, color: DS.Palette.area(.tasks))
                        }
                        NavigationLink { LiveActivitySettingsView() } label: { row("Live Activities", "platter.filled.bottom.iphone", detail: "Shift, packages, route day, focus, workouts") }
                        NavigationLink { JournalSettingsView() } label: { row("Journal", "book", detail: JournalSettingsView.detail(store.settings)) }
                    } header: { Text("Notifications") }
                    .listRowBackground(DS.Palette.surface)

                    Section {
                        if store.isEnabled(.money) {
                            NavigationLink { FinanceAreaHost() } label: { row("Money", DSArea.money.symbol, detail: "Budget, categories, subscriptions and savings") }
                        }
                        NavigationLink { PaycheckView() } label: { row("YMCA pay", "dollarsign.circle", detail: "Rate, pay periods and the Calendar shifts it counts") }
                    } header: { Text("Money and pay") }
                    .listRowBackground(DS.Palette.surface)

                    if store.isEnabled(.calendar) {
                        Section {
                            NavigationLink { CalendarSettingsView() } label: { row("Calendar", "calendar", detail: calendarDetail, color: DS.Palette.area(.calendar)) }
                        } header: { Text("Calendars") }
                        .listRowBackground(DS.Palette.surface)
                    }

                    Section {
                        NavigationLink { TrainingSettingsView() } label: {
                            row("Hevy", DSArea.gym.symbol, detail: hevyDetail, color: DS.Palette.area(.gym))
                        }
                        NavigationLink { TrainingSettingsView() } label: {
                            row("Apple Health", DSArea.health.symbol, detail: healthDetail, color: DS.Palette.area(.health))
                        }
                    } header: { Text("Health and Hevy") }
                    .listRowBackground(DS.Palette.surface)

                    Section {
                        NavigationLink { APIKeysSettingsView() } label: {
                            row("API keys", "key", detail: model.hasClaude ? nil : "Add your Claude key")
                        }
                        NavigationLink { MemorySettingsView() } label: { row("Memory", "brain") }
                        NavigationLink { ConnectorSettingsView() } label: { row("Use Forge in Claude", "link") }
                        NavigationLink { VoiceSettingsView() } label: { row("Voice mode", "waveform") }
                        NavigationLink { SiriShortcutsView() } label: { row("Siri and Shortcuts", "mic", detail: "Add Lawn Bros jobs, log hangouts and more by voice") }
                        NavigationLink { GmailSettingsView() } label: { row("Gmail", "envelope", detail: GmailAuth.shared.statusLine) }
                        NavigationLink { OrdersSettingsView() } label: { row("Orders and packages", "shippingbox") }
                        NavigationLink { ConcertsView() } label: { row("Concerts", "music.mic", detail: "Shows Claude Duet finds near you") }
                        Toggle(isOn: $autoApplyEdits) {
                            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                Text("Apply edits without asking")
                                Text("Changes to Hevy workouts and routines, reminders and calendar events apply right away, with Undo. Deletes, sends and new items still ask.")
                                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            }
                        }
                        Toggle(isOn: $hevyAutoApply) {
                            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                Text("Apply Hevy changes right away")
                                Text("Skips Confirm for workouts and routines. Calendar and Lawn Bros still ask.")
                                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            }
                        }
                    } header: { Text("Assistant") }
                    .listRowBackground(DS.Palette.surface)

                    Section {
                        DSAppearancePicker()
                        DSBackgroundStylePicker()
                        DSBackgroundAccentPicker()
                        DSHapticsToggle()
                        Toggle(isOn: Binding(get: { model.useLbs }, set: { model.useLbs = $0 })) {
                            row("Pounds and inches", "ruler", detail: model.useLbs ? "lb, in · the assistant uses these too" : "kg, cm · the assistant uses these too")
                        }
                    } header: { Text("Appearance") }
                    .listRowBackground(DS.Palette.surface)

                    Section {
                        if let url = exportURL {
                            ShareLink(item: url) { row("Share export", "square.and.arrow.up", detail: url.lastPathComponent) }
                        } else {
                            Button {
                                exportURL = DataExport.write(store: store, everyday: everyday, admin: admin)
                                exportFailed = exportURL == nil
                            } label: {
                                row("Export my data", "square.and.arrow.down",
                                    detail: exportFailed ? "Needs attention · Couldn't write the export file. Try again."
                                        : "Areas, items, logs, metrics, reminders, check-ins and people as JSON")
                            }
                            .buttonStyle(.plain)
                        }
                        NavigationLink { JunkReviewView() } label: {
                            row("Review junk", "trash", detail: "Stray test to-dos and test leads, deleted only after you pick them", color: DS.Palette.secondary)
                        }
                        Toggle(isOn: Binding(get: { AppLock.shared.enabled }, set: { on in
                            Task { lockError = await AppLock.shared.setEnabled(on) ? nil : "Face ID or your passcode is needed to change this." }
                        })) {
                            row("Lock Forge with Face ID", "faceid", detail: lockError ?? (AppLock.shared.enabled ? "On · asks when you come back to the app" : "Off · saved on this device only"))
                        }
                    } header: { Text("Data") } footer: {
                        // Which build is installed, so a sideloaded copy can be told apart from an older one.
                        Text("Forge \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
                    }
                    .listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Settings")
            .searchable(text: $search, prompt: "Search settings")
            .onAppear { atRoot = true }
            .onDisappear {
                atRoot = false
                exportURL = nil   // the next export is fresh, never a stale file from earlier
            }
            .onChange(of: reselects.count(.settings)) { _, _ in
                if TabReselectAction.decide(atRoot: atRoot, pushed: false) == .popToRoot { stackId += 1 }
            }
        }
        .id(stackId)
    }

    /// Settings pages matching the search, each opening its page.
    @ViewBuilder
    private var searchResults: some View {
        let hits = SettingsSearch.matches(search, calendarOn: store.isEnabled(.calendar))
        Section {
            if hits.isEmpty {
                DSEmptyState(symbol: "magnifyingglass", title: "No settings match", message: "Try a word like notifications, Gmail or theme.", compact: true)
            }
            ForEach(hits) { e in
                NavigationLink { destination(e.id) } label: { row(e.title, e.symbol) }
            }
        }
        .listRowBackground(DS.Palette.surface)
    }

    @ViewBuilder
    private func destination(_ d: SettingsSearch.Destination) -> some View {
        switch d {
        case .cloud: CloudSettingsView()
        case .areas: AreasSettingsView()
        case .features: FeaturesSettingsView()
        case .reminders: RemindersSettingsView()
        case .calendar: CalendarSettingsView()
        case .training: TrainingSettingsView()
        case .apiKeys: APIKeysSettingsView()
        case .memory: MemorySettingsView()
        case .connector: ConnectorSettingsView()
        case .voice: VoiceSettingsView()
        case .siri: SiriShortcutsView()
        case .gmail: GmailSettingsView()
        case .orders: OrdersSettingsView()
        case .concerts: ConcertsView()
        case .liveActivities: LiveActivitySettingsView()
        case .appearance:
            Form {
                Section {
                    DSAppearancePicker()
                    DSBackgroundStylePicker()
                    DSBackgroundAccentPicker()
                    DSHapticsToggle()
                }
                .listRowBackground(DS.Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Appearance")
            .navigationBarTitleDisplayMode(.inline)
        case .junk: JunkReviewView()
        case .money: FinanceAreaHost()
        case .pay: PaycheckView()
        }
    }

    private var hevyDetail: String {
        guard model.hasHevy else { return "Not connected · add your key" }
        if let e = model.errorMessage, e.hasPrefix("Hevy") { return "Needs attention · " + e }
        return model.lastHevySync.map { "Connected · synced \($0.formatted(.relative(presentation: .named)))" } ?? "Connected · not synced yet"
    }

    private var healthDetail: String {
        guard let updated = model.health.lastUpdated else { return "Not connected" }
        let check = model.readinessCheck
        if check.missing.count == 3 { return "Needs attention · no HRV, resting HR or sleep in 2 days" }
        return "Connected · read \(updated.formatted(.relative(presentation: .named)))"
    }

    private var remindersDetail: String {
        let alerts = store.settings?.notificationsEnabled == true ? "Alerts on" : "Alerts off"
        guard reminderSync.authorized else { return alerts + " · Apple Reminders not connected" }
        if let e = reminderSync.lastError, !e.isEmpty { return "Needs attention · " + e }
        return alerts + " · " + (reminderSync.lastSynced.map { "Apple Reminders synced \($0.formatted(.relative(presentation: .named)))" } ?? "Apple Reminders connected")
    }

    private var calendarDetail: String {
        guard calendar.authorized else { return "Needs access · tap to connect" }
        let shown = calendar.calendars.filter { !calendar.hidden.contains($0.calendarIdentifier) }.count
        return "Connected · \(shown) calendar\(shown == 1 ? "" : "s") on Today"
    }

    private var cloudDetail: String {
        if case .signedIn(let email) = cloud.auth { return email.isEmpty ? "Signed in" : email }
        return "Not signed in"
    }

    /// One settings row: a tinted icon badge (area color where there is one), the title, one detail line
    /// (wraps to two) and, when something needs fixing, one "Needs attention" chip instead of a text prefix.
    private func row(_ title: String, _ symbol: String, detail: String? = nil, color: Color = DS.Palette.accent) -> some View {
        let prefix = "Needs attention · "
        let attention = detail?.hasPrefix(prefix) == true || detail?.hasPrefix("Needs access") == true
        let shown = detail.map { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : $0 }
        return HStack(spacing: DS.Space.sm) {
            DSIconBadge(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(title).font(DS.Typo.body).foregroundStyle(DS.Palette.primary).dsLineLimit(2)
                if let shown { Text(shown).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2) }
            }
            Spacer(minLength: DS.Space.s)
            if attention { DSChip(urgency: .attention, text: "Fix") }
        }
        .frame(minHeight: DS.Layout.minTouch)
        .accessibilityElement(children: .combine)
    }
}

/// Reorder, pin, hide, recolor and delete areas.
struct AreasSettingsView: View {
    @Environment(LifeStore.self) private var store
    @State private var editing: Area?
    @State private var showNew = false
    @State private var showHomeEditor = false

    var body: some View {
        List {
            SignInNotice()
            Section {
                // The same editor Home opens: widgets, sizes, order, Smart order and reset.
                Button { showHomeEditor = true } label: {
                    ListRow(title: "Home widgets", subtitle: "\(HomeLayoutStore.shared.layout.widgets.count) on Home", symbol: "square.grid.2x2") {
                        Image(systemName: "chevron.right").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            .listRowBackground(DS.Palette.surface)
            Section {
                if store.areas.isEmpty {
                    if store.hasLoaded {
                        DSEmptyState(symbol: "square.grid.2x2", title: "No areas yet", actionTitle: "New area") { showNew = true }
                    } else {
                        ForEach(0..<4, id: \.self) { _ in DSSkeleton(lines: 1).padding(.vertical, DS.Space.xs) }
                    }
                }
                ForEach(store.areas) { area in
                    HStack(spacing: DS.Space.sm) {
                        DSIconBadge(symbol: area.symbol, color: DS.Palette.area(for: area))
                            .opacity(area.hidden ? 0.5 : 1)
                        Text(area.name).font(DS.Typo.body)
                            .foregroundStyle(area.hidden ? DS.Palette.secondary : DS.Palette.primary)
                            .dsLineLimit(2)
                        Spacer(minLength: DS.Space.s)
                        // One status chip: on Home (area color), not on Home or hidden (neutral).
                        if area.hidden { DSChip("Hidden", symbol: "eye.slash") }
                        else if area.pinned { DSChip("On Home", color: DS.Palette.area(for: area)) }
                        else { DSChip("Not on Home", style: .outline) }
                    }
                    .frame(minHeight: DS.Layout.minTouch)
                    .contentShape(Rectangle())
                    .onTapGesture { editing = area }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Edit area")
                    .swipeActions(edge: .trailing) {
                        Button(area.hidden ? "Show" : "Hide", systemImage: area.hidden ? "eye" : "eye.slash") {
                            Task { await store.updateArea(area, ["hidden": .bool(!area.hidden)]) }
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button(area.pinned ? "Unpin" : "Pin", systemImage: area.pinned ? "pin.slash" : "pin") {
                            Task { await store.updateArea(area, ["pinned": .bool(!area.pinned)]) }
                        }
                        .tint(DS.Palette.accent)
                    }
                }
                .onMove { from, to in
                    var ordered = store.areas
                    ordered.move(fromOffsets: from, toOffset: to)
                    Task { await store.reorder(ordered) }
                }
            } footer: {
                Text("Drag to reorder Home. Swipe to pin or hide.")
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Areas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .bottomBar) { Button("New area", systemImage: "plus") { showNew = true } }
        }
        .sheet(item: $editing) { AreaEditor(area: $0) }
        .sheet(isPresented: $showNew) { AreaEditor(area: nil) }
        .sheet(isPresented: $showHomeEditor) { HomeEditor() }
    }
}

/// Every feature beyond the core starts off; switch on what you want.
struct FeaturesSettingsView: View {
    @Environment(LifeStore.self) private var store

    var body: some View {
        Form {
            SignInNotice()
            Section {
                ForEach(Feature.allCases) { feature in
                    Toggle(feature.title, isOn: Binding(
                        get: { store.isEnabled(feature) },
                        set: { on in Task { await store.setFeature(feature, on) } }
                    ))
                }
            } footer: {
                Text("Features stay out of sight until you turn them on.")
            }
            .listRowBackground(DS.Palette.surface)
            .disabled(store.settings == nil)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Features")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings → Money: the finance area's page (created as "Money" the first time, like Home's menu).
private struct FinanceAreaHost: View {
    @Environment(LifeStore.self) private var store
    @State private var area: Area?
    @State private var failed = false

    var body: some View {
        Group {
            if let area = store.area(area?.id) ?? area {
                AreaDetailView(area: area)
            } else if failed {
                DSErrorState(title: "Couldn't open Money", message: "Check your connection and try again.", retryTitle: "Try again") { await load() }
                    .padding(DS.Space.m)
            } else {
                ScrollView { DSSkeleton(lines: 4).dsCard().padding(DS.Space.m) }
            }
        }
        .dsScreen()
        .task { if area == nil { await load() } }
    }

    private func load() async {
        failed = false
        area = await store.financeArea()
        failed = area == nil
    }
}
