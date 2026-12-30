import SwiftUI
import UIKit

/// Money overview inside the finance area: this month, budget rings, subscriptions, savings goals.
struct MoneySection: View {
    @Environment(LifeStore.self) private var store
    @Environment(MoneyStore.self) private var money
    let area: Area
    @State private var showExpense = false
    @State private var showSubscription = false
    @State private var showGoal = false
    @State private var addingTo: Item?
    @State private var deletingSubscription: Subscription?
    @State private var deletingGoal: Item?
    @State private var showBudget = false
    @State private var deletingExpense: RecentExpense?
    @State private var showAllExpenses = false

    private var currency: String { money.status?.currency ?? area.config["currency"]?.string ?? "USD" }
    private var accent: Color { DS.Palette.area(for: area) }

    var body: some View {
        monthSection
        recentSection
        incomeSection
        budgetsSection
        whereItWentSection
        subscriptionsSection
        savingsSection
    }

    private var categories: [String] {
        let fromBudgets = area.config["budgets"]?.object.keys.map { $0 } ?? []
        let used = money.status?.categories.map(\.category) ?? []
        return Array(Set(fromBudgets + used + ["food", "groceries", "transport", "fun", "home", "bills", "other"])).sorted()
    }

    /// This area's expenses as the Money page lists them.
    private var expenses: [RecentExpense] {
        store.metrics(in: area).filter { $0.name == "expense" }.map {
            RecentExpense(id: $0.id, amount: $0.value, category: $0.data["category"]?.string ?? "other",
                          note: $0.data["note"]?.string?.nilIfBlank, date: $0.recordedAt)
        }
    }

