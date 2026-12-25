import SwiftUI
import UIKit

/// The live workout screen: duration, volume and sets up top, one card per exercise with its set table
/// (SET · PREVIOUS · weight · REPS · check), rest timer at the bottom. Minimize with the chevron.
struct LiveWorkoutView: View {
    @Environment(AppModel.self) private var model
    @State private var showLibrary = false
    @State private var replacing: UUID?
    @State private var showFinish = false
    @State private var confirmDiscard = false

    private var accent: Color { DS.Palette.area(.gym) }

    var body: some View {
        let session = WorkoutSession.shared
        NavigationStack {
            Group {
                if let w = session.workout {
                    List {
                        Section { WorkoutStatsRow(workout: w) }
                            .listRowBackground(DS.Palette.surface)
                        ForEach(w.exercises) { e in
                            ExerciseCard(exercise: e, workout: w, accent: accent,
                                         history: WorkoutLogMath.previousSets(templateId: e.templateId, title: e.title,
                                                                              in: model.workouts, before: w.startedAt),
                                         isFirst: e.id == w.exercises.first?.id, isLast: e.id == w.exercises.last?.id,
                                         onReplace: { replacing = e.id })
                        }
                        Section {
                            Button { showLibrary = true } label: {
                                Label("Add exercise", systemImage: "plus")
                            }
                            .buttonStyle(.dsSecondary(accent))
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                            Button("Discard workout", role: .destructive) { confirmDiscard = true }
                                .font(DS.Typo.body)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: DS.Layout.minTouch)
                                .listRowBackground(Color.clear)
                        } footer: {
                            if w.exercises.isEmpty {
                                Text("Add exercises from your library. Check a set to start the rest timer.")
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                } else {
                    EmptyState(symbol: "dumbbell", title: "No workout running")
                }
            }
            .dsScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { session.isPresented = false } label: {
                        Image(systemName: "chevron.down").fontWeight(DS.symbolWeight)
                    }
                    .accessibilityLabel("Minimize workout")
                }
                ToolbarItem(placement: .principal) {
                    if let w = session.workout {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text(WorkoutLogMath.clock(Int(ctx.date.timeIntervalSince(w.startedAt))))
                                .font(DS.Typo.smallNumber)
                        }
                        .accessibilityLabel("Workout duration")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Finish") { WorkoutKeyboard.dismiss(); showFinish = true }
                        .fontWeight(.semibold)
                        .tint(DS.Palette.positive)
                        .disabled(session.workout == nil)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { WorkoutKeyboard.dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if session.restEndsAt != nil { RestTimerBar(accent: accent).padding(.horizontal, DS.Space.m).padding(.bottom, DS.Space.s) }
            }
            .sheet(isPresented: $showLibrary) {
                ExerciseLibraryView(title: "Add exercises", multiSelect: true) { picked in
                    session.addExercises(picked)
                }
                .environment(model)
            }
            .sheet(item: Binding(get: { replacing.map(ReplaceTarget.init) }, set: { replacing = $0?.id })) { target in
                ExerciseLibraryView(title: "Replace exercise", multiSelect: false) { picked in
                    if let t = picked.first { session.replaceExercise(target.id, with: t) }
                }
                .environment(model)
            }
            .sheet(isPresented: $showFinish) {
                FinishWorkoutView().environment(model)
            }
            .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard workout", role: .destructive) { session.discard() }
                Button("Keep logging", role: .cancel) {}
            } message: {
                Text("Nothing is saved to Hevy.")
            }
        }
    }
}

private struct ReplaceTarget: Identifiable { let id: UUID }

enum WorkoutKeyboard {
    @MainActor static func dismiss() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// Duration · Volume · Sets, live.
struct WorkoutStatsRow: View {
    let workout: LoggedWorkout

    var body: some View {
        HStack(alignment: .top) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                stat("Duration", WorkoutLogMath.clock(Int(ctx.date.timeIntervalSince(workout.startedAt))))
            }
            stat("Volume", "\(Progression.format(WorkoutLogMath.volume(workout).rounded())) \(workout.lbs ? "lb" : "kg")")
            stat("Sets", "\(WorkoutLogMath.doneSets(workout))")
        }
        .padding(.vertical, DS.Space.xs)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text(label).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            Text(value).font(DS.Typo.smallNumber).contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One exercise: title + menu, notes, rest setting, the set table and "+ Add set".
struct ExerciseCard: View {
    let exercise: LoggedExercise
    let workout: LoggedWorkout
    let accent: Color
    let history: [HevySet]
    let isFirst: Bool
    let isLast: Bool
    let onReplace: () -> Void

