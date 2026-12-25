import SwiftUI

/// The Nutrition area as one scrolling page: water, protein and calories against goals (editable),
/// quick water, recent meals with one-tap repeat, and supplements when there are any.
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

        Section {
            // Side by side; stacked at large text sizes so "+24 fl oz" never truncates.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.s) { waterButtons }
                VStack(spacing: DS.Space.s) { waterButtons }
            }
        } header: { SectionHeader(title: "Water") }
        .listRowBackground(DS.Palette.surface)

        let meals = RecentMeals.recent(logs: store.logs(in: area), metrics: store.metrics(in: area))
        if !meals.isEmpty {
            Section {
                ForEach(meals) { meal in mealRow(meal) }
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
            Button(q.label) {
                DS.Haptics.tap()
                Task { await store.addMetric(to: area, name: "water_ml", value: q.ml, unit: "ml") }
            }
            .buttonStyle(.dsSecondary(accent, size: .small))
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Add " + String(q.label.dropFirst()) + " water")
        }
    }

    private func targetColumn(_ t: Nutrition.Target) -> some View {
        let p = NutritionGoals.progress(today: t.today, goal: t.goal)
        let isWater = t.metric == "water_ml"
        let value = isWater ? WaterAmount.number(ml: t.today, imperial: imperial) : Summaries.number(t.today)
        let goal = isWater ? WaterAmount.text(ml: t.goal, imperial: imperial) : "\(Summaries.number(t.goal)) \(t.unit)"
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
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(t.label): \(value) of \(goal)" + (p.isMet ? ", goal met" : ""))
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
                await store.addMetric(to: area, name: e.name, value: e.value, unit: e.unit)
                ok = store.lastError == nil
            }
            if ok { ok = await store.addLog(to: area, note: plan.note, data: plan.data) }
            if ok { DS.Haptics.success() } else { DS.Haptics.warning() }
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