    @ViewBuilder
    private var monthSection: some View {
        let s = money.status
        Section {
            if s == nil, money.statusFailed {
                // Never a made-up $0: say it didn't load, with one way to retry.
                DSErrorState(title: "Couldn't load this month", message: "Spending and budgets show here once it loads.",
                             compact: true, retryTitle: "Retry") { await money.reload() }
            } else {
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    HStack(alignment: .top, spacing: DS.Space.sm) {
                        DSIconBadge(symbol: DSArea.money.symbol, color: accent)
                        Text("Spent this month").font(DS.Typo.headline)
                        Spacer(minLength: DS.Space.s)
                        if let s, let budget = s.monthlyBudget, s.spent > budget { DSChip(urgency: .urgent, text: "Over budget") }
                    }
                    DSNumber(value: Summaries.money(s?.spent ?? 0, currency))
                    if let s, let budget = s.monthlyBudget, budget > 0 {
                        DSProgressBar(progress: s.spent / budget, color: s.spent > budget ? DS.Palette.critical : accent,
                                      accessibilityText: "\(Summaries.money(s.spent, currency)) of \(Summaries.money(budget, currency))")
                        Text("of \(Summaries.money(budget, currency)) · " + SiriSpeech.count(s.daysLeft ?? 0, "day") + " left")
                            .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                    }
                    // Month-to-date pace and what's left per day, from the numbers above (never guessed).
                    if let s, let pace = MoneyInsights.paceLine(spent: s.spent, budget: s.monthlyBudget, daysLeft: s.daysLeft, now: Date(),
                                                                money: { Summaries.money($0, currency) }) {
                        let hot = MoneyInsights.onPaceToOverspend(spent: s.spent, budget: s.monthlyBudget, now: Date())
                        Text(pace)
                            .font(DS.Typo.caption).monospacedDigit()
                            .foregroundStyle(hot ? DS.Palette.warning : DS.Palette.secondary)
                            .dsLineLimit(2)
                            .accessibilityLabel(hot ? pace + ". On pace to go over budget." : pace)
                    }
                    if let waiting = MoneyOffline.waitingLine(money.queuedExpenses) {
                        Label(waiting, systemImage: "icloud.and.arrow.up")
                            .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                    }
                }
                .padding(.vertical, DS.Space.xs)
                .dsSkeleton(s == nil && !store.hasLoaded)   // placeholder blocks until the first load, not a $0
            }
            Button("Add expense", systemImage: "plus") { showExpense = true }
                .buttonStyle(.dsPrimary(accent))
                .listRowSeparator(.hidden)
                // Each sheet hangs off the row that opens it: on a Section it would attach to every row.
                .sheet(isPresented: $showExpense) {
                    ExpenseSheet(categories: categories, again: RecentExpenses.again(expenses, now: Date()))
                }
                // The Recent rows' delete question hangs here: on a Section it would attach to every row.
                .confirmationDialog("Delete this expense?", isPresented: Binding(get: { deletingExpense != nil }, set: { if !$0 { deletingExpense = nil } }),
                                titleVisibility: .visible, presenting: deletingExpense) { e in
                Button("Delete \(Summaries.money(e.amount, currency))", role: .destructive) {
                    deletingExpense = nil
                    Task {
                        await store.perform { try await $0.delete("metrics", id: e.id) }
                        await store.reload(["metrics"])
                        await money.reload()
                    }
                }
            } message: { e in Text("\(e.note ?? e.category.capitalizedFirst) on \(e.date.formatted(date: .abbreviated, time: .shortened)). This month's total updates.") }
            // Budgets used to be settable only by asking the assistant; now one quiet button opens an editor.
            let budgetTitle = BudgetPlan.buttonTitle(monthly: BudgetPlan.monthly(area.config), categories: BudgetPlan.categoryBudgets(area.config))
            Button(budgetTitle, systemImage: "chart.pie") { showBudget = true }
                .buttonStyle(.dsQuiet(accent, size: .small))
                .listRowSeparator(.hidden)
                .sheet(isPresented: $showBudget) { BudgetSheet(area: area, categories: categories, currency: currency) }
        }
        .listRowBackground(DS.Palette.surface)
    }

    /// The newest expenses this month: what was it, when. Swipe to delete (asks first), long-press to log it again.
    @ViewBuilder
    private var recentSection: some View {
        let all = expenses
        let total = RecentExpenses.countThisMonth(all, now: Date())
        let shown = RecentExpenses.thisMonth(all, now: Date(), limit: showAllExpenses ? 200 : 5)
        if !shown.isEmpty {
            Section {
                ForEach(shown) { e in
                    HStack(spacing: DS.Space.sm) {
                        DSIconBadge(symbol: ExpenseCategory.symbol(e.category), color: accent, size: .small)
                        ListRow(title: e.note ?? e.category.capitalizedFirst,
                                subtitle: (e.note == nil ? "" : e.category.capitalizedFirst + " · ") + RecentExpenses.dayLabel(e.date, now: Date())) {
                            RowValue(text: Summaries.money(e.amount, currency), color: DS.Palette.primary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) { DS.Haptics.warning(); deletingExpense = e }
                    }
                    .contextMenu {
                        Button("Log again", systemImage: "arrow.clockwise") {
                            Task {
                                if await money.addExpense(amount: e.amount, category: e.category, note: e.note) {
                                    await store.reload(["metrics"])
                                    DS.Haptics.success()
                                }
                            }
                        }
                        Button("Copy amount", systemImage: "doc.on.doc") { UIPasteboard.general.string = Summaries.money(e.amount, currency) }
                        Button("Delete", systemImage: "trash", role: .destructive) { deletingExpense = e }
                    }
                }
                if total > 5 {
                    Button(showAllExpenses ? "Show fewer" : "Show all \(total)") {
                        withAnimation(DS.Motion.quick) { showAllExpenses.toggle() }
                    }
                    .buttonStyle(.dsQuiet(accent, size: .small))
                }
            } header: { SectionHeader(title: "Recent") }
            .listRowBackground(DS.Palette.surface)
        }
    }

    /// Income this month (YMCA pay, Lawn Bros) and net = income − spent. Each line says where it comes from.
    @ViewBuilder
    private var incomeSection: some View {
        let spent = money.status?.spent ?? Summaries.monthTotal("expense", store.metrics(in: area), now: Date(), calendar: .current)
        let income = MoneyIncome.current(expenses: spent)
        if !income.isEmpty {
            Section {
                ForEach(income.lines) { line in
                    // Wraps (two lines, more at large sizes) and leads with the next paycheck, which a
                    // one-line subtitle used to cut off.
                    LBWrapRow(title: line.label, subtitle: [line.detail, line.source].compactMap { $0 }.joined(separator: " · "),
                              symbol: line.id == "ymca" ? "dollarsign.circle" : "leaf", accent: accent) {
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

    /// Where this month's money went: biggest categories first, one bar each (share of the month).
    @ViewBuilder
    private var whereItWentSection: some View {
        let slices = MoneyInsights.breakdown(money.status?.categories ?? [])
        if slices.count >= 2 {
            Section {
                ForEach(slices) { sl in
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(sl.category.capitalizedFirst).font(DS.Typo.body).dsLineLimit(1)
                            Spacer(minLength: DS.Space.s)
                            Text(Summaries.money(sl.spent, currency)).font(DS.Typo.body).monospacedDigit()
                        }
                        DSProgressBar(progress: sl.share, color: accent)
                    }
                    .padding(.vertical, DS.Space.xs)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(sl.category.capitalizedFirst): \(Summaries.money(sl.spent, currency)), \(Int((sl.share * 100).rounded())) percent of this month")
                }
            } header: { SectionHeader(title: "Where it went") }
            .listRowBackground(DS.Palette.surface)
        }
    }

    private func budgetRing(_ c: BudgetStatus.Category) -> some View {
        let budget = c.budget ?? 0
        let over = c.spent > budget
        let fraction = MoneyRing.fraction(spent: c.spent, budget: budget)
        return VStack(spacing: DS.Space.xs) {
            // Red only when a category is over budget (a problem); otherwise the Money gold.
            // The percent sits inside the ring so it reads at a glance without guessing the arc.
            DSRing(progress: fraction, color: over ? DS.Palette.critical : accent, size: 56,
                   accessibilityText: MoneyRing.percentText(spent: c.spent, budget: budget) + " of budget used") {
                Text(MoneyRing.percentText(spent: c.spent, budget: budget))
                    .font(DS.Typo.micro).monospacedDigit()
                    .foregroundStyle(over ? DS.Palette.critical : DS.Palette.primary)
                    .minimumScaleFactor(0.6).lineLimit(1)
            }
            Text(c.category.capitalizedFirst).font(DS.Typo.caption).dsLineLimit(2).multilineTextAlignment(.center)
            Text(over ? Summaries.money(c.spent - budget, currency) + " over" : Summaries.money(c.left ?? 0, currency) + " left")
                .font(DS.Typo.caption).monospacedDigit()
                .foregroundStyle(over ? DS.Palette.critical : DS.Palette.secondary)
                .dsLineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var subscriptionsSection: some View {
        Section {
            let soonIds = Set(MoneyInsights.renewingSoon(money.subscriptions, now: Date()).map(\.id))
            ForEach(money.subscriptions) { sub in
                let renews = sub.renewsOn.flatMap(LifeCoding.parse)
                // This week only (a renewal date already past no longer reads as "soon").
                let soon = soonIds.contains(sub.id)
                HStack(spacing: DS.Space.sm) {
                    DSIconBadge(symbol: "repeat", color: accent)
                    // Amount and renewal on the detail line; one chip only when it renews this week.
                    ListRow(title: sub.name,
                            subtitle: ([Summaries.money(sub.amount, sub.currency) + " / " + cycleLabel(sub.billingCycle)]
                                       + [renews.map { "Renews " + $0.formatted(date: .abbreviated, time: .omitted) }].compactMap { $0 })
                                .joined(separator: " · ")) {
                        if soon, let renews { DSChip(urgency: .attention, text: renews.formatted(.dateTime.month(.abbreviated).day())) }
                    }
                }
                .swipeActions(edge: .trailing) {
                    // Asks first, like deleting an item: a subscription's renewal reminder goes with it.
                    Button("Delete", systemImage: "trash", role: .destructive) { DS.Haptics.warning(); deletingSubscription = sub }
                }
                .contextMenu {
                    Button("Copy amount", systemImage: "doc.on.doc") { UIPasteboard.general.string = Summaries.money(sub.amount, sub.currency) }
                    Button("Delete", systemImage: "trash", role: .destructive) { deletingSubscription = sub }
                }
            }
            // One stable row, so its sheets stay attached when the empty state turns into a button.
            VStack(alignment: .leading, spacing: 0) {
                if money.subscriptions.isEmpty {
                    DSEmptyState(symbol: "repeat", title: "No subscriptions yet", message: "Get a reminder before each renewal.",
                                 color: accent, compact: true, actionTitle: "Add subscription") { showSubscription = true }
                        .padding(.vertical, DS.Space.xs)
                } else {
                    Button("Add subscription", systemImage: "plus") { showSubscription = true }
                        .buttonStyle(.dsQuiet(accent, size: .small))
                }
            }
            .sheet(isPresented: $showSubscription) { SubscriptionSheet() }
            .confirmationDialog("Delete this subscription?", isPresented: Binding(get: { deletingSubscription != nil }, set: { if !$0 { deletingSubscription = nil } }),
                                titleVisibility: .visible, presenting: deletingSubscription) { sub in
                Button("Delete \u{201C}\(sub.name)\u{201D}", role: .destructive) {
                    deletingSubscription = nil
                    Task { await money.delete(sub) }
                }
            } message: { _ in Text("Its renewal reminder is removed too.") }
        } header: {
            SectionHeader(title: money.subscriptions.isEmpty ? "Subscriptions" : "Subscriptions · \(Summaries.money(money.subscriptionsMonthly, currency)) a month")
        } footer: {
            let yearly = MoneyInsights.yearly(money.subscriptions, currency: currency)
            if yearly > 0 { Text("\(Summaries.money(yearly, currency)) a year in \(currency).") }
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
                        HStack(alignment: .firstTextBaseline) {
                            Text(g.title).font(DS.Typo.body).dsLineLimit(2)
                            Spacer(minLength: DS.Space.s)
                            if Savings.progress(g) >= 1 { DSChip("Reached", symbol: "checkmark", color: DS.Palette.positive) }
                        }
                        DSProgressBar(progress: Savings.progress(g), color: Savings.progress(g) >= 1 ? DS.Palette.positive : accent)
                        Text("\(Summaries.money(Savings.saved(g), currency)) of \(Summaries.money(Savings.target(g), currency))")
                            .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).monospacedDigit().dsLineLimit(1)
                    }
                    .padding(.vertical, DS.Space.xs)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Add savings")
                .swipeActions(edge: .leading) {
                    Button("Add", systemImage: "plus") { addingTo = g }.tint(DS.Palette.positive)
                }
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) { DS.Haptics.warning(); deletingGoal = g }
                }
            }
            // One stable row, so its sheets stay attached when the empty state turns into a button.
            VStack(alignment: .leading, spacing: 0) {
                if goals.isEmpty {
                    DSEmptyState(symbol: "banknote", title: "No savings goals yet", color: accent, compact: true,
                                 actionTitle: "New savings goal") { showGoal = true }
                        .padding(.vertical, DS.Space.xs)
                } else {
                    Button("New savings goal", systemImage: "plus") { showGoal = true }
                        .buttonStyle(.dsQuiet(accent, size: .small))
                }
            }
            .sheet(isPresented: $showGoal) { SavingsGoalSheet(area: area) }
            .sheet(item: $addingTo) { AddSavingsSheet(goal: $0, currency: currency) }
            .confirmationDialog("Delete this savings goal?", isPresented: Binding(get: { deletingGoal != nil }, set: { if !$0 { deletingGoal = nil } }),
                                titleVisibility: .visible, presenting: deletingGoal) { goal in
                Button("Delete \u{201C}\(goal.title)\u{201D}", role: .destructive) {
                    deletingGoal = nil
                    Task { await store.delete(goal) }
                }
            } message: { _ in Text("This can't be undone. The money you logged toward it stays in your history.") }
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
    /// Expenses logged often lately: one tap fills amount, category and note (Save still saves).
    var again: [ExpenseAgain] = []
    @State private var amount = ""
    /// Starts on the category used last time (most expenses repeat), so logging is amount → Save.
    @State private var category = UserDefaults.standard.string(forKey: "money.lastCategory") ?? "food"
    @State private var note = ""
    @State private var saving = false
    @FocusState private var amountFocused: Bool

    private var parsed: Double? { amount.positiveNumber }
    private var currency: String { money.status?.currency ?? "USD" }

    var body: some View {
        NavigationStack {
            Form {
                if !again.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: DS.Space.s) {
                                ForEach(again) { a in
                                    Button {
                                        amount = RecentExpenses.amountText(a.amount)
                                        category = a.category
                                        note = a.note ?? ""
                                        DS.Haptics.tap()
                                    } label: {
                                        Label("\(a.title) · \(Summaries.money(a.amount, currency))", systemImage: ExpenseCategory.symbol(a.category))
                                            .font(DS.Typo.caption).lineLimit(1)
                                    }
                                    .buttonStyle(.dsSecondary(size: .small))
                                    .accessibilityHint("Fills in this expense. Tap Save to log it.")
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: DS.Space.s, leading: DS.Space.m, bottom: DS.Space.s, trailing: DS.Space.m))
                    } header: { Text("Again") }
                    .listRowBackground(DS.Palette.surface)
                }
                Section {
                    TextField("Amount", text: $amount, prompt: Text.dsPrompt("Amount")).keyboardType(.decimalPad).font(DS.Typo.title)
                        .focused($amountFocused)
                    // Category as tappable chips (one tap instead of opening a menu); the menu still lists them all.
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DS.Space.s) {
                            ForEach(categories, id: \.self) { c in
                                Button {
                                    category = c
                                    DS.Haptics.tap()
                                } label: {
                                    Label(c.capitalizedFirst, systemImage: ExpenseCategory.symbol(c)).font(DS.Typo.caption).lineLimit(1)
                                }
                                .buttonStyle(c == category ? DSButtonStyle.dsPrimary(nil, size: .small) : DSButtonStyle.dsSecondary(nil, size: .small))
                                .accessibilityAddTraits(c == category ? .isSelected : [])
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: DS.Space.s, leading: DS.Space.m, bottom: DS.Space.s, trailing: DS.Space.m))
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
            .onAppear {
                money.lastError = nil
                if !categories.contains(category) { category = categories.contains("food") ? "food" : (categories.first ?? "other") }
                amountFocused = true   // keyboard up right away
            }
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
                            UserDefaults.standard.set(c, forKey: "money.lastCategory")
                            await store.reload(["metrics"])
                            DS.Haptics.success()
                            dismiss()
                        }
                    }
                    .disabled(parsed == nil || saving)
                }
            }
        }
        .presentationDetents(again.isEmpty ? [.medium, .large] : [.large])
    }
}

