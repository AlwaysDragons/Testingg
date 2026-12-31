import SwiftUI

/// Gym → Today: "Start workout" (empty, or from a Hevy routine), Resume when one is running, and
/// Retry for finished workouts Hevy didn't take yet.
struct StartWorkoutSection: View {
    @Environment(AppModel.self) private var model
    let accent: Color
    /// A finished workout Hevy doesn't have yet: deleting it loses the workout, so it asks first.
    @State private var confirmDrop: PendingHevyWorkout?

    var body: some View {
        let session = WorkoutSession.shared
        Section {
            if let w = session.workout {
                Button { session.isPresented = true } label: {
                    Label("Resume \(WorkoutLogMath.defaultTitle(startedAt: w.startedAt, routine: w.routineTitle))", systemImage: "play.fill")
                }
                .buttonStyle(.dsPrimary(accent))
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } else {
                Button { session.startEmpty(lbs: model.useLbs) } label: {
                    Label("Start empty workout", systemImage: "plus")
                }
                .buttonStyle(.dsPrimary(accent))
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if model.hasHevy {
                    NavigationLink { RoutinePickerView(accent: accent) } label: {
                        ListRow(title: "Start from a routine", symbol: "list.bullet.rectangle", accent: accent)
                    }
                    .listRowBackground(DS.Palette.surface)
                }
            }
            ForEach(session.pending) { p in
                ListRow(title: "\(p.title) isn't in Hevy yet", subtitle: p.lastError, symbol: "exclamationmark.icloud", accent: DS.Palette.warning) {
                    Button("Retry") { Task { await session.retry(p, model: model) } }
                        .buttonStyle(.dsSecondary(accent, size: .small))
                        .disabled(session.isSaving)
                }
                .listRowBackground(DS.Palette.surface)
                .swipeActions(edge: .trailing) {
                    // Not `role: .destructive`: that removes the row before the question is answered.
                    Button("Delete") { confirmDrop = p }.tint(DS.Palette.critical)
                }
                .accessibilityAction(named: "Retry") { Task { await session.retry(p, model: model) } }
                .accessibilityAction(named: "Delete") { confirmDrop = p }
            }
            // "Updated Push: 3 changes · Undo" after the daily routine auto-update (quiet, no notification).
            RoutineUpdateNoteRows(accent: accent)
        }
        .confirmationDialog("Delete this workout?", isPresented: Binding(get: { confirmDrop != nil }, set: { if !$0 { confirmDrop = nil } }),
                            titleVisibility: .visible, presenting: confirmDrop) { p in
            Button("Delete workout", role: .destructive) { session.dropPending(p); confirmDrop = nil }
            Button("Keep it", role: .cancel) { confirmDrop = nil }
        } message: { p in
            Text("\(p.title) isn't in Hevy yet. Deleting it here removes it for good.")
        }
    }
}

/// One-line entry on the next-session page: start a workout with these targets filled in.
struct StartFromNextSessionRow: View {
    @Environment(AppModel.self) private var model
    let plan: AutoProgression.Plan
    let accent: Color

    var body: some View {
        let session = WorkoutSession.shared
        Section {
            Button {
                if session.workout == nil {
                    session.start(WorkoutLogMath.fromPlan(plan, lbs: model.useLbs, templates: Array(model.templates.values)))
                } else {
                    session.isPresented = true
                }
            } label: {
                Label(session.workout == nil ? "Start workout" : "Resume workout", systemImage: "play.fill")
            }
            .buttonStyle(.dsSecondary(accent))
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }
}

/// Your Hevy routines; tap one to start a workout with its exercises, sets and rest.
/// Most recently done first, each with its first exercises, and a search once there are more than a few.
struct RoutinePickerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let accent: Color
    @State private var routines: [[String: Any]] = []
    @State private var loading = true
    @State private var error: String?
    @State private var query = ""

