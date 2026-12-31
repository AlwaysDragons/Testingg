import SwiftUI

/// Settings → Training & health: Hevy, Apple Health, the gym coach, training days and units, in the app's
/// own style. Uses the same AppModel state as the original Forge settings screen, which stays unchanged.
struct TrainingSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmClear = false

    private let weekdays: [(Int, String)] = [(2, "M"), (3, "T"), (4, "W"), (5, "T"), (6, "F"), (7, "S"), (1, "S")]

    var body: some View {
        @Bindable var model = model
        Form {
            // Sync status first: what's happening, or what went wrong (the old screen hid errors).
            if model.isSyncing || model.errorMessage != nil || model.demoMode {
                Section {
                    if model.isSyncing {
                        HStack(spacing: DS.Space.m) {
                            ProgressView()
                            Text(model.syncStatus.isEmpty ? "Syncing…" : model.syncStatus).foregroundStyle(DS.Palette.secondary)
                        }
                    } else if let error = model.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(DS.Palette.critical)
                    } else if model.demoMode {
                        Label("Showing sample data. Add your Hevy key to see your own workouts.", systemImage: "info.circle")
                            .foregroundStyle(DS.Palette.secondary)
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }

            Section {
                if model.hasHevy {
                    Button { sync(full: false) } label: { Label("Sync now", systemImage: "arrow.triangle.2.circlepath") }
                        .disabled(model.isSyncing)
                    LabeledContent("Workouts", value: "\(model.workouts.count)")
                    if let d = model.lastHevySync {
                        LabeledContent("Last sync", value: d.formatted(.relative(presentation: .named)))
                    }
                    NavigationLink { RoutineAutoUpdateView() } label: {
                        LabeledContent("Routine auto-update", value: RoutineAutoUpdate.shared.enabled ? "On" : "Off")
                    }
                } else {
                    NavigationLink { APIKeysSettingsView() } label: { Label("Add your Hevy key", systemImage: "key") }
                }
            } header: { Text("Hevy") } footer: {
                Text(model.hasHevy ? "Syncs new workouts on launch and when you pull to refresh." : "Needs Hevy Pro: hevy.com → Settings → Developer.")
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                Button { sync(full: false) } label: {
                    Label(model.health.lastUpdated == nil ? "Connect Apple Health" : "Refresh Apple Health", systemImage: "heart")
                }
                .disabled(model.isSyncing)
                if let d = model.health.lastUpdated {
                    LabeledContent("Updated", value: d.formatted(.relative(presentation: .named)))
                }
            } header: { Text("Apple Health") } footer: {
                Text("Reads sleep, HRV, resting heart rate, steps, energy, weight, body fat, VO₂ max, protein and calories. Nothing is written. If nothing shows up, allow access in the Health app → Sharing → Apps → Forge.")
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                Toggle("Detect from my workouts", isOn: $model.autoSchedule)
                HStack(spacing: DS.Space.s) {
                    ForEach(weekdays, id: \.0) { wd, label in
                        let on = model.trainingDays.contains(wd)
                        Button {
                            model.autoSchedule = false
                            if model.manualDays.contains(wd) { model.manualDays.remove(wd) } else { model.manualDays.insert(wd) }
                            DS.Haptics.tap()
                        } label: {
                            Text(label).font(DS.Typo.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(Circle().fill(on ? DS.Palette.accent : DS.Palette.background))
                                .foregroundStyle(on ? Color.white : DS.Palette.secondary)
                        }
                        .buttonStyle(.borderless)   // each day its own tap target inside the row
                        .accessibilityLabel(Calendar.current.weekdaySymbols[wd - 1])
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, DS.Space.xs)
            } header: { Text("Training days") } footer: {
                Text(model.autoSchedule ? "Picked from the days you usually train. Tap a day to set them yourself." : "Tap the days you plan to train.")
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                Picker("Model", selection: $model.aiModel) {
                    ForEach(ClaudeClient.models, id: \.id) { Text($0.name).tag($0.id) }
                }
                TextField("Goals and notes (e.g. lean bulk, bad left shoulder)", text: $model.goals, prompt: Text.dsPrompt("Goals and notes (e.g. lean bulk, bad left shoulder)"), axis: .vertical)
                    .lineLimit(2...5)
            } header: { Text("Gym coach") } footer: {
                Text("Uses your Claude key from API keys.")
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                ForEach(Modality.allCases) { m in
                    Toggle(m.name, isOn: Binding(
                        get: { model.amenities.contains(m) },
                        set: { if $0 { model.amenities.insert(m) } else { model.amenities.remove(m) } }
                    ))
                }
            } header: { Text("Recovery at my gym") }
            .listRowBackground(DS.Palette.surface)

            Section {
                Toggle("Pounds and inches", isOn: $model.useLbs)
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                if model.hasHevy {
                    Button("Full resync (all history)") { sync(full: true) }.disabled(model.isSyncing)
                }
                if !model.hasHevy { Button("Load sample data") { model.loadDemo(); DS.Haptics.success() } }
                Button("Clear cached workouts and health data", role: .destructive) { confirmClear = true }
            } header: { Text("Data") }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Training & health")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refreshAll() }
        .confirmationDialog("Delete cached workouts, health data and coach chat?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { model.clearData() }
        } message: { Text("Your dashboard in the cloud isn't affected. A sync downloads it again.") }
    }

    private func sync(full: Bool) {
        DS.Haptics.tap()
        Task {
            await model.refreshAll(full: full)
            if model.errorMessage == nil { DS.Haptics.success() } else { DS.Haptics.warning() }
        }
    }
}