/// Monthly budget and per-category budgets, saved in the Money area's config (other settings kept).
private struct BudgetSheet: View {
    @Environment(LifeStore.self) private var store
    @Environment(MoneyStore.self) private var money
    @Environment(\.dismiss) private var dismiss
    let area: Area
    let categories: [String]
    let currency: String
    @State private var monthly = ""
    @State private var perCategory: [String: String] = [:]
    @State private var saving = false
    @State private var failed = false
    @State private var loaded = false

    /// The area as it is now (realtime may have changed it since the page drew).
    private var current: Area { store.areas.first { $0.id == area.id } ?? area }
    private var monthlyValue: Double? { monthly.positiveNumber }
    private var categoryValues: [String: Double] { perCategory.compactMapValues { $0.positiveNumber } }
    /// A typed amount that isn't a number blocks Save (blank is fine: no budget).
    private var invalid: Bool {
        (!monthly.trimmingCharacters(in: .whitespaces).isEmpty && monthlyValue == nil)
            || perCategory.values.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0.positiveNumber == nil }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Monthly budget", text: $monthly, prompt: Text.dsPrompt("Monthly budget")).keyboardType(.decimalPad)
                        .font(DS.Typo.title)
                } footer: { Text("Leave blank for no monthly budget. Home and the Budget widget show what's left.") }
                .listRowBackground(DS.Palette.surface)
                Section {
                    ForEach(categories, id: \.self) { c in
                        HStack(spacing: DS.Space.sm) {
                            Label(c.capitalizedFirst, systemImage: ExpenseCategory.symbol(c)).dsLineLimit(1)
                            Spacer(minLength: DS.Space.s)
                            TextField("None", text: Binding(get: { perCategory[c] ?? "" }, set: { perCategory[c] = $0 }),
                                      prompt: Text.dsPrompt("None"))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                                .frame(maxWidth: 120)
                                .accessibilityLabel("\(c.capitalizedFirst) budget")
                        }
                    }
                } header: { Text("By category") } footer: {
                    if let over = BudgetPlan.overAllocated(monthly: monthlyValue, categories: categoryValues) {
                        Text("Categories add up to \(Summaries.money(over, currency)) more than the monthly budget.")
                            .foregroundStyle(DS.Palette.warning)
                    } else {
                        Text("Each category with a budget gets a ring on the Money page.")
                    }
                }
                .listRowBackground(DS.Palette.surface)
                if failed, let e = store.lastError {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Budget")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                guard !loaded else { return }
                loaded = true
                let config = current.config
                monthly = BudgetPlan.monthly(config).map(RecentExpenses.amountText) ?? ""
                perCategory = BudgetPlan.categoryBudgets(config).mapValues(RecentExpenses.amountText)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard !saving, !invalid else { return }
                        var cats: [String: Double?] = [:]
                        for c in Set(categories).union(perCategory.keys) { cats[c] = perCategory[c]?.positiveNumber }
                        let config = BudgetPlan.config(current.config, monthly: monthlyValue, categories: cats)
                        let target = current
                        saving = true
                        Task {
                            await store.updateArea(target, ["config": config])
                            let ok = store.lastError == nil
                            saving = false
                            failed = !ok
                            guard ok else { return }   // stays open, nothing typed is lost
                            await money.reload()
                            DS.Haptics.success()
                            dismiss()
                        }
                    }
                    .disabled(saving || invalid)
                }
            }
        }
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

/// Budget ring numbers (pure).
enum MoneyRing {
    /// 0...1 of the ring; a category with spending and no budget amount reads as full.
    static func fraction(spent: Double, budget: Double) -> Double {
        guard budget > 0 else { return spent > 0 ? 1 : 0 }
        return min(1, max(0, spent / budget))
    }

    /// "45%", "120%", "—" without a budget.
    static func percentText(spent: Double, budget: Double) -> String {
        guard budget > 0, spent.isFinite else { return "—" }
        return "\(Int((max(0, spent) / budget * 100).rounded()))%"
    }
}