    var body: some View {
        let entries = RoutineCatalog.entries(routines, workouts: model.workouts)
        let shown = RoutineCatalog.filter(entries, query: query)
        List {
            if loading {
                Section { DSSkeleton(lines: 4).padding(.vertical, DS.Space.s) }.listRowBackground(DS.Palette.surface)
            } else if let error {
                Section {
                    DSErrorState(title: "Couldn't load your routines", message: error) { await load() }
                }
                .listRowBackground(DS.Palette.surface)
            } else if routines.isEmpty {
                Section {
                    DSEmptyState(symbol: "list.bullet.rectangle", title: "No routines in Hevy",
                                 message: "Make a routine in Hevy, or start an empty workout.", color: accent)
                }
                .listRowBackground(DS.Palette.surface)
            } else if shown.isEmpty {
                Section { EmptyState(symbol: "magnifyingglass", title: "No routine matches \"\(query)\"") }.listRowBackground(DS.Palette.surface)
            } else {
                Section {
                    ForEach(shown) { entry in
                        Button {
                            let session = WorkoutSession.shared
                            if session.workout == nil {
                                guard routines.indices.contains(entry.index) else { return }
                                session.start(WorkoutLogMath.fromRoutine(routines[entry.index], lbs: model.useLbs))
                                // Back to Gym → Today under the live screen: minimizing or finishing lands there,
                                // not back on this list. After the cover is up, so the two transitions don't fight.
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { dismiss() }
                            } else {
                                session.isPresented = true
                            }
                        } label: {
                            ListRow(title: entry.title, subtitle: subtitle(entry), symbol: "play.circle", accent: accent)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(entry.title)
                        .accessibilityValue(subtitle(entry))
                        .accessibilityHint(WorkoutSession.shared.workout == nil ? "Starts this routine" : "Resumes the running workout")
                    }
                } footer: {
                    if WorkoutSession.shared.workout != nil { Text("A workout is already running: tapping a routine resumes it.") }
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Routines")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(RoutineSearch(enabled: routines.count > 5, query: $query))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { RoutineAutoUpdateView(accent: accent) } label: {
                    Label("Auto-update", systemImage: "arrow.triangle.2.circlepath")
                }
                .accessibilityHint("Keep routines' weights, reps and rest up to date from your workouts")
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    /// "Squat, Leg Press, RDL +2 · Last done 3 days ago"
    private func subtitle(_ e: RoutineCatalog.Entry) -> String {
        [e.summary, e.lastDone.map { "Last done " + Summaries.relative($0, now: Date()) }].compactMap { $0 }.joined(separator: " · ")
    }

    private func load() async {
        loading = routines.isEmpty
        defer { loading = false }
        do {
            routines = try await HevyRoutineList.fetch(apiKey: model.hevyKey)
            error = nil
        } catch let e as HevyWriter.WriteError {
            self.error = e.errorDescription ?? "Try again in a minute."
        } catch {
            self.error = PlainError.message(error)
        }
    }
}

/// Search on the routine list only when it's long enough to need it.
private struct RoutineSearch: ViewModifier {
    let enabled: Bool
    @Binding var query: String

    func body(content: Content) -> some View {
        if enabled {
            content.searchable(text: $query, prompt: "Routine or exercise")
        } else {
            content
        }
    }
}

/// Every routine in your Hevy account (`GET /v1/routines`, paged), same key and request as `HevyWriter`.
enum HevyRoutineList {
    static func fetch(apiKey: String, session: URLSession = .shared) async throws -> [[String: Any]] {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw HevyWriter.WriteError.missingKey }
        var out: [[String: Any]] = []
        for page in 1...20 {
            let req = HevyWriter.request("GET", "routines", apiKey: key, query: ["page": "\(page)", "pageSize": "10"])
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw HevyWriter.WriteError.badResponse }
            // Hevy answers 404 past the last page.
            if http.statusCode == 404 && page > 1 { break }
            guard (200..<300).contains(http.statusCode) else {
                throw HevyWriter.WriteError.http(http.statusCode, HevyWriter.redacting(key, in: HevyWriter.errorText(data)))
            }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let list = (json?["routines"] as? [[String: Any]]) ?? []
            out += list
            let count = json?["page_count"] as? Int ?? page
            if list.isEmpty || page >= count { break }
        }
        return out
    }
}
