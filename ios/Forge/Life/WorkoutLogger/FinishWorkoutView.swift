import SwiftUI

/// Finish: title, duration / volume / sets, records beaten, description, then Save → Hevy.
/// If Hevy doesn't take it, the workout stays saved in Forge with Retry (Gym → Today).
struct FinishWorkoutView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var note = ""
    @State private var endedAt = Date()
    @State private var saving = false

    var body: some View {
        let session = WorkoutSession.shared
        NavigationStack {
            Form {
                if let w = session.workout {
                    let prs = WorkoutLogMath.prs(w, history: model.workouts)
                    let unsendable = WorkoutLogMath.unsendable(w)
                    let unchecked = WorkoutLogMath.totalSets(w) - WorkoutLogMath.doneSets(w)
                    Section {
                        TextField("Workout title", text: $title)
                            .font(DS.Typo.title)
                    }
                    .listRowBackground(DS.Palette.surface)
                    Section {
                        HStack(alignment: .top) {
                            stat("Duration", WorkoutLogMath.clock(Int(endedAt.timeIntervalSince(w.startedAt))))
                            stat("Volume", "\(Progression.format(WorkoutLogMath.volume(w).rounded())) \(w.lbs ? "lb" : "kg")")
                            stat("Sets", "\(WorkoutLogMath.doneSets(w))")
                        }
                    } footer: {
                        if unchecked > 0 { Text("\(unchecked) unchecked \(unchecked == 1 ? "set isn't" : "sets aren't") saved.") }
                    }
                    .listRowBackground(DS.Palette.surface)
                    if !prs.isEmpty {
                        Section {
                            ForEach(prs) { pr in
                                ListRow(title: pr.exercise, subtitle: pr.kind.rawValue, symbol: "trophy", accent: DS.Palette.positive) {
                                    RowValue(text: prText(pr, lbs: w.lbs), color: DS.Palette.positive)
                                }
                            }
                        } header: { SectionHeader(title: "Records") }
                        .listRowBackground(DS.Palette.surface)
                    }
                    Section {
                        TextField("How did it go? (optional)", text: $note, axis: .vertical)
                            .lineLimit(2...6)
                    } header: { SectionHeader(title: "Description") }
                    .listRowBackground(DS.Palette.surface)
                    Section {
                        Button {
                            saving = true
                            Task {
                                await session.finish(title: title, description: note, model: model)
                                saving = false
                                dismiss()
                            }
                        } label: { Text(model.hasHevy ? "Save to Hevy" : "Save") }
                        .buttonStyle(.dsPrimary(DS.Palette.area(.gym)))
                        .dsLoading(saving)
                        .disabled(WorkoutLogMath.doneSets(w) == 0)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    } footer: {
                        if WorkoutLogMath.doneSets(w) == 0 {
                            Text("Check at least one set to save.")
                        } else if !model.hasHevy {
                            Text("Add your Hevy API key in Settings. Until then the workout is kept in Forge with Retry.")
                        } else if !unsendable.isEmpty {
                            Text("Not in your Hevy library, so left out: \(unsendable.joined(separator: ", ")).")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Finish workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Back") { dismiss() }.disabled(saving) }
            }
            .interactiveDismissDisabled(saving)
            .onAppear {
                endedAt = Date()
                if title.isEmpty, let w = session.workout {
                    title = WorkoutLogMath.defaultTitle(startedAt: w.startedAt, routine: w.routineTitle)
                }
            }
        }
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
