import SwiftUI

/// Settings for the life dashboard. The existing Forge settings (Hevy, Apple Health, coach) open from here unchanged.
struct LifeSettingsView: View {
    @Environment(LifeStore.self) private var store
    @Environment(CloudSync.self) private var cloud
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { CloudSettingsView() } label: {
                        row("Cloud sync", "icloud", detail: cloudDetail)
                    }
                } header: { Text("Account") }
                .listRowBackground(DS.Palette.surface)

                Section {
                    NavigationLink { AreasSettingsView() } label: { row("Areas", "square.grid.2x2") }
                    NavigationLink { FeaturesSettingsView() } label: { row("Features", "switch.2") }
                    NavigationLink { RemindersSettingsView() } label: { row("Reminders and notifications", "bell") }
                    if store.isEnabled(.calendar) {
                        NavigationLink { CalendarSettingsView() } label: { row("Calendar", "calendar") }
                    }
                } header: { Text("Dashboard") }
                .listRowBackground(DS.Palette.surface)

                Section {
                    NavigationLink { TrainingSettingsView() } label: {
                        row("Training & health", "figure.strengthtraining.traditional",
                            detail: model.hasHevy ? "Hevy and Apple Health" : "Add your Hevy key")
                    }
                } header: { Text("Training") }
                .listRowBackground(DS.Palette.surface)

                Section {
                    NavigationLink { APIKeysSettingsView() } label: {
                        row("API keys", "key", detail: model.hasClaude ? nil : "Add your Claude key")
                    }
                    NavigationLink { MemorySettingsView() } label: { row("Memory", "brain") }
                    NavigationLink { ConnectorSettingsView() } label: { row("Use Forge in Claude", "link") }
                } header: { Text("Assistant") }
                .listRowBackground(DS.Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Settings")
        }
    }

    private var cloudDetail: String {
        if case .signedIn(let email) = cloud.auth { return email.isEmpty ? "Signed in" : email }
        return "Not signed in"
    }

    /// One settings row: monochrome symbol, title and an optional secondary line.
    private func row(_ title: String, _ symbol: String, detail: String? = nil) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.Typo.body).foregroundStyle(DS.Palette.primary)
                if let detail { Text(detail).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(DS.Palette.secondary)
        }
    }
}

/// Reorder, pin, hide, recolor and delete areas.
struct AreasSettingsView: View {
    @Environment(LifeStore.self) private var store
    @State private var editing: Area?
    @State private var showNew = false

    var body: some View {
        List {
            SignInNotice()
            Section {
                ForEach(store.areas) { area in
                    HStack(spacing: DS.Space.m) {
                        Image(systemName: area.symbol)
                            .foregroundStyle(DS.Palette.area(hex: area.color, kind: area.kind))
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(area.name).font(DS.Typo.body).foregroundStyle(area.hidden ? DS.Palette.secondary : DS.Palette.primary)
                            Text(area.hidden ? "Hidden" : area.pinned ? "On Home" : "Not on Home")
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { editing = area }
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .bottomBar) { Button("New area", systemImage: "plus") { showNew = true } }
        }
        .sheet(item: $editing) { AreaEditor(area: $0) }
        .sheet(isPresented: $showNew) { AreaEditor(area: nil) }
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
    }
}
