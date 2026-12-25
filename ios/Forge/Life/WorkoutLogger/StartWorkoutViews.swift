import SwiftUI

/// Gym → Today: "Start workout" (empty, or from a Hevy routine), Resume when one is running, and
/// Retry for finished workouts Hevy didn't take yet.
struct StartWorkoutSection: View {
    @Environment(AppModel.self) private var model
    let accent: Color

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
                    Button("Delete", role: .destructive) { session.dropPending(p) }
                }
            }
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
struct RoutinePickerView: View {
    @Environment(AppModel.self) private var model
    let accent: Color
    @State private var routines: [[String: Any]] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        List {
            if loading {
                Section { ProgressView().frame(maxWidth: .infinity) }.listRowBackground(DS.Palette.surface)
            } else if let error {
                Section { Text(error).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
            } else if routines.isEmpty {
                Section { EmptyState(symbol: "list.bullet.rectangle", title: "No routines in Hevy") }.listRowBackground(DS.Palette.surface)
            } else {
                Section {
                    ForEach(routines.indices, id: \.self) { i in
                        let r = routines[i]
                        let count = (r["exercises"] as? [[String: Any]])?.count ?? 0
                        Button {
                            let session = WorkoutSession.shared
                            if session.workout == nil {
                                session.start(WorkoutLogMath.fromRoutine(r, lbs: model.useLbs))
                            } else {
                                session.isPresented = true
                            }
                        } label: {
                            ListRow(title: (r["title"] as? String) ?? "Routine", subtitle: "\(count) exercises",
                                    symbol: "play.circle", accent: accent)
                        }
                        .buttonStyle(.plain)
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
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = routines.isEmpty
        defer { loading = false }
        do {
            routines = try await HevyRoutineList.fetch(apiKey: model.hevyKey)
            error = nil
        } catch {
            self.error = error.localizedDescription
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