    static let restOptions = [0, 30, 45, 60, 75, 90, 120, 150, 180, 240, 300]

    var body: some View {
        let session = WorkoutSession.shared
        let labels = WorkoutLogMath.setLabels(exercise.sets)
        Section {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                HStack {
                    Text(exercise.title).font(DS.Typo.bodyEmphasis).foregroundStyle(accent).dsLineLimit(2)
                    Spacer(minLength: DS.Space.s)
                    Menu {
                        Button("Replace exercise", systemImage: "arrow.triangle.2.circlepath", action: onReplace)
                        if !isFirst { Button("Move up", systemImage: "arrow.up") { session.moveExercise(exercise.id, by: -1) } }
                        if !isLast { Button("Move down", systemImage: "arrow.down") { session.moveExercise(exercise.id, by: 1) } }
                        Button("Remove exercise", systemImage: "xmark", role: .destructive) { session.removeExercise(exercise.id) }
                    } label: {
                        Image(systemName: "ellipsis").fontWeight(DS.symbolWeight)
                            .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                    }
                    .accessibilityLabel("Exercise options")
                }
                TextField("Add notes here…", text: Binding(get: { exercise.notes },
                                                           set: { v in session.updateExercise(exercise.id) { $0.notes = v } }),
                          axis: .vertical)
                    .font(DS.Typo.secondary)
                Menu {
                    Picker("Rest timer", selection: Binding(get: { exercise.restSeconds },
                                                            set: { v in session.updateExercise(exercise.id) { $0.restSeconds = v } })) {
                        ForEach(Self.restOptions, id: \.self) { s in Text(Self.restText(s)).tag(s) }
                    }
                } label: {
                    Label("Rest timer: \(Self.restText(exercise.restSeconds))", systemImage: "timer")
                        .font(DS.Typo.caption)
                }
            }
            .padding(.vertical, DS.Space.xs)

            SetTableHeader(lbs: workout.lbs)
            ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { i, s in
                SetRow(exerciseId: exercise.id, set: s, label: labels[i],
                       previous: WorkoutLogMath.previous(for: exercise.sets, index: i, history: history),
                       lbs: workout.lbs)
                    .listRowBackground(s.done ? DS.Palette.positive.opacity(0.16) : DS.Palette.surface)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button("Delete", role: .destructive) { session.deleteSet(exercise.id, s.id) }
                    }
            }
            Button { session.addSet(exercise.id) } label: {
                Label("Add set", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(.dsQuiet(DS.Palette.secondary, size: .small))
        }
        .listRowBackground(DS.Palette.surface)
    }

    static func restText(_ s: Int) -> String {
        if s == 0 { return "Off" }
        if s < 60 { return "\(s)s" }
        return s % 60 == 0 ? "\(s / 60)min" : "\(s / 60)min \(s % 60)s"
    }
}

/// Column widths shared by the header and rows.
enum SetColumns {
    static let set: CGFloat = 36
    static let weight: CGFloat = 64
    static let reps: CGFloat = 52
    static let check: CGFloat = 44
}

struct SetTableHeader: View {
    let lbs: Bool
    var body: some View {
        HStack(spacing: DS.Space.s) {
            Text("Set").frame(width: SetColumns.set)
            Text("Previous").frame(maxWidth: .infinity, alignment: .leading)
            Text(lbs ? "lbs" : "kg").frame(width: SetColumns.weight)
            Text("Reps").frame(width: SetColumns.reps)
            Image(systemName: "checkmark").frame(width: SetColumns.check)
        }
        .font(DS.Typo.micro)
        .foregroundStyle(DS.Palette.secondary)
        .accessibilityHidden(true)
    }
}

/// One set: type menu, last time, weight, reps, check. Empty fields show last time's values as placeholders.
struct SetRow: View {
    let exerciseId: UUID
    let set: LoggedSet
    let label: String
    let previous: HevySet?
    let lbs: Bool

