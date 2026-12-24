import SwiftUI

/// Money overview inside the finance area: this month, budget rings, subscriptions, savings goals.
struct MoneySection: View {
    @Environment(LifeStore.self) private var store
    @Environment(MoneyStore.self) private var money
    let area: Area
    @State private var showExpense = false
    @State private var showSubscription = false
    @State private var showGoal = false
    @State private var addingTo: Item?

    private var currency: String { money.status?.currency ?? area.config["currency"]?.string ?? "USD" }
    private var accent: Color { DS.Palette.area(hex: area.color, kind: area.kind) }

    var body: some View {
        monthSection
        incomeSection
        budgetsSection
        subscriptionsSection
        savingsSection
    }

    private var categories: [String] {
        let fromBudgets = area.config["budgets"]?.object.keys.map { $0 } ?? []
        let used = money.status?.categories.map(\.category) ?? []
        return Array(Set(fromBudgets + used + ["food", "groceries", "transport", "fun", "home", "bills", "other"])).sorted()
    }

    @ViewBuilder
    private var monthSection: some View {
        let s = money.status
        Section {
            StatView(value: Summaries.money(s?.spent ?? 0, currency), label: "Spent this month",
                     secondary: s?.monthlyBudget.map { "of \(Summaries.money($0, currency)) · \(s?.daysLeft ?? 0) days left" })
            Button("Add expense") { showExpense = true }
                // Each sheet hangs off the row that opens it: on a Section it would attach to every row.
                .sheet(isPresented: $showExpense) { ExpenseSheet(categories: categories) }
        }
        .listRowBackground(DS.Palette.surface)
    }

    /// Income this month (YMCA pay, Lawn Bros) and net = income − spent. Each line says where it comes from.
    @ViewBuilder
    private var incomeSection: some View {
        let spent = money.status?.spent ?? Summaries.monthTotal("expense", store.metrics(in: area), now: Date(), calendar: .current)
        let income = MoneyIncome.current(expenses: spent)
        if !income.isEmpty {
            Section {
                ForEach(income.lines) { line in
                    ListRow(title: line.label, subtitle: [line.source, line.detail].compactMap { $0 }.joined(separator: "\n"), symbol: line.id == "ymca" ? "dollarsign.circle" : "leaf") {
                        RowValue(text: Summaries.money(line.amount, currency))
                    }
                }
                if let net = income.net {
                    ListRow(title: "Net this month", subtitle: "\(Summaries.money(income.income, currency)) in − \(Summaries.money(spent, currency)) spent") {
                        RowValue(text: Summaries.money(net, currency), color: net < 0 ? DS.Palette.critical : DS.Palette.primary)
                    }
                }
            } header: { SectionHeader(title: "Income this month") } footer: {
                Text("YMCA pay is gross, estimated from your Calendar shifts. Lawn Bros counts jobs marked completed.")
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    @ViewBuilder
    private var budgetsSection: some View {
        let budgeted = (money.status?.categories ?? []).filter { $0.budget != nil }
        if !budgeted.isEmpty {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))], spacing: DS.Space.m) {
                    ForEach(budgeted, id: \.self) { c in budgetRing(c) }
                }
                .padding(.vertical, DS.Space.s)
            } header: { SectionHeader(title: "Budgets") }
            .listRowBackground(DS.Palette.surface)
        }
    }

    private func budgetRing(_ c: BudgetStatus.Category) -> some View {
        let budget = c.budget ?? 0
        let over = c.spent > budget
        return VStack(spacing: DS.Space.xs) {
            ProgressRing(progress: budget > 0 ? c.spent / budget : 0, accent: over ? DS.Palette.critical : accent, lineWidth: 5, size: 48)
            Text(c.category.capitalizedFirst).font(DS.Typo.caption)
            Text(Summaries.money(c.left ?? 0, currency) + " left").font(DS.Typo.caption)
                .foregroundStyle(over ? DS.Palette.critical : DS.Palette.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var subscriptionsSection: some View {
        Section {
            ForEach(money.subscriptions) { sub in
                ListRow(title: sub.name, subtitle: sub.renewsOn.flatMap(LifeCoding.parse).map { "Renews " + $0.formatted(date: .abbreviated, time: .omitted) }) {
                    RowValue(text: Summaries.money(sub.amount, sub.currency) + " / " + cycleLabel(sub.billingCycle))
                }
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) { Task { await money.delete(sub) } }
                }
            }
            Button("Add subscription") { showSubscription = true }
                .sheet(isPresented: $showSubscription) { SubscriptionSheet() }
        } header: {
            SectionHeader(title: money.subscriptions.isEmpty ? "Subscriptions" : "Subscriptions · \(Summaries.money(money.subscriptionsMonthly, currency)) a month")
        }
        .listRowBackground(DS.Palette.surface)
    }

    @ViewBuilder
    private var savingsSection: some View {
        let goals = store.items(in: area).filter { Savings.isGoal($0) }
        Section {
            ForEach(goals) { g in
                Button { addingTo = g } label: {
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        HStack {
                            Text(g.title).font(DS.Typo.body)
                            Spacer()
                            Text("\(Summaries.money(Savings.saved(g), currency)) of \(Summaries.money(Savings.target(g), currency))")
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).monospacedDigit()
                        }
                        ProgressView(value: Savings.progress(g)).tint(accent)
                    }
                    .padding(.vertical, DS.Space.xs)
                }
                .buttonStyle(.plain)
            }
            Button("New savings goal") { showGoal = true }
                .sheet(isPresented: $showGoal) { SavingsGoalSheet(area: area) }
                .sheet(item: $addingTo) { AddSavingsSheet(goal: $0, currency: currency) }
        } header: { SectionHeader(title: "Savings") }
        .listRowBackground(DS.Palette.surface)
    }

    private func cycleLabel(_ c: String) -> String {
        switch c { case "weekly": return "wk"; case "quarterly": return "qtr"; case "yearly": return "yr"; default: return "mo" }
    }
}

