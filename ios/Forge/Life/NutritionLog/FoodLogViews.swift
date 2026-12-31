import SwiftUI
import UIKit

// The Nutrition page's "Log food" flow: type or say what you ate → estimates (label values, USDA, Open Food
// Facts) on a review card you can adjust → one tap logs it. Plus the day's food grouped by meal, one-tap
// chips for foods you log often, and "Add estimate" for foods logged without calories.

/// Composer at the top of Nutrition: text or voice, then review (tap the arrow) or log now (hold it).
struct FoodComposerSection: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(CloudSync.self) private var cloud
    let area: Area
    let accent: Color

    @State private var text = ""
    @State private var dictation = Dictation()
    @State private var dictationBase = ""
    @State private var estimating = false
    @State private var error: String?
    @State private var review: FoodReviewRequest?
    @State private var undo: FoodUndo?
    @State private var busyPick: UUID?
    @FocusState private var focused: Bool

    var body: some View {
        let picks = FoodQuickPicks.picks(logs: store.logs(in: area), metrics: store.metrics(in: area))
        Section {
            HStack(alignment: .bottom, spacing: DS.Space.s) {
                TextField("Log food", text: $text, prompt: Text.dsPrompt("What did you eat? e.g. 2 eggs and toast"), axis: .vertical)
                    .lineLimit(1...4)
                    .focused($focused)
                    .submitLabel(.done)
                    .disabled(estimating)
                    .onSubmit { start(quick: false) }
                    .accessibilityLabel("What did you eat")
                micButton
                sendButton
            }
            .padding(.vertical, DS.Space.xs)

            if estimating {
                HStack(spacing: DS.Space.s) {
                    ProgressView()
                    Text("Estimating from labels and USDA…").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if let error {
                Text(error).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical).fixedSize(horizontal: false, vertical: true)
            }
            if let undo {
                HStack {
                    Text(undo.title).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).lineLimit(2)
                    Spacer()
                    Button("Undo") { runUndo(undo) }.font(DS.Typo.caption.weight(.semibold))
                        .accessibilityLabel("Undo: \(undo.title)")
                }
                .transition(.opacity)
                .task(id: undo.id) {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    if self.undo?.id == undo.id { withAnimation { self.undo = nil } }
                }
            }
            if !picks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.s) {
                        ForEach(picks) { pick in chip(pick) }
                    }
                    .padding(.vertical, DS.Space.xxs)
                }
                .accessibilityLabel("Foods you log often")
            }
        } header: {
            SectionHeader(title: "Log food")
        } footer: {
            Text("Tap the arrow to review the estimate, or hold it to log right away. Numbers are estimates from labels, USDA and Open Food Facts; you can change them.")
        }
        .listRowBackground(DS.Palette.surface)
        .sheet(item: $review) { req in
            FoodReviewSheet(area: area, request: req) { title, ids in
                text = ""
                withAnimation { undo = FoodUndo(ids: ids, title: title) }
            }
        }
        .onDisappear { dictation.stop() }
    }

    private var micButton: some View {
        Button {
            DS.Haptics.tap()
            dictationBase = text.isEmpty ? "" : text + " "
            Task { await dictation.toggle { words in text = dictationBase + words } }
        } label: {
            Image(systemName: dictation.isRecording ? "stop.circle.fill" : "mic")
                .font(.title3.weight(DS.symbolWeight))
                .foregroundStyle(dictation.isRecording ? DS.Palette.critical : accent)
                .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
        }
        .buttonStyle(.plain)
        .disabled(estimating)
        .accessibilityLabel(dictation.isRecording ? "Stop dictation" : "Say what you ate")
        .overlay(alignment: .bottom) {
            if let e = dictation.error { Text(e).font(DS.Typo.micro).foregroundStyle(DS.Palette.critical).fixedSize().offset(y: 14).accessibilityHidden(true) }
        }
    }

    private var sendButton: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Menu {
            Button("Log now without review", systemImage: "bolt") { start(quick: true) }
            Button("Review the estimate", systemImage: "list.bullet.rectangle") { start(quick: false) }
        } label: {
            Image(systemName: "arrow.up.circle.fill")
                .font(.title2.weight(DS.symbolWeight))
                .foregroundStyle(empty ? DS.Palette.tertiary : accent)
                .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
        } primaryAction: {
            start(quick: false)
        }
        .disabled(empty || estimating)
        .accessibilityLabel("Estimate")
        .accessibilityHint("Shows the estimate to check. Hold for log now.")
    }

    private func chip(_ pick: FoodQuickPicks.Pick) -> some View {
        let kcal = pick.entry.values.calories.map { " · \(FoodFormat.whole($0))" } ?? ""
        return Button {
            logAgain(pick.entry)
        } label: {
            Text(pick.entry.name + kcal)
                .font(DS.Typo.caption)
                .lineLimit(1)
                .padding(.horizontal, DS.Space.sm)
                .padding(.vertical, DS.Space.s)
                .background(DS.Palette.raised, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busyPick != nil)
        .opacity(busyPick == pick.id ? 0.5 : 1)
        .accessibilityLabel("Log \(pick.entry.name) again, \(pick.entry.values.spoken)")
    }

    // MARK: Actions

    private func start(quick: Bool) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !estimating else { return }
        if dictation.isRecording { dictation.stop() }
        focused = false
        error = nil
        estimating = true
        Task {
            defer { estimating = false }
            do {
                let r = try await FoodEstimator.estimate(t, supabase: cloud.supabase, claudeKey: model.claudeKey, model: model.aiModel)
                if r.items.isEmpty {
                    DS.Haptics.warning()
                    error = r.questions.first ?? "Couldn't find that food. Add a brand or size, or the calories from the label."
                    return
                }
                let req = FoodReviewRequest(items: r.items.map(FoodReviewItem.init), questions: r.questions, meal: r.meal, attachTo: nil)
                if quick && r.questions.isEmpty {
                    await quickLog(req)
                } else {
                    review = req
                }
            } catch {
                DS.Haptics.warning()
                self.error = FoodEstimator.friendly(error)
            }
        }
    }

    private func quickLog(_ req: FoodReviewRequest) async {
        let group = UUID()
        let plans = req.items.compactMap { FoodLogWrite.plan($0, slot: req.meal, group: group) }
        let fresh = store.area(area.id) ?? area
        let out = await store.logFoods(plans, in: fresh)
        if out.ok {
            DS.Haptics.success()
            text = ""
            let title = FoodUndo.title(plans)
            withAnimation { undo = FoodUndo(ids: out.written, title: title) }
            UIAccessibility.post(notification: .announcement, argument: title)
        } else {
            DS.Haptics.warning()
            error = store.lastError ?? "Couldn't log that. Try again."
            // What did save can still be undone.
            if !out.written.isEmpty { undo = FoodUndo(ids: out.written, title: "Logged \(out.written.count) of \(plans.count)") }
        }
    }

    private func logAgain(_ entry: FoodDayEntry) {
        guard busyPick == nil else { return }
        busyPick = entry.id
        DS.Haptics.tap()
        Task {
            let plan = FoodLogWrite.again(entry)
            let out = await store.logFoods([plan], in: store.area(area.id) ?? area)
            busyPick = nil
            if out.ok {
                DS.Haptics.success()
                let title = FoodUndo.title([plan])
                withAnimation { undo = FoodUndo(ids: out.written, title: title) }
                UIAccessibility.post(notification: .announcement, argument: title)
            } else {
                DS.Haptics.warning()
                error = store.lastError ?? "Couldn't log that. Try again."
            }
        }
    }

    private func runUndo(_ u: FoodUndo) {
        withAnimation { undo = nil }
        Task {
            var ok = true
            for id in u.ids where ok { ok = await store.deleteFoodEntry(logId: id, metricIds: []) }
            if ok { DS.Haptics.tap() } else {
                DS.Haptics.warning()
                error = store.lastError ?? "Couldn't undo. Try again."
            }
        }
    }
}

