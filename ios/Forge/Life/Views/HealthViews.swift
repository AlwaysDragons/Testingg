import PhotosUI
import UIKit
import SwiftUI

/// A subtle PR card: shown once per new PR, with a haptic. Dismiss by tapping.
@Observable
@MainActor
final class Celebrations {
    var pr: PRRecord?

    /// Call after each Hevy refresh.
    func check(_ model: AppModel) {
        let fresh = PRWatcher.check(model.analysis.recentPRs)
        if let p = fresh.max(by: { $0.date < $1.date }) {
            pr = p
            DS.Haptics.success()
        }
    }
}

struct PRBanner: View {
    @Environment(AppModel.self) private var model
    let pr: PRRecord
    let dismiss: () -> Void

    var body: some View {
        Button(action: dismiss) {
            HStack(spacing: DS.Space.m) {
                Image(systemName: "trophy").font(.title3.weight(DS.symbolWeight)).foregroundStyle(DS.Palette.positive)   // improvements are green; red means a problem
                VStack(alignment: .leading, spacing: 2) {
                    Text("New PR: \(pr.title)").font(DS.Typo.bodyEmphasis)
                    Text("\(Fmt.weight(pr.e1rm, lbs: model.useLbs)) estimated 1RM, up from \(Fmt.weight(pr.previousBest, lbs: model.useLbs))")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                Spacer(minLength: 0)
            }
            .dsCard()
        }
        .buttonStyle(.plain)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityHint("Dismiss")
    }
}

/// Recovery ring (0-100) from the existing readiness score, with its factors and today's verdict.
struct RecoverySection: View {
    @Environment(AppModel.self) private var model
    let accent: Color
    @State private var showInputs = false

