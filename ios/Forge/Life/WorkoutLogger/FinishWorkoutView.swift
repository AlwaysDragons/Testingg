import SwiftUI

/// Finish: title, sets / time / volume, unchecked sets that won't be saved, records, description, then Save.
/// Short workouts (under 5 minutes or under 3 sets) ask first: Count it, Save without counting, Discard or
/// Keep training. Saving always ends on a visible result: saved, or not saved yet with Retry (the workout is
/// kept in Forge and retries automatically).
struct FinishWorkoutView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var note = ""
    @State private var endedAt = Date()
    @State private var snapshot: LoggedWorkout?
    @State private var phase: Phase = .review
    @State private var savedUncounted = false
    @State private var confirmDiscard = false
    /// Exercises with a record, counted when Save is tapped.
    @State private var savedRecords = 0
    /// Records for the snapshot, worked out once: typing the title or note redraws the form on every key,
    /// and this walks the whole workout history.
    @State private var cachedPRs: [WorkoutLogMath.PR]?

    enum Phase: Equatable { case review, saving, saved, failed(String) }

    private var accent: Color { LiveWorkoutStyle.accent }

    var body: some View {
        let session = WorkoutSession.shared
        NavigationStack {
            Form {
                if let w = snapshot ?? session.workout {
                    switch phase {
                    case .saved: savedSection
                    case .failed(let message): failedSection(message, workout: w)
                    case .review, .saving: review(w)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Finish workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if phase == .review {
                    ToolbarItem(placement: .cancellationAction) { Button("Back") { dismiss() } }
                }
            }
            .interactiveDismissDisabled(phase == .saving)
            .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard workout", role: .destructive) {
                    session.discard()
                    dismiss()
                }
                Button("Keep training", role: .cancel) {}
            } message: {
                Text("Nothing is saved to Hevy.")
            }
            .onAppear {
                endedAt = Date()
                if snapshot == nil { snapshot = session.workout }
                if cachedPRs == nil, let w = snapshot { cachedPRs = WorkoutLogMath.prs(w, history: model.countedWorkouts) }
                if title.isEmpty, let w = session.workout {
                    title = WorkoutLogMath.defaultTitle(startedAt: w.startedAt, routine: w.routineTitle)
                }
            }
            .onDisappear {
                // Saved or handed off: close the live screen too.
                if session.workout == nil { session.isPresented = false }
            }
        }
    }

    // MARK: Review

    @ViewBuilder
    private func review(_ w: LoggedWorkout) -> some View {
        // Records and "vs last time" use counted workouts only: a "Not counted" session never sets the bar.
        let prs = cachedPRs ?? WorkoutLogMath.prs(w, history: model.countedWorkouts)
        let compare = GymRecords.comparison(w, title: title, history: model.countedWorkouts).flatMap(GymRecords.comparisonLine)
        let unsendable = WorkoutLogMath.unsendable(w)
        let done = WorkoutLogMath.doneSets(w)
        let unchecked = WorkoutLogMath.totalSets(w) - done
        let tiny = WorkoutFinishMath.isTiny(w, endedAt: endedAt)
        let saving = phase == .saving

        Section {
            TextField("Workout title", text: $title).font(DS.Typo.title)
        }
        .listRowBackground(DS.Palette.surface)

        Section {
            HStack(alignment: .top) {
                stat("Sets", "\(done)")
                stat("Time", WorkoutLogMath.clock(Int(endedAt.timeIntervalSince(w.startedAt))))
                stat("Volume", "\(LiveWorkoutEngine.grouped(WorkoutLogMath.volume(w))) \(w.lbs ? "lb" : "kg")")
            }
            if let compare {
                Label(compare, systemImage: "arrow.left.arrow.right")
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.secondary)
            }
            if unchecked > 0 {
                Label("\(SiriSpeech.count(unchecked, "unchecked set")) won't be saved", systemImage: "exclamationmark.circle")
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.warning)
            }
            if !unsendable.isEmpty {
                Label("Not in your Hevy library, so left out: \(unsendable.joined(separator: ", "))", systemImage: "exclamationmark.circle")
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.warning)
            }
        }
        .listRowBackground(DS.Palette.surface)

        if !prs.isEmpty {
            Section {
                ForEach(prs) { pr in
                    ListRow(title: pr.exercise, subtitle: pr.kind.rawValue, symbol: "trophy", accent: accent) {
                        RowValue(text: prText(pr, lbs: w.lbs), color: accent)
                    }
                }
            } header: { SectionHeader(title: "Records") }
            .listRowBackground(DS.Palette.surface)
        }

        Section {
            TextField("How did it go? (optional)", text: $note, axis: .vertical).lineLimit(2...6)
        } header: { SectionHeader(title: "Description") }
        .listRowBackground(DS.Palette.surface)

        if done == 0 {
            Section {
                Text("Log at least one set to save.").font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary)
                Button("Keep training") { dismiss() }.buttonStyle(.dsPrimary(LiveWorkoutStyle.fill))
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                Button("Discard workout", role: .destructive) { confirmDiscard = true }
                    .buttonStyle(.dsQuiet(DS.Palette.critical))
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            .listRowBackground(DS.Palette.surface)
        } else if tiny {
            Section {
                Button { save(uncounted: false) } label: { Text("Count it") }
                    .buttonStyle(.dsPrimary(LiveWorkoutStyle.fill))
                    .dsLoading(saving)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                Button { save(uncounted: true) } label: { Text("Save without counting") }
                    .buttonStyle(.dsSecondary(accent))
                    .disabled(saving)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                Button("Discard", role: .destructive) { confirmDiscard = true }
                    .buttonStyle(.dsQuiet(DS.Palette.critical))
                    .disabled(saving)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                Button("Keep training") { dismiss() }
                    .buttonStyle(.dsQuiet(DS.Palette.primary))
                    .disabled(saving)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            } header: {
                SectionHeader(title: "Short workout")
            } footer: {
                Text("Under 5 minutes or under 3 sets. Save without counting keeps it in Hevy but out of your streaks and stats.")
            }
        } else {
            Section {
                Button { save(uncounted: false) } label: { Text(model.hasHevy ? "Save to Hevy" : "Save") }
                    .buttonStyle(.dsPrimary(LiveWorkoutStyle.fill))
                    .dsLoading(saving)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                Button("Keep training") { dismiss() }
                    .buttonStyle(.dsQuiet(DS.Palette.primary))
                    .disabled(saving)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            } footer: {
                if !model.hasHevy {
                    Text("Add your Hevy API key in Settings. Until then the workout is kept in Forge and retried.")
                }
            }
        }
    }

    // MARK: Results

    private var savedSection: some View {
        Section {
            VStack(spacing: DS.Space.s) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                Text(savedUncounted ? "Saved to Hevy, not counted" : "Saved to Hevy").font(DS.Typo.title)
                Text(title).font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary)
                if let line = savedSummary {
                    Text(line).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DS.Space.l)
            .accessibilityElement(children: .combine)
            Button("Done") { close() }
                .buttonStyle(.dsPrimary(LiveWorkoutStyle.fill))
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        }
        .listRowBackground(DS.Palette.surface)
    }

    private func failedSection(_ message: String, workout w: LoggedWorkout) -> some View {
        let session = WorkoutSession.shared
        return Section {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Label("Not in Hevy yet", systemImage: "exclamationmark.icloud")
                    .font(DS.Typo.bodyEmphasis)
                    .foregroundStyle(DS.Palette.warning)
                Text(message).font(DS.Typo.secondary)
                Text("Your workout is kept in Forge. It retries on its own when you're back online, and from Gym → Today.")
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
            .padding(.vertical, DS.Space.xs)
            .accessibilityElement(children: .combine)
            Button("Retry") {
                guard phase != .saving else { return }
                guard let item = session.pending.first(where: { $0.id == w.id }) else { phase = .saved; return }
                phase = .saving
                Task {
                    let ok = await session.retry(item, model: model)
                    phase = ok ? .saved : .failed(session.saveError ?? "Hevy didn't take it.")
                }
            }
            .buttonStyle(.dsPrimary(LiveWorkoutStyle.fill))
            .dsLoading(phase == .saving)
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            Button("Close") { close() }
                .buttonStyle(.dsQuiet(DS.Palette.primary))
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        }
        .listRowBackground(DS.Palette.surface)
    }

    /// "12 sets · 42:10 · 2 records" for the saved screen, from the workout as it was saved.
    private var savedSummary: String? {
        guard let w = snapshot else { return nil }
        var parts = [SiriSpeech.count(WorkoutLogMath.doneSets(w), "set"),
                     WorkoutLogMath.clock(Int(endedAt.timeIntervalSince(w.startedAt)))]
        // Counted when Save was tapped: after the sync the saved workout is in history and would hide its own records.
        let records = savedUncounted ? 0 : savedRecords
        if records > 0 { parts.append(SiriSpeech.count(records, "record")) }
        return parts.joined(separator: " · ")
    }

    // MARK: Actions

    private func save(uncounted: Bool) {
        // A second tap while saving would find no workout and show a false "not saved".
        guard phase != .saving else { return }
        let session = WorkoutSession.shared
        if snapshot == nil { snapshot = session.workout }
        if let w = snapshot { savedRecords = Set((cachedPRs ?? WorkoutLogMath.prs(w, history: model.countedWorkouts)).map(\.exercise)).count }
        phase = .saving
        Task {
            let ok = await session.finish(title: title, description: note, uncounted: uncounted, model: model)
            savedUncounted = uncounted
            phase = ok ? .saved : .failed(session.saveError ?? "Hevy didn't take it.")
        }
    }

    private func close() {
        dismiss()
        WorkoutSession.shared.isPresented = false
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text(label).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            Text(value).font(DS.Typo.smallNumber)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func prText(_ pr: WorkoutLogMath.PR, lbs: Bool) -> String {
        switch pr.kind {
        case .reps: return "\(Int(pr.value)) reps"
        case .heaviest, .e1rm: return "\(WorkoutLogMath.displayText(kg: pr.value, lbs: lbs)) \(lbs ? "lb" : "kg")"
        }
    }
}