/// What the review sheet shows: new foods, or the estimate for a food that was logged without calories.
struct FoodReviewRequest: Identifiable {
    let id = UUID()
    var items: [FoodReviewItem]
    var questions: [String]
    var meal: MealSlot?
    var attachTo: FoodDayEntry?
}

/// The "Logged … · Undo" row: only the foods that tap just wrote.
struct FoodUndo: Equatable {
    let id = UUID()
    let ids: [UUID]
    let title: String

    /// "Logged ~370 kcal: Hershey's bar, Lay's".
    static func title(_ plans: [FoodLogWrite.Plan]) -> String {
        let kcal = plans.compactMap(\.values.calories).reduce(0, +)
        return "Logged ~\(FoodFormat.whole(kcal)) kcal: " + plans.map(\.note).joined(separator: ", ")
    }
}

// MARK: - Review card

struct FoodReviewSheet: View {
    @Environment(LifeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let area: Area
    let onLogged: (String, [UUID]) -> Void

    @State private var items: [FoodReviewItem]
    private let questions: [String]
    private let meal: MealSlot?
    private let attachTo: FoodDayEntry?
    /// Text being typed per item and field, so the field doesn't reformat while you type.
    @State private var typed: [String: String] = [:]
    @State private var saving = false
    @State private var saveError: String?
    /// Foods already written by an earlier try (a retry skips them).
    @State private var written: Set<UUID> = []
    @State private var planIds: [UUID: UUID] = [:]
    @State private var group = UUID()

    init(area: Area, request: FoodReviewRequest, onLogged: @escaping (String, [UUID]) -> Void) {
        self.area = area
        self.onLogged = onLogged
        _items = State(initialValue: request.items)
        questions = request.questions
        meal = request.meal
        attachTo = request.attachTo
    }

    private var total: FoodNutrients { items.map(\.values).reduce(FoodNutrients(calories: nil, proteinG: nil, carbsG: nil, fatG: nil), +) }

    var body: some View {
        NavigationStack {
            Form {
                ForEach($items) { $item in
                    Section {
                        card($item)
                        if items.count > 1 {
                            Button("Don't log this one", role: .destructive) {
                                let id = item.id
                                withAnimation { items.removeAll { $0.id == id } }
                            }
                            .font(DS.Typo.caption)
                        }
                    }
                    .listRowBackground(DS.Palette.surface)
                }

                if !questions.isEmpty {
                    Section {
                        ForEach(questions, id: \.self) { q in
                            Label(q, systemImage: "questionmark.circle").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                    } header: { Text("Not logged") } footer: { Text("Add the brand or size and estimate again, or log it with numbers from the label.") }
                    .listRowBackground(DS.Palette.surface)
                }

                if let saveError {
                    Section { Text(saveError).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }
                        .listRowBackground(DS.Palette.surface)
                }

                Section {
                    Button(logTitle) { log() }
                        .buttonStyle(.dsPrimary(DSArea.nutrition.color))
                        .dsLoading(saving)
                        .disabled(saving || items.isEmpty || total.calories == nil)
                } footer: {
                    Text(total.line.isEmpty ? "" : "Total: " + total.line)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle(attachTo == nil ? "Check the estimate" : "Add estimate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(saving)
    }

    private var logTitle: String {
        let kcal = total.calories.map { " ~\(FoodFormat.whole($0)) kcal" } ?? ""
        return (attachTo == nil ? "Log" : "Save") + kcal
    }

    @ViewBuilder private func card(_ item: Binding<FoodReviewItem>) -> some View {
        let v = item.wrappedValue
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            TextField("Food", text: item.name).font(DS.Typo.bodyEmphasis)
            Text(v.servingText).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            FoodEstimateBadges(source: v.base.shortSource, confidence: v.base.confidence, estimated: v.isEstimate)
            if let a = v.base.assumption {
                Text(a.capitalizedFirst).font(DS.Typo.caption).foregroundStyle(DS.Palette.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, DS.Space.xxs)

        HStack(spacing: DS.Space.s) {
            ForEach(FoodReviewItem.quickMultipliers, id: \.self) { m in
                Button(m == 0.5 ? "½×" : FoodFormat.multiplier(m)) {
                    DS.Haptics.selection()
                    item.wrappedValue.setMultiplier(m)
                    clearTyped(v.id)
                }
                .buttonStyle(.dsSecondary(v.multiplier == m ? DSArea.nutrition.color : DS.Palette.secondary, size: .small))
                .accessibilityAddTraits(v.multiplier == m ? .isSelected : [])
                .accessibilityLabel(m == 0.5 ? "Half portion" : "\(FoodFormat.multiplier(m)) portion")
            }
            Spacer()
            Stepper(FoodFormat.multiplier(v.multiplier), value: Binding(get: { item.wrappedValue.multiplier }, set: { m in
                item.wrappedValue.setMultiplier(m)
                clearTyped(v.id)
            }), in: FoodReviewItem.multiplierRange, step: 0.5)
            .labelsHidden()
            .accessibilityLabel("Portion, \(FoodFormat.multiplier(v.multiplier))")
        }

        field(item, .calories, label: "Calories", unit: "kcal", value: v.values.calories)
        field(item, .protein, label: "Protein", unit: "g", value: v.values.proteinG)
        field(item, .carbs, label: "Carbs", unit: "g", value: v.values.carbsG)
        field(item, .fat, label: "Fat", unit: "g", value: v.values.fatG)
    }

    private func key(_ id: UUID, _ f: FoodReviewItem.Field) -> String { id.uuidString + f.rawValue }

    private func clearTyped(_ id: UUID) {
        for f in FoodReviewItem.Field.allCases { typed[key(id, f)] = nil }
    }

    private func field(_ item: Binding<FoodReviewItem>, _ f: FoodReviewItem.Field, label: String, unit: String, value: Double?) -> some View {
        let k = key(item.wrappedValue.id, f)
        let shown = value.map { f == .calories ? String(Int($0.rounded())) : FoodFormat.grams($0) } ?? ""
        return HStack {
            Text(label)
            Spacer()
            TextField(label, text: Binding(get: { typed[k] ?? shown }, set: { s in
                typed[k] = s
                let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
                if t.isEmpty { item.wrappedValue.set(f, nil) } else if let d = Double(t) { item.wrappedValue.set(f, d) }
            }), prompt: Text.dsPrompt("0"))
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(maxWidth: 100)
            Text(unit).foregroundStyle(DS.Palette.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func log() {
        guard !saving else { return }
        saving = true
        saveError = nil
        Task {
            defer { saving = false }
            let fresh = store.area(area.id) ?? area
            if let entry = attachTo {
                guard let out = FoodEntryEdit.attach(entry, items: items) else { saveError = "Add calories to log it."; return }
                let ok = await store.updateFoodEntry(entry, in: fresh, note: entry.name, data: out.data, changes: out.metrics)
                if ok {
                    DS.Haptics.success()
                    UIAccessibility.post(notification: .announcement, argument: "Added the estimate to \(entry.name)")
                    dismiss()
                } else {
                    DS.Haptics.warning()
                    saveError = store.lastError ?? "Couldn't save. Try again."
                }
                return
            }
            // Stable ids across retries, so a food that saved isn't written twice.
            let plans: [FoodLogWrite.Plan] = items.compactMap { item in
                let id = planIds[item.id] ?? UUID()
                planIds[item.id] = id
                return FoodLogWrite.plan(item, id: id, slot: meal, group: group)
            }
            let out = await store.logFoods(plans, in: fresh, skip: written)
            written.formUnion(out.written)
            if out.ok {
                DS.Haptics.success()
                let title = FoodUndo.title(plans)
                UIAccessibility.post(notification: .announcement, argument: title)
                onLogged(title, Array(written))
                dismiss()
            } else {
                DS.Haptics.warning()
                saveError = store.lastError ?? "Couldn't log that. Try again."
            }
        }
    }
}

/// "est." · source · confidence, one quiet line.
struct FoodEstimateBadges: View {
    let source: String?
    let confidence: FoodConfidence?
    let estimated: Bool

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            if estimated {
                Text("est.")
                    .font(DS.Typo.micro)
                    .padding(.horizontal, DS.Space.xs)
                    .padding(.vertical, DS.Space.xxs)
                    .background(DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.badge, style: .continuous))
            }
            let parts = [source, confidence.map(\.label)].compactMap { $0 }
            if !parts.isEmpty {
                Text(parts.joined(separator: " · "))
                    .font(DS.Typo.caption)
                    .foregroundStyle(confidence == .low ? DS.Palette.warning : DS.Palette.secondary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([estimated ? "Estimate" : nil, source, confidence?.label].compactMap { $0 }.joined(separator: ", "))
    }
}

// MARK: - Day view

/// Today's food grouped by meal, with edit, delete (asks), log again, and "Add estimate" for foods without calories.
struct FoodDaySections: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(CloudSync.self) private var cloud
    let area: Area
    let accent: Color

    @State private var deleting: FoodDayEntry?
    @State private var editing: FoodDayEntry?
    @State private var estimatingId: UUID?
    @State private var review: FoodReviewRequest?
    @State private var problem: String?

    var body: some View {
        let entries = FoodDay.entries(logs: store.logs(in: area), metrics: store.metrics(in: area), day: Date())
        let other = FoodDay.unlabeledCalories(entries: entries, metrics: store.metrics(in: area), day: Date())
        let groups = FoodDay.groups(entries)
        ForEach(groups) { g in
            Section {
                ForEach(g.entries) { e in row(e) }
            } header: {
                HStack {
                    Text(g.slot.title)
                    Spacer()
                    if let c = g.total.calories { Text("\(FoodFormat.whole(c)) kcal").monospacedDigit() }
                }
                .accessibilityElement(children: .combine)
                // Sheets on one view: on the Section they'd attach to every row.
                .background {
                    if g.id == groups.first?.id {
                        Color.clear
                            .sheet(item: $editing) { FoodEntryEditSheet(area: area, entry: $0) }
                            .sheet(item: $review) { FoodReviewSheet(area: area, request: $0) { _, _ in } }
                    }
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
        if other > 0 || problem != nil {
            Section {
                if other > 0 {
                    Text("Also logged today without a food: \(FoodFormat.whole(other)) kcal")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                if let problem {
                    Text(problem).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical).fixedSize(horizontal: false, vertical: true)
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    private func row(_ e: FoodDayEntry) -> some View {
        let detail = [e.serving, e.values.line.isEmpty ? nil : e.values.line].compactMap { $0 }.joined(separator: " · ")
        return HStack(alignment: .center, spacing: DS.Space.s) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(e.name).font(DS.Typo.body).lineLimit(2)
                if !detail.isEmpty {
                    Text(detail).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).lineLimit(2)
                }
                if e.estimated { FoodEstimateBadges(source: e.sourceName, confidence: nil, estimated: true) }
            }
            Spacer(minLength: DS.Space.s)
            if e.missingCalories {
                Button("Add estimate") { addEstimate(e) }
                    .buttonStyle(.dsSecondary(accent, size: .small))
                    .dsLoading(estimatingId == e.id)
                    .disabled(estimatingId != nil)
                    .fixedSize()
                    .accessibilityLabel("Add a calorie estimate for \(e.name)")
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = e }
        }
        .swipeActions(edge: .leading) {
            Button("Edit", systemImage: "pencil") { editing = e }.tint(accent)
        }
        .contextMenu {
            if !e.missingCalories { Button("Log again", systemImage: "arrow.counterclockwise") { logAgain(e) } }
            Button("Edit", systemImage: "pencil") { editing = e }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = e }
        }
        .confirmationDialog("Delete this food?", isPresented: Binding(get: { deleting?.id == e.id }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete \(e.name)", role: .destructive) { delete(e) }
        } message: {
            Text(e.values.calories.map { "Its \(FoodFormat.whole($0)) kcal come off today's total." } ?? "It comes off today's list.")
        }
    }

    private func delete(_ e: FoodDayEntry) {
        deleting = nil
        Task {
            if await store.deleteFoodEntry(logId: e.id, metricIds: Array(e.metricIds.values)) {
                DS.Haptics.tap()
                UIAccessibility.post(notification: .announcement, argument: "Deleted \(e.name)")
            } else {
                DS.Haptics.warning()
                problem = store.lastError ?? "Couldn't delete. Try again."
            }
        }
    }

    private func logAgain(_ e: FoodDayEntry) {
        Task {
            let out = await store.logFoods([FoodLogWrite.again(e)], in: store.area(area.id) ?? area)
            if out.ok {
                DS.Haptics.success()
                UIAccessibility.post(notification: .announcement, argument: "Logged \(e.name) again")
            } else {
                DS.Haptics.warning()
                problem = store.lastError ?? "Couldn't log that. Try again."
            }
        }
    }

    private func addEstimate(_ e: FoodDayEntry) {
        guard estimatingId == nil else { return }
        estimatingId = e.id
        problem = nil
        Task {
            defer { estimatingId = nil }
            do {
                let r = try await FoodEstimator.estimate(e.name, supabase: cloud.supabase, claudeKey: model.claudeKey, model: model.aiModel)
                guard !r.items.isEmpty else {
                    problem = r.questions.first ?? "Couldn't estimate \(e.name). Edit it to add the label's numbers."
                    return
                }
                review = FoodReviewRequest(items: r.items.map(FoodReviewItem.init), questions: r.questions, meal: nil, attachTo: e)
            } catch {
                problem = FoodEstimator.friendly(error)
            }
        }
    }
}

/// Edit a logged food's name and numbers. Calories and protein change the day's rings.
struct FoodEntryEditSheet: View {
    @Environment(LifeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let area: Area
    let entry: FoodDayEntry

    @State private var name = ""
    @State private var calories = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var saving = false
    @State private var saveError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Food", text: $name)
                    if let s = entry.serving { Text(s).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
                }
                .listRowBackground(DS.Palette.surface)
                Section {
                    numberRow("Calories", "kcal", $calories)
                    numberRow("Protein", "g", $protein)
                    numberRow("Carbs", "g", $carbs)
                    numberRow("Fat", "g", $fat)
                    HStack {
                        Text("Portion")
                        Spacer()
                        Button("½×") { scale(0.5) }.buttonStyle(.dsSecondary(DSArea.nutrition.color, size: .small)).accessibilityLabel("Half")
                        Button("2×") { scale(2) }.buttonStyle(.dsSecondary(DSArea.nutrition.color, size: .small)).accessibilityLabel("Double")
                    }
                } footer: { Text("Leave a number empty if you don't know it.") }
                .listRowBackground(DS.Palette.surface)
                if let saveError {
                    Section { Text(saveError).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Edit food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(saving || invalid) }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium, .large])
    }

    private func numberRow(_ label: String, _ unit: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label, text: text, prompt: Text.dsPrompt("—"))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().frame(maxWidth: 110)
            Text(unit).foregroundStyle(DS.Palette.secondary)
        }
    }

    private func load() {
        name = entry.name
        calories = entry.values.calories.map { String(Int($0.rounded())) } ?? ""
        protein = entry.values.proteinG.map(FoodFormat.grams) ?? ""
        carbs = entry.values.carbsG.map(FoodFormat.grams) ?? ""
        fat = entry.values.fatG.map(FoodFormat.grams) ?? ""
    }

    private func parse(_ s: String, max: Double) -> Double?? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if t.isEmpty { return .some(nil) }
        guard let v = Double(t), v.isFinite, v >= 0, v <= max else { return nil }
        return .some(v)
    }

    private var parsed: FoodNutrients? {
        guard let c = parse(calories, max: 10_000), let p = parse(protein, max: 500), let cb = parse(carbs, max: 1_500), let f = parse(fat, max: 700) else { return nil }
        var v = entry.values
        v.calories = c
        v.proteinG = p
        v.carbsG = cb
        v.fatG = f
        return v
    }

    private var invalid: Bool { parsed == nil || name.trimmingCharacters(in: .whitespaces).isEmpty }

    private func scale(_ f: Double) {
        DS.Haptics.selection()
        func s(_ t: String, whole: Bool) -> String {
            guard let v = Double(t.replacingOccurrences(of: ",", with: ".")) else { return t }
            return whole ? String(Int((v * f).rounded())) : FoodFormat.grams((v * f * 10).rounded() / 10)
        }
        calories = s(calories, whole: true)
        protein = s(protein, whole: false)
        carbs = s(carbs, whole: false)
        fat = s(fat, whole: false)
    }

    private func save() {
        guard let values = parsed, !saving else { return }
        saving = true
        saveError = nil
        let edit = FoodEntryEdit.plan(entry, name: name, values: values)
        Task {
            let ok = await store.updateFoodEntry(entry, in: store.area(area.id) ?? area, note: edit.note, data: edit.data, changes: edit.metrics)
            saving = false
            if ok { DS.Haptics.success(); dismiss() } else {
                DS.Haptics.warning()
                saveError = store.lastError ?? "Couldn't save. Try again."
            }
        }
    }
}