    var body: some View {
        let check = model.readinessCheck
        if let r = model.trustedReadiness {
            let tone = ReadinessTone(score: r.score)
            Section {
                Button { showInputs = true } label: {
                    HStack(spacing: DS.Space.l) {
                        ZStack {
                            ProgressRing(progress: Double(r.score) / 100, accent: tone.color, lineWidth: 8, size: 72)
                            Text("\(r.score)").font(DS.Typo.bodyEmphasis).monospacedDigit()
                        }
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            Text("\(tone.word) · \(SkipOrPush.verdict(r.score)?.label ?? r.label)").font(DS.Typo.bodyEmphasis)
                            Text(r.advice.replacingOccurrences(of: "Push intensity", with: "Go hard")).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).lineLimit(3)
                            Text("See what this is based on").font(DS.Typo.caption).foregroundStyle(DS.Palette.accent)
                        }
                    }
                    .padding(.vertical, DS.Space.s)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } header: { SectionHeader(title: "Readiness") }
            .listRowBackground(DS.Palette.surface)
            .sheet(isPresented: $showInputs) { ReadinessInputsSheet(readiness: r, check: check) }
        } else if !model.health.isEmpty || model.hasHevy {
            Section {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("Not enough data for readiness").font(DS.Typo.bodyEmphasis)
                    Text("Needs \(ListFormatter.localizedString(byJoining: check.missing)) from the last \(ReadinessGate.freshDays) days. No training advice until then.")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    ForEach(check.inputs.filter { $0.name != "Training load" }) { i in
                        Text("\(i.name): " + HealthSignalAdvice.lastReading(i.latest, isFresh: i.isFresh))
                            .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                }
                .padding(.vertical, DS.Space.xs)
                NavigationLink("Fix Apple Health") { TrainingSettingsView() }
            } header: { SectionHeader(title: "Readiness") } footer: {
                Text(HealthSignalAdvice.watchMessage + " Sleep: " + HealthSignalAdvice.sleepFix)
            }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

/// Green / amber / red with a word, so colour is never the only signal.
struct ReadinessTone {
    let score: Int
    var word: String { score >= 65 ? "Good" : score >= 50 ? "Fair" : "Low" }
    var color: Color { score >= 65 ? DS.Palette.positive : score >= 50 ? DS.Palette.warning : DS.Palette.critical }
}

/// What the score is built from: each input, its latest date, and its own sub-score.
struct ReadinessInputsSheet: View {
    let readiness: Readiness
    let check: ReadinessGate.Result
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(readiness.factors) { f in
                        let date = check.inputs.first { $0.name == f.name }?.latest
                        let plain = f.name == "Training load" && f.value.hasPrefix("0 sets") ? "No sets in the last 48 hours" : "\(f.name): \(f.value)"
                        let when = date.map { $0.formatted(date: .abbreviated, time: .omitted) }
                        let sub = [f.name == "Training load" ? nil : f.detail, when.map { f.name == "Training load" ? "last workout \($0)" : $0 }].compactMap { $0 }.joined(separator: " · ")
                        ListRow(title: plain, subtitle: sub) {
                            RowValue(text: "\(f.score)")
                        }
                    }
                } footer: { Text("Each input scores 0 to 100. Weights: HRV 35%, sleep 30%, resting HR 20%, training load 15%. Inputs older than \(ReadinessGate.freshDays) days are left out.") }
                .listRowBackground(DS.Palette.surface)
                if !check.missing.isEmpty {
                    Section {
                        Text("Left out (no recent reading): \(check.missing.joined(separator: ", "))").font(DS.Typo.caption)
                    }
                    .listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Readiness \(readiness.score)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Nutrition

/// Water, protein, calories against targets, plus supplements. Quick-log in a couple of taps.
struct NutritionSection: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    let area: Area
    @State private var showLog = false

    /// The number and "of goal" text for a target column. Water is stored in ml and converted once here
    /// (fl oz when imperial is on); converting a target already in display units would show 32 fl oz as "1".
    static func columnText(_ t: Nutrition.Target, imperial: Bool) -> (today: String, goal: String) {
        if WaterUnits.isMl(t.unit) {
            return (WaterUnits.number(ml: t.today, imperial: imperial), WaterUnits.text(ml: t.goal, imperial: imperial))
        }
        return (Summaries.number(t.today), "\(Summaries.number(t.goal)) \(t.unit)")
    }

    var body: some View {
        let accent = DS.Palette.area(for: area)
        let targets = Nutrition.targets(config: area.config, metrics: store.metrics(in: area))
        Section {
            HStack {
                ForEach(targets) { t in
                    let text = Self.columnText(t, imperial: model.useLbs)
                    let today = text.today
                    let goal = text.goal
                    VStack(spacing: DS.Space.xs) {
                        ProgressRing(progress: t.progress, accent: accent, lineWidth: 5, size: 44)
                        Text(today).font(DS.Typo.bodyEmphasis).monospacedDigit()
                        Text(t.label).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(t.label) \(today) of \(goal)")
                }
            }
            .padding(.vertical, DS.Space.s)
            Button("Quick log") { showLog = true }
                // On one row: a sheet on the Section is attached to every row of it.
                .sheet(isPresented: $showLog) { NutritionLogSheet(area: area) }
        } header: { SectionHeader(title: "Nutrition today") }
        .listRowBackground(DS.Palette.surface)
    }
}

struct NutritionLogSheet: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let area: Area
    @State private var protein = ""
    @State private var calories = ""
    @State private var meal = ""
    @State private var saving = false
    @State private var failed = false
    @State private var pendingSupplements: Set<String> = []
    /// Protein / calories already saved by a meal whose note didn't save: a retry writes the note with them
    /// (the fields are cleared so the numbers aren't logged twice).
    @State private var savedProtein: Double?
    @State private var savedCalories: Double?
    /// "Added 8 fl oz" or why a water tap failed, under the water buttons.
    @State private var waterStatus: (text: String, failed: Bool)?
    /// Return moves meal → protein → calories, then logs: a meal is typed without leaving the keyboard.
    @FocusState private var field: MealField?
    private enum MealField: Hashable { case meal, protein, calories }

    var body: some View {
        NavigationStack {
            Form {
                if failed, let e = store.lastError {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
                Section("Water") {
                    // Side by side; stacked at large text sizes so "+24 fl oz" never truncates (as on the Nutrition page).
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: DS.Space.s) { waterButtons }
                        VStack(spacing: DS.Space.s) { waterButtons }
                    }
                    if let waterStatus {
                        Text(waterStatus.text).font(DS.Typo.caption)
                            .foregroundStyle(waterStatus.failed ? DS.Palette.critical : DS.Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .listRowBackground(DS.Palette.surface)
                Section {
                    TextField("What did you eat?", text: $meal, prompt: Text.dsPrompt("What did you eat?"))
                        .focused($field, equals: .meal)
                        .submitLabel(.next)
                        .onSubmit { field = .protein }
                    TextField("Protein (g)", text: $protein, prompt: Text.dsPrompt("Protein (g)")).keyboardType(.decimalPad)
                        .focused($field, equals: .protein)
                    TextField("Calories", text: $calories, prompt: Text.dsPrompt("Calories")).keyboardType(.numberPad)
                        .focused($field, equals: .calories)
                    Button("Log meal") { logMeal() }
                        .disabled(saving || !canLogMeal)
                        .dsLoading(saving)
                } header: { Text("Meal") } footer: {
                    if let line = todayLine { Text(line) }
                }
                .listRowBackground(DS.Palette.surface)
                let supplements = Nutrition.supplements(config: area.config)
                if !supplements.isEmpty {
                    let taken = Nutrition.takenToday(store.logs(in: area))
                    Section("Supplements") {
                        ForEach(supplements, id: \.self) { s in
                            Button {
                                // pendingSupplements blocks a second tap before the log reloads.
                                guard !taken.contains(s), !pendingSupplements.contains(s) else { return }
                                DS.Haptics.success()
                                pendingSupplements.insert(s)
                                Task {
                                    await store.addLog(to: area, note: s, data: .object(["supplement": .string(s)]))
                                    pendingSupplements.remove(s)
                                }
                            } label: {
                                ListRow(title: s, symbol: taken.contains(s) ? "checkmark.circle.fill" : "circle",
                                        accent: taken.contains(s) ? DS.Palette.positive : DS.Palette.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Log nutrition")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                // Number pads have no return key: "Next" / "Log" sit above the keyboard.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    if field == .protein {
                        Button("Next") { field = .calories }
                    } else if field == .calories {
                        Button("Log meal") { logMeal() }.disabled(saving || !canLogMeal)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var canLogMeal: Bool { !mealNote.isEmpty || protein.positiveNumber != nil || calories.positiveNumber != nil }

    /// Water logs one entry per tap; it says so (or why it failed) instead of staying silent.
    private func addWater(_ ml: Double) {
        DS.Haptics.tap()
        Task {
            let text = WaterAmount.text(ml: ml, imperial: model.useLbs)
            if await store.addWaterEntry(to: area, ml: ml) != nil {
                waterStatus = ("Added \(text)", false)
                UIAccessibility.post(notification: .announcement, argument: "Added \(text) water")
            } else {
                DS.Haptics.warning()
                waterStatus = (store.lastError ?? "Couldn't add water. Try again.", true)
            }
        }
    }

    /// "So far today: 85 g protein · 1,420 kcal", from what's logged (nothing is estimated); nil before anything is logged.
    private var todayLine: String? {
        let t = Nutrition.targets(config: area.config, metrics: store.metrics(in: area))
        let parts = t.filter { $0.metric != "water_ml" && $0.today > 0 }
            .map { (x: Nutrition.Target) -> String in
                let unit = x.metric == "protein_g" ? "g protein" : x.unit
                return Summaries.number(x.today) + " " + unit
            }
        return parts.isEmpty ? nil : "So far today: " + parts.joined(separator: " · ")
    }

    @ViewBuilder private var waterButtons: some View {
        ForEach(WaterAmount.quickAmounts(imperial: model.useLbs), id: \.label) { q in
            Button(q.label) { addWater(q.ml) }
                .buttonStyle(.dsSecondary(size: .small))
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Add " + String(q.label.dropFirst()) + " water")
        }
    }

    private var mealNote: String { String(meal.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)) }

    /// Logs everything typed, then closes; stays open with the error on failure so the input isn't lost.
    private func logMeal() {
        guard !saving else { return }
        let p = protein.positiveNumber, c = calories.positiveNumber, note = mealNote
        saving = true
        Task {
            var ok = true
            // The write's own result, not `lastError` (a failed reload afterwards made a saved value look failed).
            if let p {
                if await store.addMetricChecked(to: area, name: "protein_g", value: p, unit: "g") {
                    protein = ""   // cleared so a retry doesn't log it twice
                    savedProtein = p
                } else { ok = false }
            }
            if let c {
                if await store.addMetricChecked(to: area, name: "calories", value: c, unit: "kcal") {
                    calories = ""
                    savedCalories = c
                } else { ok = false }
            }
            if !note.isEmpty {
                // Protein and calories go on the meal log too, so Recent meals can repeat it exactly
                // (also on a retry, after the numbers were saved and their fields cleared).
                let data = RecentMeals.logData(protein: p ?? savedProtein, calories: c ?? savedCalories)
                if await store.addLog(to: area, note: note, data: data) {
                    meal = ""
                    savedProtein = nil
                    savedCalories = nil
                } else { ok = false }
            }
            saving = false
            if ok { DS.Haptics.success(); dismiss() } else { failed = true }
        }
    }

}

extension LifeStore {
    /// The Nutrition area, created with default targets the first time it's needed.
    func nutritionArea() async -> Area? {
        if let a = areas.first(where: { $0.config["targets"] != nil }) ?? area(named: "Nutrition") { return a }
        guard let a = await createArea(name: "Nutrition", kind: "custom", icon: "drop", color: "#4FB3D9") else { return nil }
        let targets = JSONValue.object(Dictionary(uniqueKeysWithValues: Nutrition.defaults.map { ($0.0, JSONValue.number($0.3)) }))
        await updateArea(a, ["config": a.config.setting("targets", targets).setting("supplements", .array([]))])
        return area(a.id)
    }
}

// MARK: - Measurements + progress photos

struct MeasurementsView: View {
    @Environment(MeasurementStore.self) private var measurements
    @State private var showAdd = false
    /// A mistyped entry: long-press the latest value to remove it.
    @State private var deleting: Measurement?
    @State private var deleteError: String?

    var body: some View {
        @Bindable var measurements = measurements
        List {
            if measurements.measurements.isEmpty {
                Section {
                    DSEmptyState(symbol: "ruler", title: "No measurements yet", message: "Track waist, arms, body fat and progress photos.",
                                 color: DS.Palette.area(.health), actionTitle: "Add measurement") { showAdd = true }
                }
                .listRowBackground(DS.Palette.surface)
            }
            ForEach(measurements.types, id: \.self) { type in
                let series = measurements.measurements.filter { $0.type == type }
                Section {
                    if let last = series.first {
                        // Big rounded number with a smaller unit; the change stays neutral (smaller isn't always better).
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            DSNumber(value: Summaries.number(last.value), unit: last.unit, size: .large)
                            Text(series.count > 1 ? change(series) : last.recordedAt.formatted(date: .abbreviated, time: .omitted))
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                            // The whole journey, once there are a few entries ("−2.5 in since you started (Oct 3)").
                            if let total = MeasurementProgress.sinceFirst(series.map { (value: $0.value, unit: $0.unit, date: $0.recordedAt) }) {
                                Text(total).font(DS.Typo.caption.weight(.semibold)).foregroundStyle(DS.Palette.primary).dsLineLimit(2)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .contextMenu {
                            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = Summaries.number(last.value) + " " + last.unit }
                            Button("Delete this entry", systemImage: "trash", role: .destructive) { deleting = last }
                        }
                    }
                    if series.count > 1 {
                        DSSparkline(values: series.reversed().map(\.value), color: DS.Palette.area(.health))
                            .padding(.vertical, DS.Space.xs)
                    }
                } header: { SectionHeader(title: Summaries.label(forMetric: type)) }
                .listRowBackground(DS.Palette.surface)
            }
            let withPhotos = measurements.measurements.filter { $0.photoPath != nil || hasLocal($0) }
            if !withPhotos.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DS.Space.s) { ForEach(withPhotos) { PhotoThumb(measurement: $0) } }
                    }
                } header: { SectionHeader(title: "Progress photos") }
                .listRowBackground(DS.Palette.surface)
            }
            Section {
                Toggle("Back up photos to your private cloud", isOn: Binding(get: { !measurements.photosOnDevice }, set: { measurements.photosOnDevice = !$0 }))
            } footer: {
                Text(measurements.photosOnDevice ? "Photos stay on this device." : "Photos are saved to your private cloud. Only you can see them.")
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Measurements")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showAdd = true } label: { Image(systemName: "plus").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }.accessibilityLabel("Add measurement") } }
        .sheet(isPresented: $showAdd) { AddMeasurementSheet() }
        .refreshable { await measurements.reload() }
        .confirmationDialog("Delete this measurement?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { m in
            Button("Delete " + Summaries.number(m.value) + " " + m.unit, role: .destructive) {
                deleting = nil
                Task {
                    await measurements.delete(m)
                    deleteError = measurements.lastError
                }
            }
        } message: { m in Text("From \(m.recordedAt.formatted(date: .abbreviated, time: .omitted)). Its photo is deleted too.") }
        .alert("Couldn't delete", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("OK", role: .cancel) { deleteError = nil }
        } message: { Text(deleteError ?? "") }
    }

    /// Change since the previous measurement, in the latest one's unit.
    private func change(_ series: [Measurement]) -> String {
        guard series.count > 1 else { return "" }
        let last = series[0], prev = series[1]
        guard let p = MeasurementUnits.convert(prev.value, from: prev.unit, to: last.unit) else {
            return last.recordedAt.formatted(date: .abbreviated, time: .omitted)
        }
        let d = last.value - p
        return (d >= 0 ? "+" : "−") + Summaries.number(abs(d)) + " " + last.unit + " since " + prev.recordedAt.formatted(date: .abbreviated, time: .omitted)
    }

    private func hasLocal(_ m: Measurement) -> Bool {
        (UserDefaults.standard.dictionary(forKey: "measurements.localPhotos") as? [String: String])?[m.id.uuidString] != nil
    }
}

private struct PhotoThumb: View {
    @Environment(MeasurementStore.self) private var measurements
    let measurement: Measurement
    @State private var url: URL?
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                DS.Palette.raised
            }
            .frame(width: 96, height: 128)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
            Text(measurement.recordedAt.formatted(date: .abbreviated, time: .omitted)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress photo, \(measurement.recordedAt.formatted(date: .abbreviated, time: .omitted))")
        .task { url = await measurements.photoURL(measurement) }
        // Deleting removes the measurement and its photo: ask first (it used to delete on the menu tap).
        .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true } }
        .confirmationDialog("Delete this photo?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete photo and measurement", role: .destructive) { Task { await measurements.delete(measurement) } }
        } message: {
            Text("The \(Summaries.label(forMetric: measurement.type).lowercased()) entry from \(measurement.recordedAt.formatted(date: .abbreviated, time: .omitted)) is deleted with it.")
        }
    }
}

private struct AddMeasurementSheet: View {
    @Environment(MeasurementStore.self) private var measurements
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// One measurement in the entry; several can be saved together.
    struct Entry: Identifiable {
        var id = UUID()
        var type: String
        var value: String
        var unit: String
    }

    @State private var rows: [Entry] = []
    @State private var date = Date()
    @State private var item: PhotosPickerItem?
    @State private var photo: Data?
    @State private var saving = false
    @State private var savedIds: Set<UUID> = []
    private let types: [String] = ["waist", "chest", "arm", "thigh", "hips", "neck", "body_fat", "weight"]

    private func parsed(_ r: Entry) -> Double? { r.value.positiveNumber }
    /// Empty rows are skipped; anything typed must be a valid number.
    private var canSave: Bool {
        let filled = rows.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        return !saving && !filled.isEmpty && filled.allSatisfy { parsed($0) != nil }
    }

    var body: some View {
        NavigationStack {
            form
                .navigationTitle("New measurement")
                .navigationBarTitleDisplayMode(.inline)
                .onAppear {
                    measurements.lastError = nil
                    if rows.isEmpty { rows = [makeRow("waist")] }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
                .onChange(of: item) { _, new in Task { await loadPhoto(new) } }
        }
    }

    private var form: some View {
        Form {
            ForEach($rows) { $row in
                Section {
                    Picker("Type", selection: Binding(get: { row.type }, set: { t in row = makeRow(t, id: row.id) })) {
                        ForEach(types, id: \.self) { t in Text(Summaries.label(forMetric: t)).tag(t) }
                    }
                    HStack {
                        TextField("Value", text: $row.value, prompt: Text.dsPrompt(placeholder(row))).keyboardType(.decimalPad)
                            .accessibilityLabel("\(Summaries.label(forMetric: row.type)) in \(row.unit)")
                        // Only units that fit the type (no "%" waist, no "kg" arm).
                        Picker("Unit", selection: $row.unit) {
                            ForEach(MeasurementUnits.choices(row.type), id: \.self) { u in Text(u).tag(u) }
                        }
                        .labelsHidden()
                    }
                } footer: {
                    if let last = lastMeasurement(row.type) {
                        Text("Last time: \(Summaries.number(last.value)) \(last.unit) on \(last.recordedAt.formatted(date: .abbreviated, time: .omitted))")
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
            Section {
                Button("Add another measurement", systemImage: "plus") {
                    let next = types.first { t in !rows.contains { $0.type == t } } ?? "waist"
                    rows.append(makeRow(next))
                }
                DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                PhotosPicker(selection: $item, matching: .images) { photoLabel }
            } footer: {
                Text(measurements.photosOnDevice ? "Photos stay on this device." : "Photos are saved to your private cloud.")
            }
            .listRowBackground(DS.Palette.surface)
            if let e = measurements.lastError {
                Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
    }

    private func lastMeasurement(_ type: String) -> Measurement? {
        measurements.measurements.filter { $0.type == type }.max { $0.recordedAt < $1.recordedAt }
    }

    /// A row in the user's units. The value starts empty: last time's number is the grey prompt only, so a row
    /// you didn't touch is skipped instead of saving an old number as a new measurement.
    private func makeRow(_ type: String, id: UUID? = nil) -> Entry {
        Entry(id: id ?? UUID(), type: type, value: "", unit: MeasurementUnits.defaultUnit(type, lbs: model.useLbs))
    }

    /// "Last: 32.5" (in the row's unit) or "Value".
    private func placeholder(_ row: Entry) -> String {
        guard let last = lastMeasurement(row.type), let v = MeasurementUnits.convert(last.value, from: last.unit, to: row.unit) else { return "Value" }
        return "Last: " + Summaries.number(v)
    }

    private var photoLabel: some View {
        let added = photo != nil
        return Label(added ? "Photo added" : "Add progress photo", systemImage: added ? "checkmark" : "camera")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save") { save() }.disabled(!canSave)
        }
    }

    /// Saves each row in turn; saved rows are remembered, so a retry after an error never saves one twice.
    private func save() {
        guard canSave else { return }
        saving = true
        let at = Calendar.current.isDateInToday(date) ? Date() : date
        Task {
            var p = photo
            for r in rows where !savedIds.contains(r.id) {
                guard let v = parsed(r) else { continue }   // left empty
                guard await measurements.add(type: r.type, value: v, unit: r.unit, photo: p, at: at) else { saving = false; return }
                p = nil   // the photo goes with the first measurement only
                photo = nil
                savedIds.insert(r.id)
            }
            saving = false
            DS.Haptics.success()
            dismiss()
        }
    }

    static func progressJPEG(_ img: UIImage) -> Data? {
        let s = MeasurementUnits.scaledSize(width: Double(img.size.width), height: Double(img.size.height), maxLong: 2048)
        guard s.width > 0, s.height > 0 else { return nil }
        let size = CGSize(width: s.width, height: s.height)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.75)
    }

    private func loadPhoto(_ new: PhotosPickerItem?) async {
        guard let data = try? await new?.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
        // At most 2048 px on the long side: a 12 MP original was 3-5 MB per photo on disk and upload.
        photo = Self.progressJPEG(img)
    }
}
