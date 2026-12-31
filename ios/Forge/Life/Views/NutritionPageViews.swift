import SwiftUI

/// The Nutrition area as one scrolling page: water, protein and calories against goals (editable),
/// "Log food" (type or say it, estimated, reviewed), today's food by meal, quick water, recent meals with one-tap repeat, and supplements when there are any.
/// Sections with nothing in them are left out.
struct NutritionPageSections: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    let area: Area
    let accent: Color
    @State private var showGoals = false
    @State private var showLog = false
    /// Meals being re-logged, so a double tap can't log one twice before the store reloads.
    @State private var repeating: Set<UUID> = []
    @State private var pendingSupplements: Set<String> = []
    /// The water tap that can still be undone (only that entry, for a few seconds).
    @State private var waterUndo: WaterUndo?
    @State private var waterError: String?
    /// A Repeat that failed says so under the meals (it used to show only on Home).
    @State private var mealError: String?

    private var imperial: Bool { model.useLbs }

    var body: some View {
        let targets = Nutrition.targets(config: area.config, metrics: store.metrics(in: area))
        Section {
            HStack(alignment: .top) {
                ForEach(targets) { t in targetColumn(t) }
            }
            .padding(.vertical, DS.Space.s)
            Button("Log a meal", systemImage: "fork.knife") { showLog = true }
                // Sheets on one row: a sheet on the Section is attached to every row of it.
                .sheet(isPresented: $showLog) { NutritionLogSheet(area: area) }
                .sheet(isPresented: $showGoals) { NutritionGoalsSheet(area: area) }
            NutritionSnapButton(area: area, accent: accent)
        } header: {
            SectionHeader(title: "Today", actionTitle: "Edit goals", action: { showGoals = true }, prominent: true)
        }
        .listRowBackground(DS.Palette.surface)

        // Type or say what you ate → estimate → review → log; then today's food by meal.
        FoodComposerSection(area: area, accent: accent)
        FoodDaySections(area: area, accent: accent)

        Section {
            // Side by side; stacked at large text sizes so "+24 fl oz" never truncates.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.s) { waterButtons }
                VStack(spacing: DS.Space.s) { waterButtons }
            }
            if let undo = waterUndo {
                HStack {
                    Text("Added \(WaterAmount.text(ml: undo.ml, imperial: imperial))").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    Spacer()
                    Button("Undo") { undoWater(undo) }.font(DS.Typo.caption.weight(.semibold))
                        .accessibilityLabel("Undo adding \(WaterAmount.text(ml: undo.ml, imperial: imperial)) water")
                }
                .transition(.opacity)
                .task(id: undo.metricId) {
                    // Closes by itself; a newer tap replaces it (and restarts this).
                    try? await Task.sleep(nanoseconds: UInt64(WaterUndo.window * 1_000_000_000))
                    if waterUndo?.metricId == undo.metricId { withAnimation { waterUndo = nil } }
                }
            }
            if let waterError {
                Text(waterError).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical).fixedSize(horizontal: false, vertical: true)
            }
        } header: { SectionHeader(title: "Water") }
        .listRowBackground(DS.Palette.surface)

        let meals = RecentMeals.recent(logs: store.logs(in: area), metrics: store.metrics(in: area))
        if !meals.isEmpty {
            Section {
                ForEach(meals) { meal in mealRow(meal) }
                if let mealError {
                    Text(mealError).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical).fixedSize(horizontal: false, vertical: true)
                }
            } header: { SectionHeader(title: "Recent meals") } footer: {
                Text("Repeat logs the meal again now, with the protein and calories it had.")
            }
            .listRowBackground(DS.Palette.surface)
        }

        let supplements = Nutrition.supplements(config: area.config)
        if !supplements.isEmpty {
            let taken = Nutrition.takenToday(store.logs(in: area))
            Section {
                ForEach(supplements, id: \.self) { s in
                    let done = taken.contains(s) || pendingSupplements.contains(s)
                    Button {
                        guard !done else { return }
                        DS.Haptics.success()
                        pendingSupplements.insert(s)
                        Task {
                            await store.addLog(to: area, note: s, data: .object(["supplement": .string(s)]))
                            pendingSupplements.remove(s)
                        }
                    } label: {
                        ListRow(title: s, symbol: done ? "checkmark.circle.fill" : "circle", accent: done ? accent : DS.Palette.secondary)
                    }
                    .buttonStyle(.plain)
                }
            } header: { SectionHeader(title: "Supplements") }
            .listRowBackground(DS.Palette.surface)
        }
    }

    @ViewBuilder private var waterButtons: some View {
        ForEach(WaterAmount.quickAmounts(imperial: imperial), id: \.label) { q in
            Button(q.label) { addWater(q.ml) }
            .buttonStyle(.dsSecondary(accent, size: .small))
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Add " + String(q.label.dropFirst()) + " water")
        }
    }

    /// One tap, one entry. A failure says so here (it used to show only on Home).
    private func addWater(_ ml: Double) {
        DS.Haptics.tap()
        waterError = nil
        Task {
            if let id = await store.addWaterEntry(to: area, ml: ml) {
                withAnimation { waterUndo = WaterUndo(metricId: id, ml: ml, at: Date()) }
                UIAccessibility.post(notification: .announcement, argument: "Added \(WaterAmount.text(ml: ml, imperial: imperial)) water")
            } else {
                DS.Haptics.warning()
                waterError = store.lastError ?? "Couldn't add water. Try again."
            }
        }
    }

    /// Removes only the entry that tap wrote, and only while the undo is still open.
    private func undoWater(_ undo: WaterUndo) {
        guard undo.isOpen() else { withAnimation { waterUndo = nil }; return }
        withAnimation { waterUndo = nil }
        Task {
            if await store.undoQuickMetric(undo.metricId) { DS.Haptics.tap() } else {
                DS.Haptics.warning()
                waterError = store.lastError ?? "Couldn't undo. Try again."
            }
        }
    }

    private func targetColumn(_ t: Nutrition.Target) -> some View {
        let p = NutritionGoals.progress(today: t.today, goal: t.goal)
        let isWater = t.metric == "water_ml"
        let value = isWater ? WaterAmount.number(ml: t.today, imperial: imperial) : Summaries.number(t.today)
        let goal = isWater ? WaterAmount.text(ml: t.goal, imperial: imperial) : "\(Summaries.number(t.goal)) \(t.unit)"
        // "62 g to go" / "Goal met" / "180 kcal over": the number that matters at a glance.
        let left = NutritionLeft.line(metric: t.metric, today: t.today, goal: t.goal) { amount in
            isWater ? WaterAmount.text(ml: amount, imperial: imperial) : "\(Summaries.number(amount)) \(t.unit)"
        }
        return VStack(spacing: DS.Space.xs) {
            ZStack {
                ProgressRing(progress: p.fraction, accent: p.isMet ? DS.Palette.positive : accent, lineWidth: 6, size: 56)
                if p.isMet {
                    Image(systemName: "checkmark").font(DS.Typo.caption.weight(.bold)).foregroundStyle(DS.Palette.positive)
                }
            }
            Text(value).font(DS.Typo.bodyEmphasis).monospacedDigit().contentTransition(.numericText())
            Text(t.label).font(DS.Typo.caption)
            Text("of \(goal)").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).lineLimit(1).minimumScaleFactor(0.8)
            if let left {
                Text(left).font(DS.Typo.caption.weight(.semibold))
                    .foregroundStyle(p.isMet && t.metric != "calories" ? DS.Palette.positive : DS.Palette.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(t.label): \(value) of \(goal)" + (left.map { ", \($0)" } ?? ""))
    }

    private func mealRow(_ meal: RecentMeals.Meal) -> some View {
        let busy = repeating.contains(meal.id)
        let when = Summaries.relative(meal.loggedAt, now: Date()).capitalizedFirst
        return ListRow(title: meal.note, subtitle: [meal.detail, when].compactMap { $0 }.joined(separator: " · "), symbol: "fork.knife") {
            Button("Repeat") { repeatMeal(meal) }
                .buttonStyle(.dsSecondary(accent, size: .small))
                .dsLoading(busy)
                .fixedSize()
                .accessibilityLabel("Repeat \(meal.note)")
        }
    }

    /// Writes the meal's metrics and a new meal log. Stops at the first failure (the error shows on Home).
    private func repeatMeal(_ meal: RecentMeals.Meal) {
        guard !repeating.contains(meal.id) else { return }
        repeating.insert(meal.id)
        let plan = RecentMeals.repeatEntries(meal)
        Task {
            var ok = true
            for e in plan.metrics where ok {
                ok = await store.addMetricChecked(to: area, name: e.name, value: e.value, unit: e.unit)
            }
            if ok { ok = await store.addLog(to: area, note: plan.note, data: plan.data) }
            if ok {
                DS.Haptics.success()
                mealError = nil
                UIAccessibility.post(notification: .announcement, argument: "Logged \(meal.note) again")
            } else {
                DS.Haptics.warning()
                mealError = store.lastError ?? "Couldn't log that meal. Try again."
            }
            repeating.remove(meal.id)
        }
    }
}

/// Daily goals for water (in the user's unit), protein and calories. Saved to the area's `config.targets`.
struct NutritionGoalsSheet: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let area: Area
    @State private var water = ""
    @State private var protein = ""
    @State private var calories = ""
    @State private var saving = false

    private var imperial: Bool { model.useLbs }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("Water", unit: WaterAmount.unit(imperial: imperial), text: $water)
                    field("Protein", unit: "g", text: $protein)
                    field("Calories", unit: "kcal", text: $calories)
                } footer: { Text("Daily goals. Leave a field as it is to keep that goal.") }
                .listRowBackground(DS.Palette.surface)
                if attempted, !saving, let e = store.lastError {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Nutrition goals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(saving || invalid) }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium])
    }

    @State private var attempted = false

    private func field(_ label: String, unit: String, text: Binding<String>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label, text: text, prompt: Text.dsPrompt("Goal"))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 120)
            Text(unit).foregroundStyle(DS.Palette.secondary)
        }
    }

    /// Current goals in the user's units.
    private func load() {
        let targets = Nutrition.targets(config: area.config, metrics: [])
        for t in targets {
            switch t.metric {
            case "water_ml": water = WaterAmount.number(ml: t.goal, imperial: imperial).replacingOccurrences(of: ",", with: "")
            case "protein_g": protein = Summaries.number(t.goal).replacingOccurrences(of: ",", with: "")
            case "calories": calories = Summaries.number(t.goal).replacingOccurrences(of: ",", with: "")
            default: break
            }
        }
    }

    private var parsed: [String: Double]? {
        let waterTyped = NutritionGoals.parseGoal(water, metric: imperial ? "water_floz" : "water_ml")
        guard let w = waterTyped.map({ WaterAmount.goalMl($0, imperial: imperial) }), w <= (NutritionGoals.limits["water_ml"] ?? .infinity),
              let p = NutritionGoals.parseGoal(protein, metric: "protein_g"),
              let c = NutritionGoals.parseGoal(calories, metric: "calories") else { return nil }
        return ["water_ml": w, "protein_g": p, "calories": c]
    }

    private var invalid: Bool { parsed == nil }

    private func save() {
        guard let goals = parsed, !saving else { return }
        saving = true
        attempted = true
        Task {
            let fresh = store.area(area.id) ?? area   // latest config, so supplements set elsewhere aren't lost
            await store.updateArea(fresh, ["config": NutritionGoals.config(fresh.config, setting: goals)])
            saving = false
            if store.lastError == nil { DS.Haptics.success(); dismiss() }
        }
    }
}

extension LifeStore {
    /// Adds one metric and says whether the WRITE worked. `addMetric` + `lastError == nil` can't tell:
    /// the reload after it may fail (offline a moment later) and set `lastError` although the value
    /// was saved, and a retry then logged the same protein twice.
    @discardableResult
    func addMetricChecked(to area: Area, name: String, value: Double, unit: String?) async -> Bool {
        let ok = await perform { try await $0.addMetric(areaId: area.id, name: name, value: value, unit: unit, data: .emptyObject) }
        await reload(["metrics"])
        if ok { lastError = nil }
        return ok
    }

    /// Adds one water entry (ml) and returns its id so the tap can be undone; nil on failure (`lastError` says why).
    func addWaterEntry(to area: Area, ml: Double) async -> UUID? {
        var created: UUID?
        let ok = await perform { created = try await $0.addMetric(areaId: area.id, name: "water_ml", value: ml, unit: "ml").id }
        await reload(["metrics"])
        return ok ? created : nil
    }

    /// Undo of a quick tap: deletes that one entry the user just added. Never used for anything older.
    func undoQuickMetric(_ id: UUID) async -> Bool {
        let ok = await perform { try await $0.delete("metrics", id: id) }
        await reload(["metrics"])
        return ok
    }
}
