import SwiftUI

/// Gym → Routines → Auto-update (also Settings → Training & health): turn the daily update on, pick the
/// routines it may change (none until you choose), preview, apply, and undo recent updates.
struct RoutineAutoUpdateView: View {
    @Environment(AppModel.self) private var model
    var accent: Color = DS.Palette.accent
    @State private var routines: [[String: Any]] = []
    @State private var loading = true
    @State private var error: String?
    @State private var undoing: UUID?
    @State private var undoError: String?

    private struct Row: Identifiable {
        let id: String
        let title: String
        let detail: String
    }

    private var rows: [Row] {
        routines.compactMap { r in
            guard let id = r["id"] as? String, !id.isEmpty else { return nil }
            let n = ((r["exercises"] as? [[String: Any]]) ?? []).count
            return Row(id: id, title: (r["title"] as? String)?.nilIfBlank ?? "Routine", detail: "\(n) exercise\(n == 1 ? "" : "s")")
        }
    }

    var body: some View {
        @Bindable var auto = RoutineAutoUpdate.shared
        let chosen = routines.filter { auto.isSelected(($0["id"] as? String) ?? "") }
        List {
            Section {
                Toggle("Update daily", isOn: $auto.enabled).tint(accent)
                    .onChange(of: auto.enabled) { _, _ in DS.Haptics.selection() }
            } footer: {
                Text("Once a day, right after Hevy syncs, Forge sets the weights, reps and rest of the routines you pick from your recent workouts, with the same rule as Next workout. Exercises, their order, sets and notes never change. Every update can be undone.")
            }
            .listRowBackground(DS.Palette.surface)

            if auto.enabled || auto.lastRun != nil {
                Section {
                    LabeledContent("Last run", value: auto.lastRun.map { Summaries.relative($0, now: Date()) } ?? "Not yet")
                    if let next = auto.nextRunText() { LabeledContent("Next run", value: next) }
                    if let text = auto.lastRunText { LabeledContent("Result", value: text) }
                    if let e = auto.lastError {
                        Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(DS.Palette.critical).font(DS.Typo.caption)
                    }
                } footer: {
                    Text("It doesn't run when the last Hevy sync failed, and it changes a routine only after a new workout with its exercises.")
                }
                .listRowBackground(DS.Palette.surface)
            }

            Section {
                if loading && routines.isEmpty {
                    DSSkeleton(lines: 3).padding(.vertical, DS.Space.s)
                } else if let error {
                    DSErrorState(title: "Couldn't load your routines", message: error) { await load() }
                } else if rows.isEmpty {
                    DSEmptyState(symbol: "list.bullet.rectangle", title: "No routines in Hevy",
                                 message: "Make a routine in Hevy, then pick it here.", color: accent)
                } else {
                    ForEach(rows) { row in
                        let on = auto.isSelected(row.id)
                        Button {
                            auto.toggle(id: row.id, title: row.title)
                            DS.Haptics.selection()
                        } label: {
                            ListRow(title: row.title, subtitle: row.detail, symbol: on ? "checkmark.circle.fill" : "circle", accent: on ? accent : DS.Palette.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(row.title)
                        .accessibilityValue(row.detail)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityHint(on ? "Stops updating this routine" : "Lets Forge update this routine")
                    }
                }
            } header: { Text("Routines it may change") } footer: {
                if !rows.isEmpty { Text(chosen.isEmpty ? "None picked yet." : "\(chosen.count) picked.") }
            }
            .listRowBackground(DS.Palette.surface)

            if !rows.isEmpty {
                Section {
                    NavigationLink {
                        RoutineUpdatePreviewView(routines: chosen, accent: accent)
                    } label: {
                        Label("Preview changes", systemImage: "eye")
                    }
                    .disabled(chosen.isEmpty)
                    .accessibilityHint(chosen.isEmpty ? "Pick a routine first" : "Shows what would change before anything is sent to Hevy")
                }
                .listRowBackground(DS.Palette.surface)
            }

            if !auto.snapshots.isEmpty {
                Section {
                    ForEach(auto.snapshots.prefix(8)) { s in
                        ListRow(title: s.title.isEmpty ? "Routine" : s.title,
                                subtitle: snapshotSubtitle(s), symbol: s.undone ? "arrow.uturn.backward" : "arrow.triangle.2.circlepath",
                                accent: s.undone ? DS.Palette.tertiary : accent, isDone: s.undone) {
                            if !s.undone {
                                if undoing == s.id {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Button("Undo") { undo(s) }
                                        .buttonStyle(.dsQuiet(accent, size: .small))
                                        .disabled(undoing != nil)
                                        .accessibilityHint("Puts \(s.title) back in Hevy as it was before this update")
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAction(named: "Undo") { if !s.undone { undo(s) } }
                    }
                } header: { Text("Recent updates") } footer: {
                    if let undoError { Text(undoError).foregroundStyle(DS.Palette.critical) }
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Routine auto-update")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    /// "3 changes · Today · Undone"
    private func snapshotSubtitle(_ s: RoutineAutoUpdate.Snapshot) -> String {
        let n = s.lines.count
        var parts = ["\(n) change\(n == 1 ? "" : "s")", Summaries.relative(s.takenAt, now: Date())]
        if s.auto { parts.append("daily") }
        if s.undone { parts.append("undone") }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard model.hasHevy else {
            error = HevyWriter.WriteError.missingKey.errorDescription
            loading = false
            return
        }
        loading = true
        defer { loading = false }
        do {
            routines = try await HevyRoutineList.fetch(apiKey: model.hevyKey)
            RoutineAutoUpdate.shared.refreshTitles(routines)
            error = nil
        } catch let e as HevyWriter.WriteError {
            error = e.errorDescription ?? "Try again in a minute."
        } catch {
            self.error = PlainError.message(error)
        }
    }

    private func undo(_ s: RoutineAutoUpdate.Snapshot) {
        guard undoing == nil else { return }
        undoing = s.id
        undoError = nil
        Task {
            do {
                try await RoutineAutoUpdate.shared.undo(s, model: model)
                DS.Haptics.success()
                await load()
            } catch {
                undoError = (error as? LocalizedError)?.errorDescription ?? PlainError.message(error)
                DS.Haptics.warning()
            }
            undoing = nil
        }
    }
}

/// What would change in each picked routine, exercise by exercise, each one switchable off. Apply sends only
/// what's shown here (from a fresh copy of the routine).
struct RoutineUpdatePreviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let routines: [[String: Any]]
    var accent: Color = DS.Palette.accent
    /// "routineId|changeId" of the changes you switched off.
    @State private var excluded: Set<String> = []
    @State private var applying = false
    @State private var error: String?

    var body: some View {
        let auto = RoutineAutoUpdate.shared
        let diffs = routines.map { auto.preview($0, model: model) }
        let included = diffs.reduce(0) { n, d in n + d.changes.filter { !excluded.contains(key(d, $0)) }.count }
        List {
            if diffs.allSatisfy(\.isEmpty) {
                Section {
                    DSEmptyState(symbol: "checkmark.circle", title: "Nothing to change",
                                 message: "These routines already match your recent workouts, or there are no recent workouts with their exercises.",
                                 color: accent)
                }
                .listRowBackground(DS.Palette.surface)
            }
            ForEach(diffs, id: \.routineId) { d in
                Section {
                    if d.isEmpty {
                        Text("Already up to date").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                    ForEach(d.changes) { c in
                        Toggle(isOn: Binding(get: { !excluded.contains(key(d, c)) },
                                             set: { on in if on { excluded.remove(key(d, c)) } else { excluded.insert(key(d, c)) } })) {
                            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                Text(c.title).font(DS.Typo.body)
                                Text(changeText(c))
                                    .font(DS.Typo.smallNumber)
                                    .foregroundStyle(accent)
                                if !c.reason.isEmpty {
                                    Text(c.reason).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .tint(accent)
                        .accessibilityLabel(RoutineTune.line(c, lbs: model.useLbs))
                        .accessibilityHint("Include this change")
                    }
                } header: { Text(d.title) } footer: {
                    if !d.noData.isEmpty {
                        Text("No workouts in the last 8 weeks, so left as they are: " + d.noData.joined(separator: ", ") + ".")
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
            if !diffs.allSatisfy(\.isEmpty) {
                Section {
                    Button {
                        apply(diffs)
                    } label: {
                        if applying {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Label(included == 1 ? "Apply 1 change" : "Apply \(included) changes", systemImage: "checkmark")
                        }
                    }
                    .buttonStyle(.dsPrimary(accent))
                    .disabled(applying || included == 0)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(DS.Palette.critical)
                    } else {
                        Text("Sent to Hevy now. Exercises, order, sets and notes stay the same; Undo from Recent updates.")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Preview")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func key(_ d: RoutineTune.Diff, _ c: RoutineTune.Change) -> String { d.routineId + "|" + c.id }

    /// "80 → 82.5 kg × 8 · Rest 120 → 150 s"
    private func changeText(_ c: RoutineTune.Change) -> String {
        var parts: [String] = []
        if let s = RoutineTune.setLine(c, lbs: model.useLbs) { parts.append(s) }
        if let r = RoutineTune.restLine(c) { parts.append("R" + String(r.dropFirst())) }
        return parts.joined(separator: " · ")
    }

    private func apply(_ diffs: [RoutineTune.Diff]) {
        guard !applying else { return }
        applying = true
        error = nil
        Task {
            var failures: [String] = []
            for d in diffs where !d.isEmpty {
                let shown = Set(d.changes.filter { !excluded.contains(key(d, $0)) }.map(\.id))
                guard !shown.isEmpty else { continue }
                do {
                    try await RoutineAutoUpdate.shared.apply(routineId: d.routineId, only: shown, model: model)
                } catch {
                    failures.append("\(d.title): " + ((error as? LocalizedError)?.errorDescription ?? PlainError.message(error)))
                }
            }
            applying = false
            if failures.isEmpty {
                DS.Haptics.success()
                await model.refreshAll()
                dismiss()
            } else {
                DS.Haptics.warning()
                error = failures.joined(separator: "\n")
            }
        }
    }
}

/// Gym → Today: "Updated Push: 3 changes" after a daily update, with Undo. Quiet: no notification; swipe to dismiss.
struct RoutineUpdateNoteRows: View {
    @Environment(AppModel.self) private var model
    let accent: Color
    @State private var undoing: UUID?
    @State private var failed: UUID?

    var body: some View {
        let auto = RoutineAutoUpdate.shared
        ForEach(auto.notes) { s in
            let n = s.lines.count
            ListRow(title: "Updated \(s.title): \(n) change\(n == 1 ? "" : "s")",
                    subtitle: failed == s.id ? "Undo didn't go through. Try again." : s.lines.first,
                    symbol: "arrow.triangle.2.circlepath", accent: accent) {
                if undoing == s.id {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Undo") { undo(s) }
                        .buttonStyle(.dsQuiet(accent, size: .small))
                        .accessibilityHint("Puts \(s.title) back in Hevy as it was")
                }
            }
            .listRowBackground(DS.Palette.surface)
            .swipeActions(edge: .trailing) {
                Button("Dismiss") { auto.dismissNote(s.id) }.tint(DS.Palette.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "Undo") { undo(s) }
            .accessibilityAction(named: "Dismiss") { auto.dismissNote(s.id) }
        }
    }

    private func undo(_ s: RoutineAutoUpdate.Snapshot) {
        guard undoing == nil else { return }
        undoing = s.id
        failed = nil
        Task {
            do {
                try await RoutineAutoUpdate.shared.undo(s, model: model)
                DS.Haptics.success()
            } catch {
                failed = s.id
                DS.Haptics.warning()
            }
            undoing = nil
        }
    }
}