    var body: some View {
        let session = WorkoutSession.shared
        HStack(spacing: DS.Space.s) {
            Menu {
                ForEach(LoggedSetKind.allCases, id: \.self) { kind in
                    Button { session.updateSet(exerciseId, set.id) { $0.kind = kind } } label: {
                        if kind == set.kind { Label(kind.menuTitle, systemImage: "checkmark") } else { Text(kind.menuTitle) }
                    }
                }
                Button("Delete set", systemImage: "trash", role: .destructive) { session.deleteSet(exerciseId, set.id) }
            } label: {
                Text(label)
                    .font(DS.Typo.smallNumber)
                    .foregroundStyle(kindColor)
                    .frame(width: SetColumns.set, height: DS.Layout.minTouch)
                    .background(DS.Palette.raised.opacity(set.done ? 0 : 1), in: RoundedRectangle(cornerRadius: DS.Radius.badge, style: .continuous))
            }
            .accessibilityLabel("Set \(label), \(set.kind.menuTitle)")

            Text(WorkoutLogMath.previousText(previous, lbs: lbs))
                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Previous \(WorkoutLogMath.previousText(previous, lbs: lbs))")

            field(placeholder: previous?.weightKg.flatMap { $0 > 0 ? WorkoutLogMath.displayText(kg: $0, lbs: lbs) : nil } ?? "-",
                  text: Binding(get: { set.weightText }, set: { v in session.updateSet(exerciseId, set.id) { $0.weightText = v } }),
                  keyboard: .decimalPad, width: SetColumns.weight, label: lbs ? "Weight in pounds" : "Weight in kilograms")
            field(placeholder: previous?.reps.map(String.init) ?? "-",
                  text: Binding(get: { set.repsText }, set: { v in session.updateSet(exerciseId, set.id) { $0.repsText = v } }),
                  keyboard: .numberPad, width: SetColumns.reps, label: "Reps")

            Button {
                WorkoutKeyboard.dismiss()
                withAnimation(DS.Motion.quick) { session.toggleSet(exerciseId, set.id, previous: previous) }
            } label: {
                Image(systemName: "checkmark")
                    .font(.body.weight(.bold))
                    .foregroundStyle(set.done ? Color.white : DS.Palette.secondary)
                    .frame(width: 32, height: 32)
                    .background(set.done ? DS.Palette.positive : DS.Palette.raised,
                                in: RoundedRectangle(cornerRadius: DS.Radius.badge, style: .continuous))
                    .frame(width: SetColumns.check, height: DS.Layout.minTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(set.done ? "Set done. Tap to undo" : "Mark set done")
        }
    }

    private var kindColor: Color {
        switch set.kind {
        case .normal: return DS.Palette.primary
        case .warmup: return DS.Palette.warning
        case .dropset: return DS.Palette.accent
        case .failure: return DS.Palette.critical
        }
    }

    private func field(placeholder: String, text: Binding<String>, keyboard: UIKeyboardType, width: CGFloat, label: String) -> some View {
        TextField(placeholder, text: text)
            .keyboardType(keyboard)
            .multilineTextAlignment(.center)
            .font(DS.Typo.smallNumber)
            .frame(width: width, height: 36)
            .background(set.done ? Color.clear : DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.badge, style: .continuous))
            .accessibilityLabel(label)
    }
}

/// Bottom bar while resting: countdown with progress, −15 s / +15 s, Skip.
struct RestTimerBar: View {
    let accent: Color

    var body: some View {
        let session = WorkoutSession.shared
        if let end = session.restEndsAt {
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                let left = max(0, end.timeIntervalSince(ctx.date))
                VStack(spacing: DS.Space.s) {
                    DSProgressBar(progress: session.restTotal > 0 ? left / Double(session.restTotal) : 0, color: accent,
                                  accessibilityText: "Rest \(WorkoutLogMath.clock(Int(left.rounded(.up)))) left")
                    HStack {
                        Button("−15") { session.adjustRest(by: -15) }.buttonStyle(.dsSecondary(accent, size: .small))
                        Spacer()
                        Text(WorkoutLogMath.clock(Int(left.rounded(.up)))).font(DS.Typo.number)
                        Spacer()
                        Button("+15") { session.adjustRest(by: 15) }.buttonStyle(.dsSecondary(accent, size: .small))
                        Button("Skip") { session.skipRest() }.buttonStyle(.dsPrimary(accent, size: .small))
                    }
                }
                .padding(DS.Space.m)
                .dsGlass(in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            }
        }
    }
}
