import SwiftUI
import UIKit

/// Colors for the live workout screen. The green is darker in light mode than `DS.Palette.positive` so text
/// and the white label on the big button stay above 4.5:1 contrast.
enum LiveWorkoutStyle {
    /// Accent text and icons (light 5.0:1 on white, dark 8.8:1 on near-black).
    static let accent = Color(light: 0x1E7F52, dark: 0x3CC48A)
    /// Fill behind white text (5.0:1 in both modes).
    static let fill = Color(light: 0x1E7F52, dark: 0x1E7F52)
}

/// The live workout screen. Top: minimize, elapsed time with sets and volume, Finish. Then one exercise at a
/// time: its sets (tap one to select or correct it), "+ Add set" and the next exercise. A fixed bottom panel
/// holds the rest timer, weight and reps steppers, the big "Log set" button and previous / undo / next.
struct LiveWorkoutView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showLibrary = false
    @State private var replacing: UUID?
    @State private var showFinish = false
    @State private var showList = false
    @State private var confirmDiscard = false
    @State private var editingNotes: NotesTarget?
    @FocusState private var focused: LiveField?

    private var accent: Color { LiveWorkoutStyle.accent }

    var body: some View {
        let session = WorkoutSession.shared
        NavigationStack {
            Group {
                if let w = session.workout {
                    content(w)
                } else {
                    EmptyState(symbol: "dumbbell", title: "No workout running")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .dsScreen()
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = nil; WorkoutKeyboard.dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showLibrary) {
                ExerciseLibraryView(title: "Add exercises", multiSelect: true) { picked in
                    session.addExercises(picked)
                }
                .environment(model)
            }
            .sheet(item: Binding(get: { replacing.map(LiveReplaceTarget.init) }, set: { replacing = $0?.id })) { target in
                ExerciseLibraryView(title: "Replace exercise", multiSelect: false) { picked in
                    if let t = picked.first { session.replaceExercise(target.id, with: t) }
                }
                .environment(model)
            }
            .sheet(isPresented: $showList) {
                ExerciseListSheet(onAdd: { showList = false; showLibrary = true })
            }
            .sheet(item: $editingNotes) { target in
                ExerciseNotesSheet(exerciseId: target.id)
            }
            .sheet(isPresented: $showFinish) {
                FinishWorkoutView().environment(model)
            }
            .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard workout", role: .destructive) { session.discard() }
                Button("Keep training", role: .cancel) {}
            } message: {
                Text("Nothing is saved to Hevy.")
            }
        }
    }

    // MARK: Layout

    @ViewBuilder
    private func content(_ w: LoggedWorkout) -> some View {
        let current = LiveWorkoutEngine.currentExercise(w)
        let selected = LiveWorkoutEngine.selectedSetId(w)
        VStack(spacing: 0) {
            header(w)
            segmentBar(w)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        if let e = current {
                            exerciseSection(e, in: w, selected: selected)
                        } else {
                            EmptyState(symbol: "dumbbell", title: "Add your first exercise",
                                       message: "Pick from your Hevy library, then log sets from the panel below.",
                                       actionTitle: "Add exercise", action: { showLibrary = true })
                                .padding(.top, DS.Space.xl)
                        }
                    }
                    .padding(.horizontal, DS.Space.m)
                    .padding(.vertical, DS.Space.m)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: selected, initial: true) { _, id in scroll(proxy, to: id) }
                .onChange(of: focused) { _, _ in scroll(proxy, to: LiveWorkoutEngine.selectedSetId(w)) }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    scroll(proxy, to: WorkoutSession.shared.workout.flatMap(LiveWorkoutEngine.selectedSetId))
                }
            }
        }
        // The panel lives in the safe area: the list scrolls above it, also with the keyboard open.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            LiveBottomPanel(workout: w, focused: $focused, onPrimary: { primary(w) })
        }
        .onChange(of: current?.id, initial: true) { _, id in
            guard let id, let e = w.exercises.first(where: { $0.id == id }) else { return }
            WorkoutSession.shared.prefill(id, history: history(e, w))
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, to id: UUID?) {
        guard let id else { return }
        withAnimation(DS.Motion.quick) { proxy.scrollTo(id, anchor: .center) }
    }

    private func header(_ w: LoggedWorkout) -> some View {
        let session = WorkoutSession.shared
        return HStack(alignment: .center, spacing: DS.Space.s) {
            Button { focused = nil; session.isPresented = false } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(DS.Palette.primary)
                    .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Minimize workout")
            Spacer(minLength: DS.Space.xs)
            VStack(spacing: DS.Space.xxs) {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(WorkoutLogMath.clock(Int(ctx.date.timeIntervalSince(w.startedAt))))
                        .font(DS.Typo.largeNumber)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Text(LiveWorkoutEngine.summary(w))
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Workout time and totals")
            .accessibilityValue(LiveWorkoutEngine.summary(w))
            Spacer(minLength: DS.Space.xs)
            Button("Finish") { focused = nil; WorkoutKeyboard.dismiss(); showFinish = true }
                .buttonStyle(.dsPrimary(LiveWorkoutStyle.fill, size: .small))
                .accessibilityHint("Review and save the workout")
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.top, DS.Space.xs)
    }

    private func segmentBar(_ w: LoggedWorkout) -> some View {
        let segs = LiveWorkoutEngine.segments(w)
        let complete = segs.filter { $0 >= 1 }.count
        return HStack(spacing: DS.Space.xs) {
            ForEach(Array(segs.enumerated()), id: \.offset) { _, p in
                DSProgressBar(progress: p, color: accent, height: 4)
            }
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Space.s)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue("\(complete) of \(SiriSpeech.count(segs.count, "exercise")) complete")
    }

    @ViewBuilder
    private func exerciseSection(_ e: LoggedExercise, in w: LoggedWorkout, selected: UUID?) -> some View {
        let session = WorkoutSession.shared
        let index = w.exercises.firstIndex(where: { $0.id == e.id }) ?? 0
        let exMode = mode(e)
        let hist = history(e, w)
        let labels = WorkoutLogMath.setLabels(e.sets)
        // Best working sets before today (counted workouts only), for the trophy on a record set.
        let best = GymRecords.best(templateId: e.templateId, title: e.title, in: model.countedWorkouts, before: w.startedAt)

        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button { focused = nil; showList = true } label: {
                HStack(spacing: DS.Space.xs) {
                    Text("Exercise \(index + 1) of \(w.exercises.count)")
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .font(DS.Typo.secondary.weight(.semibold))
                .foregroundStyle(accent)
                .frame(minHeight: DS.Layout.minTouch)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Exercise \(index + 1) of \(w.exercises.count)")
            .accessibilityHint("Shows all exercises to jump or reorder")

            HStack(alignment: .top, spacing: DS.Space.s) {
                Text(e.title)
                    .font(DS.Typo.title)
                    .foregroundStyle(DS.Palette.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                exerciseMenu(e, index: index, count: w.exercises.count)
            }
            if !e.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(e.notes)
                    .font(DS.Typo.secondary)
                    .foregroundStyle(DS.Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        VStack(spacing: DS.Space.xs) {
            ForEach(Array(e.sets.enumerated()), id: \.element.id) { i, s in
                LiveSetRow(set: s, label: labels[i], mode: exMode, lbs: w.lbs,
                           last: LiveWorkoutEngine.lastText(WorkoutLogMath.previous(for: e.sets, index: i, history: hist), mode: exMode, lbs: w.lbs),
                           isSelected: s.id == selected,
                           isRecord: GymRecords.isRecord(s, lbs: w.lbs, best: best),
                           onSelect: { focused = nil; session.select(setId: s.id) },
                           onCheck: {
                               focused = nil
                               if s.done {
                                   session.select(setId: s.id)
                               } else {
                                   session.logSet(id: s.id, previous: WorkoutLogMath.previous(for: e.sets, index: i, history: hist))
                               }
                           })
                    .id(s.id)
                    .contextMenu {
                        ForEach(LoggedSetKind.allCases, id: \.self) { kind in
                            Button { session.updateSet(e.id, s.id) { $0.kind = kind } } label: {
                                if kind == s.kind { Label(kind.menuTitle, systemImage: "checkmark") } else { Text(kind.menuTitle) }
                            }
                        }
                        Button("Delete set", systemImage: "trash", role: .destructive) { session.deleteSet(e.id, s.id) }
                    }
            }
            Button { focused = nil; session.addSet(e.id) } label: {
                Label("Add set", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(.dsQuiet(accent))
        }

        if index + 1 < w.exercises.count {
            let next = w.exercises[index + 1]
            Button { focused = nil; session.selectExercise(next.id) } label: {
                HStack(spacing: DS.Space.sm) {
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text("Up next").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        Text(next.title).font(DS.Typo.bodyEmphasis).foregroundStyle(DS.Palette.primary).dsLineLimit(2)
                        Text(LiveWorkoutEngine.upNextText(next, lbs: w.lbs)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                    Spacer(minLength: DS.Space.s)
                    Image(systemName: "chevron.right").foregroundStyle(DS.Palette.secondary)
                }
                .padding(DS.Space.m)
                .frame(maxWidth: .infinity, minHeight: DS.Layout.minTouch, alignment: .leading)
                .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            }
            .buttonStyle(PressableCardStyle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Up next: \(next.title), \(LiveWorkoutEngine.upNextText(next, lbs: w.lbs))")
            .accessibilityHint("Switches to this exercise")
            .padding(.top, DS.Space.s)
        }
    }

    private func exerciseMenu(_ e: LoggedExercise, index: Int, count: Int) -> some View {
        let session = WorkoutSession.shared
        return Menu {
            Button("Notes", systemImage: "note.text") { editingNotes = NotesTarget(id: e.id) }
            Menu {
                Picker("Rest timer", selection: Binding(get: { e.restSeconds },
                                                        set: { v in session.updateExercise(e.id) { $0.restSeconds = v } })) {
                    ForEach(ExerciseCard.restOptions, id: \.self) { s in Text(ExerciseCard.restText(s)).tag(s) }
                }
            } label: {
                Label("Rest: \(ExerciseCard.restText(e.restSeconds))", systemImage: "timer")
            }
            Button("Replace exercise", systemImage: "arrow.triangle.2.circlepath") { replacing = e.id }
            if index > 0 { Button("Move up", systemImage: "arrow.up") { session.moveExercise(e.id, by: -1) } }
            if index + 1 < count { Button("Move down", systemImage: "arrow.down") { session.moveExercise(e.id, by: 1) } }
            Divider()
            Button("All exercises", systemImage: "list.bullet") { showList = true }
            Button("Add exercise", systemImage: "plus") { showLibrary = true }
            Divider()
            Button("Remove exercise", systemImage: "xmark", role: .destructive) { session.removeExercise(e.id) }
            Button("Discard workout", systemImage: "trash", role: .destructive) { confirmDiscard = true }
        } label: {
            Image(systemName: "ellipsis")
                .font(.title3.weight(.bold))
                .foregroundStyle(DS.Palette.primary)
                .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                .background(DS.Palette.raised, in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel("Exercise options")
    }

    // MARK: Actions and lookups

    private func primary(_ w: LoggedWorkout) {
        let session = WorkoutSession.shared
        switch LiveWorkoutEngine.primaryAction(w) {
        case .log(let id, _):
            focused = nil
            WorkoutKeyboard.dismiss()
            var previous: HevySet?
            if let loc = LiveWorkoutEngine.locate(w, setId: id) {
                let e = w.exercises[loc.exercise]
                previous = WorkoutLogMath.previous(for: e.sets, index: loc.set, history: history(e, w))
            }
            withAnimation(DS.Motion.quick) { session.logSet(id: id, previous: previous) }
        case .save:
            focused = nil
            WorkoutKeyboard.dismiss()
            DS.Haptics.success()
            withAnimation(DS.Motion.quick) { session.update { $0.selectedSetId = nil } }
        case .next(let id, _):
            withAnimation(DS.Motion.standard) { session.selectExercise(id) }
        case .finish:
            focused = nil
            WorkoutKeyboard.dismiss()
            showFinish = true
        case .addExercise:
            showLibrary = true
        }
    }

    private func history(_ e: LoggedExercise, _ w: LoggedWorkout) -> [HevySet] {
        WorkoutLogMath.previousSets(templateId: e.templateId, title: e.title, in: model.workouts, before: w.startedAt)
    }

    private func mode(_ e: LoggedExercise) -> LoggedExerciseMode {
        LoggedExerciseMode(hevyType: e.exerciseType ?? e.templateId.flatMap { model.templates[$0]?.type })
    }
}

private struct LiveReplaceTarget: Identifiable { let id: UUID }
private struct NotesTarget: Identifiable { let id: UUID }

/// Which bottom-panel value is being typed.
enum LiveField: Hashable { case weight, reps, duration, distance }

// MARK: - Set row

/// "1   140 × 10    Last 140 × 12   ◯". Tap the row to select it; tap the circle to log it in one tap
/// (or, when done, to select it for a correction).
struct LiveSetRow: View {
    static let checkSize: CGFloat = 56
    let set: LoggedSet
    let label: String
    let mode: LoggedExerciseMode
    let lbs: Bool
    let last: String?
    let isSelected: Bool
    /// A checked working set that beats every earlier session: a small trophy after the value.
    var isRecord = false
    let onSelect: () -> Void
    let onCheck: () -> Void

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            Button(action: onSelect) {
                HStack(spacing: DS.Space.sm) {
                    Text(label)
                        .font(DS.Typo.smallNumber)
                        .foregroundStyle(isSelected ? LiveWorkoutStyle.accent : DS.Palette.secondary)
                        .frame(minWidth: 28, alignment: .leading)
                    Text(LiveWorkoutEngine.valueText(set, mode: mode, lbs: lbs))
                        .font(DS.Typo.smallNumber)
                        .foregroundStyle(DS.Palette.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if isRecord {
                        Image(systemName: "trophy.fill")
                            .font(DS.Typo.caption)
                            .foregroundStyle(LiveWorkoutStyle.accent)
                            .transition(.scale.combined(with: .opacity))
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: DS.Space.s)
                    if let last {
                        Text("Last \(last)")
                            .font(DS.Typo.caption)
                            .foregroundStyle(DS.Palette.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: DS.Layout.minTouch, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LiveWorkoutEngine.accessibilityText(set, label: label, mode: mode, lbs: lbs) + (isRecord ? ", new record" : ""))
            .accessibilityValue(last.map { "Last time \($0)" } ?? "")
            .accessibilityHint(isSelected ? "Selected. Edit with the controls below" : "Selects this set")
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            Button(action: onCheck) {
                Image(systemName: set.done ? "checkmark.circle.fill" : "circle")
                    .font(.title.weight(.medium))
                    .foregroundStyle(set.done ? LiveWorkoutStyle.accent : DS.Palette.secondary)
                    // 56 pt: the one-tap log target, easy to hit with a sweaty thumb.
                    .frame(width: LiveSetRow.checkSize, height: LiveSetRow.checkSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(set.done ? "Set \(label) done. Select to correct" : "Log set \(label)")
        }
        .padding(.horizontal, DS.Space.sm)
        .background(isSelected ? DS.Palette.raised : DS.Palette.surface,
                    in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .strokeBorder(LiveWorkoutStyle.accent, lineWidth: 1.5)
            }
        }
    }
}

// MARK: - Bottom panel

/// Rest row (while resting), steppers for the selected set, the big button, then ‹ · Undo last set · ›.
struct LiveBottomPanel: View {
    let workout: LoggedWorkout
    var focused: FocusState<LiveField?>.Binding
    let onPrimary: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let session = WorkoutSession.shared
        let action = LiveWorkoutEngine.primaryAction(workout)
        let current = LiveWorkoutEngine.currentExercise(workout)
        let index = current.flatMap { c in workout.exercises.firstIndex(where: { $0.id == c.id }) } ?? 0
        VStack(spacing: DS.Space.sm) {
            if session.restEndsAt != nil { LiveRestRow() }
            if let e = current, let id = LiveWorkoutEngine.selectedSetId(workout),
               let s = e.sets.first(where: { $0.id == id }) {
                steppers(e, s)
                plateLine(e, s)
            }
            Button(action: onPrimary) {
                Text(LiveWorkoutEngine.primaryTitle(action))
                    .font(DS.Typo.bodyEmphasis)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .foregroundStyle(Color.white)
                    .background(LiveWorkoutStyle.fill, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
            }
            .buttonStyle(PressableCardStyle())
            .accessibilityLabel(LiveWorkoutEngine.primaryTitle(action))

            HStack(spacing: DS.Space.s) {
                Button { session.moveCurrentExercise(by: -1) } label: {
                    Image(systemName: "chevron.left").font(.body.weight(.semibold))
                        .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                        .contentShape(Rectangle())
                }
                .disabled(index == 0)
                .accessibilityLabel("Previous exercise")
                Spacer(minLength: 0)
                Button { withAnimation(DS.Motion.quick) { session.undoLast() } } label: {
                    Label("Undo last set", systemImage: "arrow.uturn.backward")
                        .font(DS.Typo.secondary.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(minHeight: DS.Layout.minTouch)
                        .contentShape(Rectangle())
                }
                .disabled(!session.canUndo)
                Spacer(minLength: 0)
                Button { session.moveCurrentExercise(by: 1) } label: {
                    Image(systemName: "chevron.right").font(.body.weight(.semibold))
                        .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                        .contentShape(Rectangle())
                }
                .disabled(index + 1 >= workout.exercises.count)
                .accessibilityLabel("Next exercise")
            }
            .foregroundStyle(DS.Palette.primary)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.top, DS.Space.sm)
        .padding(.bottom, DS.Space.xs)
        .background(DS.Palette.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(DS.Palette.hairline).frame(height: 1) }
    }

    /// Barbell lifts: the plates to load on each side for the weight on screen (read-only, a glance).
    @ViewBuilder
    private func plateLine(_ e: LoggedExercise, _ s: LoggedSet) -> some View {
        let mode = LoggedExerciseMode(hevyType: e.exerciseType ?? e.templateId.flatMap { model.templates[$0]?.type })
        if mode == .weightReps, PlateLoad.isBarbell(e.title),
           let w = WorkoutLogMath.number(s.weightText),
           let line = PlateLoad.line(total: w, lbs: workout.lbs) {
            Label(line, systemImage: "circle.grid.2x1")
                .font(DS.Typo.caption)
                .foregroundStyle(DS.Palette.secondary)
                .monospacedDigit()
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(PlateLoad.spoken(total: w, lbs: workout.lbs) ?? line)
        }
    }

    @ViewBuilder
    private func steppers(_ e: LoggedExercise, _ s: LoggedSet) -> some View {
        let mode = LoggedExerciseMode(hevyType: e.exerciseType ?? e.templateId.flatMap { model.templates[$0]?.type })
        let fields = specs(e, s, mode: mode)
        if typeSize.isAccessibilitySize {
            VStack(spacing: DS.Space.s) { ForEach(fields) { LiveStepperField(spec: $0, focused: focused) } }
        } else {
            HStack(spacing: DS.Space.s) { ForEach(fields) { LiveStepperField(spec: $0, focused: focused) } }
        }
    }

    private func specs(_ e: LoggedExercise, _ s: LoggedSet, mode: LoggedExerciseMode) -> [LiveFieldSpec] {
        let session = WorkoutSession.shared
        let lbs = workout.lbs
        let unit = lbs ? "lb" : "kg"
        let unitWord = lbs ? "pounds" : "kilograms"
        let weightStep = LiveWorkoutEngine.weightStep(lbs: lbs)
        let weight = LiveFieldSpec(
            field: .weight, title: mode == .repsOnly ? "Added \(unit)" : "Weight (\(unit))",
            text: s.weightText, placeholder: "0", keyboard: .decimalPad,
            spoken: "\(WorkoutLogMath.number(s.weightText).map(LiveWorkoutEngine.number) ?? "0") \(unitWord)",
            stepLabel: "\(LiveWorkoutEngine.number(weightStep)) \(unitWord)",
            step: { dir in session.updateSet(e.id, s.id) { $0.weightText = LiveWorkoutEngine.stepped($0.weightText, by: Double(dir) * weightStep) } },
            commit: { v in session.updateSet(e.id, s.id) { $0.weightText = v } })
        let reps = LiveFieldSpec(
            field: .reps, title: "Reps", text: s.repsText, placeholder: "0", keyboard: .numberPad,
            spoken: SiriSpeech.count(WorkoutLogMath.reps(s.repsText) ?? 0, "rep"), stepLabel: "1 rep",
            step: { dir in session.updateSet(e.id, s.id) { $0.repsText = LiveWorkoutEngine.stepped($0.repsText, by: Double(dir)) } },
            commit: { v in session.updateSet(e.id, s.id) { $0.repsText = v } })
        let duration = LiveFieldSpec(
            field: .duration, title: "Time", text: s.durationSeconds.map { WorkoutLogMath.clock($0) } ?? "",
            placeholder: "0:00", keyboard: .numbersAndPunctuation,
            spoken: SiriSpeech.count(s.durationSeconds ?? 0, "second"), stepLabel: "15 seconds",
            step: { dir in session.updateSet(e.id, s.id) { $0.durationSeconds = max(0, ($0.durationSeconds ?? 0) + dir * LiveWorkoutEngine.durationStep) } },
            commit: { v in session.updateSet(e.id, s.id) { $0.durationSeconds = LiveWorkoutEngine.seconds(fromText: v) } })
        let distStep = LiveWorkoutEngine.distanceStepMeters(lbs: lbs)
        let distance = LiveFieldSpec(
            field: .distance, title: lbs ? "Miles" : "Km",
            text: s.distanceMeters.map { LiveWorkoutEngine.distanceText(meters: $0, lbs: lbs) } ?? "",
            placeholder: "0", keyboard: .decimalPad,
            spoken: "\(LiveWorkoutEngine.distanceText(meters: s.distanceMeters ?? 0, lbs: lbs)) \(lbs ? "miles" : "kilometers")",
            stepLabel: lbs ? "0.1 miles" : "0.1 kilometers",
            step: { dir in session.updateSet(e.id, s.id) { $0.distanceMeters = max(0, ($0.distanceMeters ?? 0) + Double(dir) * distStep) } },
            commit: { v in session.updateSet(e.id, s.id) { $0.distanceMeters = LiveWorkoutEngine.meters(fromText: v, lbs: lbs) } })
        switch mode {
        case .weightReps: return [weight, reps]
        case .repsOnly: return [reps, weight]
        case .duration: return [duration]
        case .distanceDuration: return [distance, duration]
        }
    }
}

struct LiveFieldSpec: Identifiable {
    var id: LiveField { field }
    let field: LiveField
    let title: String
    let text: String
    let placeholder: String
    let keyboard: UIKeyboardType
    /// VoiceOver value ("140 pounds").
    let spoken: String
    /// VoiceOver step size ("5 pounds").
    let stepLabel: String
    /// −1 or +1.
    let step: (Int) -> Void
    let commit: (String) -> Void
}

/// "−  140  +": tap the value to type it.
struct LiveStepperField: View {
    let spec: LiveFieldSpec
    var focused: FocusState<LiveField?>.Binding
    @State private var draft = ""

    var body: some View {
        VStack(spacing: DS.Space.xxs) {
            Text(spec.title).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).lineLimit(1)
            HStack(spacing: 0) {
                stepButton(-1, symbol: "minus", label: "Decrease \(spec.title) by \(spec.stepLabel)")
                TextField(spec.placeholder, text: Binding(
                    get: { focused.wrappedValue == spec.field ? draft : spec.text },
                    set: { v in draft = v; spec.commit(v) }))
                    .keyboardType(spec.keyboard)
                    .focused(focused, equals: spec.field)
                    .multilineTextAlignment(.center)
                    .font(DS.Typo.number)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, minHeight: DS.Layout.minTouch)
                    .accessibilityLabel(spec.title)
                    .accessibilityValue(spec.spoken)
                stepButton(1, symbol: "plus", label: "Increase \(spec.title) by \(spec.stepLabel)")
            }
            .background(DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        }
        .frame(maxWidth: .infinity)
        .onChange(of: focused.wrappedValue) { _, f in
            if f == spec.field { draft = spec.text }
        }
    }

    private func stepButton(_ dir: Int, symbol: String, label: String) -> some View {
        Button {
            focused.wrappedValue = nil
            spec.step(dir)
            DS.Haptics.selection()
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.bold))
                .foregroundStyle(DS.Palette.primary)
                .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Rest row

/// "Rest 0:55" with −15 / +15 / Skip and a progress bar. Only while resting.
struct LiveRestRow: View {
    var body: some View {
        let session = WorkoutSession.shared
        if let end = session.restEndsAt {
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                let left = max(0, end.timeIntervalSince(ctx.date))
                let clock = WorkoutLogMath.clock(Int(left.rounded(.up)))
                VStack(spacing: DS.Space.xs) {
                    HStack(spacing: DS.Space.s) {
                        Text("Rest \(clock)")
                            .font(DS.Typo.number)
                            .foregroundStyle(DS.Palette.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .accessibilityLabel("Rest, \(clock) left")
                        Spacer(minLength: DS.Space.xs)
                        Button("−15") { session.adjustRest(by: -15) }
                            .buttonStyle(.dsSecondary(LiveWorkoutStyle.accent, size: .small))
                            .accessibilityLabel("Rest 15 seconds less")
                        Button("+15") { session.adjustRest(by: 15) }
                            .buttonStyle(.dsSecondary(LiveWorkoutStyle.accent, size: .small))
                            .accessibilityLabel("Rest 15 seconds more")
                        Button("Skip") { session.skipRest() }
                            .buttonStyle(.dsSecondary(LiveWorkoutStyle.accent, size: .small))
                            .accessibilityLabel("Skip rest")
                    }
                    DSProgressBar(progress: session.restTotal > 0 ? left / Double(session.restTotal) : 0,
                                  color: LiveWorkoutStyle.accent, height: 4,
                                  accessibilityText: "Rest \(clock) left")
                }
            }
        }
    }
}

// MARK: - Sheets

/// Every exercise: tap to jump, drag to reorder, swipe to remove.
struct ExerciseListSheet: View {
    let onAdd: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let session = WorkoutSession.shared
        NavigationStack {
            List {
                if let w = session.workout {
                    let currentId = LiveWorkoutEngine.currentExercise(w)?.id
                    ForEach(w.exercises) { e in
                        let done = e.sets.filter(\.done).count
                        Button {
                            session.selectExercise(e.id)
                            dismiss()
                        } label: {
                            HStack(spacing: DS.Space.sm) {
                                Image(systemName: done == e.sets.count && done > 0 ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(done == e.sets.count && done > 0 ? LiveWorkoutStyle.accent : DS.Palette.secondary)
                                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                    Text(e.title).font(DS.Typo.bodyEmphasis).foregroundStyle(DS.Palette.primary).dsLineLimit(2)
                                    Text("\(done) of \(SiriSpeech.count(e.sets.count, "set")) done")
                                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                                }
                                Spacer(minLength: DS.Space.s)
                                if e.id == currentId {
                                    Text("Now").font(DS.Typo.caption.weight(.semibold)).foregroundStyle(LiveWorkoutStyle.accent)
                                }
                            }
                            .frame(minHeight: DS.Layout.minTouch)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint("Switches to this exercise")
                    }
                    .onMove { session.moveExercises(from: $0, to: $1) }
                    .onDelete { offsets in
                        for i in offsets where w.exercises.indices.contains(i) { session.removeExercise(w.exercises[i].id) }
                    }
                    .listRowBackground(DS.Palette.surface)
                    Button { onAdd() } label: { Label("Add exercise", systemImage: "plus") }
                        .foregroundStyle(LiveWorkoutStyle.accent)
                        .listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Notes for one exercise (sent to Hevy with it).
struct ExerciseNotesSheet: View {
    let exerciseId: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let session = WorkoutSession.shared
        NavigationStack {
            Form {
                TextField("Add notes here…", text: Binding(
                    get: { session.workout?.exercises.first(where: { $0.id == exerciseId })?.notes ?? "" },
                    set: { v in session.updateExercise(exerciseId) { $0.notes = v } }), axis: .vertical)
                    .lineLimit(3...8)
                    .listRowBackground(DS.Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
    }
}
