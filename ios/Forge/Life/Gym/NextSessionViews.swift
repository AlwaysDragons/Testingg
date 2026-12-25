import SwiftUI

/// Saves the next-session targets as a Hevy routine, only after you pick an option in the confirmation dialog.
/// Either replaces the sets of matching exercises in the routine named like the workout, or creates / replaces
/// "<workout> (next)". Same Keychain key and request bodies as chat proposals (`HevyWriter`).
@MainActor
@Observable
final class NextSessionSaver {
    /// The routine named exactly like the workout, if you have one (full copy from Hevy).
    private(set) var matching: [String: Any]?
    /// An earlier "<workout> (next)" routine, if any.
    private(set) var nextRoutine: [String: Any]?
    private(set) var checking = false
    private(set) var saving = false
    var showDialog = false
    var message: String?
    var error: String?

    /// Looks up both routines, then shows the dialog.
    func prepare(title: String, apiKey: String) async {
        let w = HevyWriter(apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !w.apiKey.isEmpty else { error = HevyWriter.WriteError.missingKey.errorDescription; return }
        checking = true
        error = nil
        message = nil
        defer { checking = false }
        do {
            matching = try await Self.find(title, w)
            nextRoutine = try await Self.find(AutoProgression.nextTitle(title), w)
            showDialog = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// A routine by exact title, read in full by id; nil when you have none with that title.
    private static func find(_ title: String, _ w: HevyWriter) async throws -> [String: Any]? {
        do {
            let r = try await w.routine(title)
            if let id = r["id"] as? String, HevyWriter.looksLikeId(id) { return try await w.routine(id) }
            return r
        } catch HevyWriter.WriteError.notFound(_) {
            return nil
        }
    }

    /// Replaces the sets of exercises in the routine named like the workout (others stay as they are).
    func updateMatching(exercises: [[String: Any]], apiKey: String) async {
        guard let existing = matching, let id = existing["id"] as? String else { return }
        await run {
            let w = HevyWriter(apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
            let kept = try HevyWriter.keptExercises(existing, routine: true)
            let body = try HevyWriter.routineUpdateBody(existing: existing, exercises: AutoProgression.merged(existing: kept, new: exercises))
            try await w.updateRoutine(id: id, body: body)
            return "Routine \"\((existing["title"] as? String) ?? "")\" updated in Hevy"
        }
    }

    /// Creates "<workout> (next)", or replaces its exercises when it already exists.
    func saveNext(title: String, exercises: [[String: Any]], notes: String, apiKey: String) async {
        let next = AutoProgression.nextTitle(title)
        let existing = nextRoutine
        await run {
            let w = HevyWriter(apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
            if let existing, let id = existing["id"] as? String {
                try await w.updateRoutine(id: id, body: HevyWriter.routineUpdateBody(existing: existing, notes: .some(notes), exercises: exercises))
                return "Routine \"\(next)\" updated in Hevy"
            }
            _ = try await w.createRoutine(body: HevyWriter.routineCreateBody(title: next, notes: notes, folderId: nil, exercises: exercises))
            return "Routine \"\(next)\" saved in Hevy"
        }
    }

    private func run(_ body: () async throws -> String) async {
        saving = true
        error = nil
        defer { saving = false }
        do {
            message = try await body()
            DS.Haptics.success()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// One row on the Gym Today tab: your newest workout with progression applied, one tap to the full plan.
struct NextSessionLinkSection: View {
    @Environment(AppModel.self) private var model
    let accent: Color

    var body: some View {
        if let plan = AutoProgression.plan(workouts: model.workouts, lbs: model.useLbs) {
            let up = plan.items.filter { $0.suggestion.decision == .addWeight }.count
            Section {
                NavigationLink { NextSessionView(accent: accent) } label: {
                    ListRow(title: "Next session: \(plan.workoutTitle)",
                            subtitle: "\(plan.items.count) exercises" + (up > 0 ? " · \(up) heavier" : ""),
                            symbol: "arrow.up.right", accent: accent)
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

/// Next-session targets for every exercise of the newest Hevy workout, with +/- tweaks and "Save as routine in Hevy".
struct NextSessionView: View {
    @Environment(AppModel.self) private var model
    let accent: Color
    @State private var tweaks: [String: AutoProgression.Tweak] = [:]
    @State private var saver = NextSessionSaver()

    var body: some View {
        let lbs = model.useLbs
        let plan = AutoProgression.plan(workouts: model.workouts, lbs: lbs)
        List {
            if let plan {
                Section {
                    ForEach(plan.items) { item in row(item, lbs: lbs) }
                } header: {
                    SectionHeader(title: "Based on \(plan.workoutTitle) · \(plan.workoutDate.formatted(.dateTime.month(.abbreviated).day()))")
                } footer: {
                    Text("All reps hit last time: +\(Progression.format(AutoProgression.step(lbs: lbs))) \(lbs ? "lb" : "kg"). Missed: same weight, add reps. Missed \(AutoProgression.stallSessions) sessions in a row at one weight: about 10% lighter.")
                }
                .listRowBackground(DS.Palette.surface)
                StartFromNextSessionRow(plan: plan, accent: accent)   // start a workout with these targets (WorkoutLogger)
                Section {
                    Button {
                        Task { await saver.prepare(title: plan.workoutTitle, apiKey: model.hevyKey) }
                    } label: {
                        Text(saver.checking ? "Checking your routines…" : saver.saving ? "Saving…" : "Save as routine in Hevy")
                    }
                    .buttonStyle(PrimaryButtonStyle(accent: accent))
                    .disabled(saver.checking || saver.saving || !model.hasHevy)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    if let m = saver.message {
                        Text(m)
                    } else if let e = saver.error {
                        Text(e).foregroundStyle(DS.Palette.critical)
                    } else if !model.hasHevy {
                        Text("Add your Hevy API key in Settings to save routines.")
                    } else if plan.items.contains(where: { $0.templateId == nil }) {
                        Text("Exercises without a Hevy template are left out of the routine.")
                    }
                }
            } else {
                Section {
                    Text("Log a workout in Hevy and sync to see next-session targets.")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .confirmationDialog("Save to Hevy", isPresented: $saver.showDialog, titleVisibility: .visible) {
            if let plan { dialogButtons(plan, lbs: lbs) }
        } message: {
            if let plan {
                Text(saver.matching != nil
                     ? "Updating your routine replaces the sets of these exercises only. Its other exercises stay."
                     : "Saves \(plan.items.filter { $0.templateId != nil }.count) exercises with these targets.")
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Next session")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func dialogButtons(_ plan: AutoProgression.Plan, lbs: Bool) -> some View {
        let exercises = AutoProgression.routineExercises(plan.items, tweaks: tweaks, lbs: lbs)
        if saver.matching != nil {
            Button("Update \"\(plan.workoutTitle)\"") {
                Task { await saver.updateMatching(exercises: exercises, apiKey: model.hevyKey) }
            }
        }
        Button("\(saver.nextRoutine == nil ? "Create" : "Replace") \"\(AutoProgression.nextTitle(plan.workoutTitle))\"") {
            let notes = "Targets from Forge, based on \(plan.workoutTitle) on \(plan.workoutDate.formatted(date: .abbreviated, time: .omitted))."
            Task { await saver.saveNext(title: plan.workoutTitle, exercises: exercises, notes: notes, apiKey: model.hevyKey) }
        }
        Button("Cancel", role: .cancel) {}
    }

    private func row(_ item: AutoProgression.Item, lbs: Bool) -> some View {
        let s = item.suggestion
        let t = tweaks[item.key] ?? AutoProgression.Tweak()
        let a = AutoProgression.applied(s, t, lbs: lbs)
        let target = "\(s.sets) × \(a.reps)" + (a.weight.map { " @ \(Progression.format($0)) \(s.unit)" } ?? "")
        let last = (s.lastWeight.map { "\(Progression.format($0)) × " } ?? "") + s.lastReps.map(String.init).joined(separator: ", ")
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack {
                Text(item.title).font(DS.Typo.body).dsLineLimit(2)
                Spacer(minLength: DS.Space.s)
                Text(target).font(DS.Typo.bodyEmphasis).monospacedDigit().foregroundStyle(color(s.decision))
            }
            Text("Last \(last) · \(s.reason)").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if t != AutoProgression.Tweak() {
                Text("Adjusted by you").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
        }
        .padding(.vertical, DS.Space.xs)
        .contentShape(Rectangle())
        // Tweaks live in a menu (one visible control per row max).
        .contextMenu { tweakMenu(item, hasWeight: s.weight != nil, lbs: lbs) }
        .swipeActions(edge: .trailing) {
            if t != AutoProgression.Tweak() { Button("Reset") { tweaks[item.key] = nil } }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Touch and hold to adjust weight or reps")
    }

    @ViewBuilder
    private func tweakMenu(_ item: AutoProgression.Item, hasWeight: Bool, lbs: Bool) -> some View {
        let step = Progression.format(AutoProgression.step(lbs: lbs)) + (lbs ? " lb" : " kg")
        if hasWeight {
            Button("+\(step)", systemImage: "plus") { change(item.key) { $0.weightSteps += 1 } }
            Button("−\(step)", systemImage: "minus") { change(item.key) { $0.weightSteps -= 1 } }
        }
        Button("+1 rep", systemImage: "plus.circle") { change(item.key) { $0.reps += 1 } }
        Button("−1 rep", systemImage: "minus.circle") { change(item.key) { $0.reps -= 1 } }
        Button("Reset", systemImage: "arrow.uturn.backward") { tweaks[item.key] = nil }
    }

    private func change(_ key: String, _ f: (inout AutoProgression.Tweak) -> Void) {
        var t = tweaks[key] ?? AutoProgression.Tweak()
        f(&t)
        tweaks[key] = t
        DS.Haptics.selection()
    }

    private func color(_ d: AutoProgression.Decision) -> Color {
        switch d {
        case .addWeight, .bodyweightReps: return DS.Palette.positive
        case .addReps: return DS.Palette.primary
        case .deload: return DS.Palette.warning
        }
    }
}