private struct ExpenseSheet: View {
    @Environment(MoneyStore.self) private var money
    @Environment(LifeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let categories: [String]
    @State private var amount = ""
    @State private var category = "food"
    @State private var note = ""
    @State private var saving = false

    private var parsed: Double? { amount.positiveNumber }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Amount", text: $amount, prompt: Text.dsPrompt("Amount")).keyboardType(.decimalPad).font(DS.Typo.title)
                    Picker("Category", selection: $category) {
                        ForEach(categories, id: \.self) { c in Text(c.capitalizedFirst).tag(c) }
                    }
                    TextField("Note", text: $note, prompt: Text.dsPrompt("Note"))
                }
                .listRowBackground(DS.Palette.surface)
                if let e = money.lastError {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Expense")
            .onAppear { money.lastError = nil }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let v = parsed else { return }
                        let c = category, n = note
                        saving = true   // one tap, one expense
                        Task {
                            defer { saving = false }
                            guard await money.addExpense(amount: v, category: c, note: n) else { return }   // keep the sheet; error shows
                            await store.reload(["metrics"])
                            DS.Haptics.success()
                            dismiss()
                        }
                    }
                    .disabled(parsed == nil || saving)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct SubscriptionSheet: View {
    @Environment(MoneyStore.self) private var money
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var amount = ""
    @State private var cycle = "monthly"
    @State private var renews = Date()
    @State private var saving = false
    private let cycles: [String] = ["weekly", "monthly", "quarterly", "yearly"]

    private var parsed: Double? { amount.positiveNumber }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text.dsPrompt("Name"))
                    TextField("Amount", text: $amount, prompt: Text.dsPrompt("Amount")).keyboardType(.decimalPad)
                    Picker("Billed", selection: $cycle) {
                        ForEach(cycles, id: \.self) { c in Text(c.capitalizedFirst).tag(c) }
                    }
                    DatePicker("Next renewal", selection: $renews, displayedComponents: .date)
                } footer: { Text("You'll get a reminder 2 days before it renews.") }
                .listRowBackground(DS.Palette.surface)
                if let e = money.lastError {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Subscription")
            .onAppear { money.lastError = nil }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let v = parsed else { return }
                        let n = name.trimmingCharacters(in: .whitespacesAndNewlines), c = cycle, r = renews
                        guard !saving, !n.isEmpty else { return }
                        saving = true
                        Task { defer { saving = false }; if await money.saveSubscription(name: n, amount: v, cycle: c, renewsOn: r) { DS.Haptics.success(); dismiss() } }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || parsed == nil || saving)
                }
            }
        }
    }
}

private struct SavingsGoalSheet: View {
    @Environment(LifeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let area: Area
    @State private var title = ""
    @State private var target = ""
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What are you saving for?", text: $title, prompt: Text.dsPrompt("What are you saving for?"))
                    TextField("Target amount", text: $target, prompt: Text.dsPrompt("Target amount")).keyboardType(.decimalPad)
                }
                .listRowBackground(DS.Palette.surface)
                if failed, let e = store.lastError {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Savings goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let t = target.positiveNumber else { return }
                        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        saving = true   // one tap, one goal
                        Task {
                            await store.perform { repo in
                                let _: Item = try await repo.createItem(areaId: area.id, title: name, data: .object(["target_amount": .number(t), "saved_amount": .number(0)]))
                            }
                            let ok = store.lastError == nil
                            await store.reload(["items"])
                            saving = false
                            failed = !ok
                            if ok { DS.Haptics.success(); dismiss() }   // stays open on failure, so nothing typed is lost
                        }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || target.positiveNumber == nil || saving)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct AddSavingsSheet: View {
    @Environment(LifeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let goal: Item
    let currency: String
    @State private var amount = ""
    @State private var saving = false
    @State private var failed = false

    /// The goal as it is now: the sheet's copy goes stale if realtime or another device changes it while open.
    private var current: Item { store.items.first { $0.id == goal.id } ?? goal }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Amount to add (negative to withdraw)", text: $amount, prompt: Text.dsPrompt("Amount to add (negative to withdraw)")).keyboardType(.numbersAndPunctuation)
                } footer: {
                    Text("\(Summaries.money(Savings.saved(current), currency)) of \(Summaries.money(Savings.target(current), currency)) saved.")
                }
                .listRowBackground(DS.Palette.surface)
                if failed, let e = store.lastError {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle(goal.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard !saving, let v = amount.nonZeroNumber else { return }
                        let fields = Savings.adding(v, to: current)
                        saving = true   // one tap, one deposit
                        Task {
                            await store.perform { try await $0.updateItem(goal.id, fields) }
                            let ok = store.lastError == nil
                            await store.reload(["items"])
                            saving = false
                            failed = !ok
                            guard ok else { return }   // stays open on failure
                            if fields["status"] != nil { DS.Haptics.success() } else { DS.Haptics.tap() }
                            dismiss()
                        }
                    }
                    .disabled(amount.nonZeroNumber == nil || saving)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
