import SwiftUI

// Home's overview card, the Edit Home sheet and the "Everything in Forge" screen (what the app can do, in one place).

/// Up to five quiet lines: calendar, reminders, to-dos, gym, someone to reach out to. Each opens its detail.
struct OverviewCard: View {
    let lines: [Overview.Line]
    let open: (Overview.Target) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines) { line in
                Button { DS.Haptics.tap(); open(line.target) } label: {
                    ListRow(title: line.text, subtitle: line.detail, symbol: line.symbol,
                            accent: line.urgent ? DS.Palette.critical : DS.Palette.secondary) {
                        Image(systemName: "chevron.right").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                }
                .buttonStyle(PressableCardStyle())
            }
        }
        .padding(.vertical, -DS.Space.xs)
        .dsCard(padding: DS.Space.hero)   // Home's most important card
    }
}

/// Edit Home: which areas show as cards (pinned), in what order (drag), and bringing hidden ones back.
struct HomeEditor: View {
    @Environment(LifeStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.visibleAreas) { area in
                        Toggle(isOn: Binding(get: { area.pinned },
                                             set: { on in Task { await store.updateArea(area, ["pinned": .bool(on)]) } })) {
                            ListRow(title: area.name, symbol: area.symbol, accent: DS.Palette.area(hex: area.color, kind: area.kind))
                        }
                        .accessibilityLabel("Show \(area.name) on Home")
                    }
                    .onMove(perform: move)
                } header: { SectionHeader(title: "Cards") } footer: {
                    Text("Drag to reorder. Cards with nothing in them fold into one row on Home.")
                }
                .listRowBackground(DS.Palette.surface)

                let hidden = store.areas.filter { $0.hidden }
                if !hidden.isEmpty {
                    Section {
                        ForEach(hidden) { area in
                            Toggle(isOn: Binding(get: { false }, set: { on in
                                if on { Task { await store.updateArea(area, ["hidden": .bool(false)]) } }
                            })) {
                                ListRow(title: area.name, symbol: area.symbol)
                            }
                            .accessibilityLabel("Unhide \(area.name)")
                        }
                    } header: { SectionHeader(title: "Hidden") }
                    .listRowBackground(DS.Palette.surface)
                }
            }
            .environment(\.editMode, .constant(.active))   // drag handles always on; no delete here
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Edit Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    /// New order of the visible areas; hidden ones keep their place after them.
    private func move(from source: IndexSet, to destination: Int) {
        var list = store.visibleAreas
        list.move(fromOffsets: source, toOffset: destination)
        Task { await store.reorder(list + store.areas.filter { $0.hidden }) }
    }
}

/// Every feature with one line on what it does and how to use it. Toggles turn hidden features on.
struct EverythingView: View {
    @Environment(LifeStore.self) private var store

    private struct Entry: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let how: String
        var feature: Feature? = nil
    }

    private let core: [Entry] = [
        .init(id: "chat", symbol: "sparkles", title: "Ask the assistant", how: "Chat bar at the bottom of Home. \"Remind me Friday 9am to call mom\", \"spent 12 on lunch\", \"start tracking sleep\"."),
        .init(id: "areas", symbol: "square.grid.2x2", title: "Areas", how: "Each part of your life (gym, tasks, goals…). Long-press a card to unpin or hide it; ••• → Edit Home to reorder."),
        .init(id: "reminders", symbol: "bell", title: "Reminders", how: "Two-way sync with Apple Reminders. Today tab → Reminders."),
        .init(id: "gym", symbol: "figure.strengthtraining.traditional", title: "Gym (Hevy + Apple Health)", how: "Open the Gym card. Workouts, PRs, recovery and the original Forge screens."),
        .init(id: "search", symbol: "magnifyingglass", title: "Search everything", how: "Home → ••• → Search. \"When did I last deadlift?\""),
        .init(id: "claude", symbol: "link", title: "Use Forge from Claude", how: "Settings → Connect Claude. Then edit dates, tasks and reminders from any Claude chat."),
    ]

    private let features: [Entry] = [
        .init(id: "capture", symbol: "plus", title: "Quick capture", how: "The + on Home. Type or speak anything; the assistant files it.", feature: .capture),
        .init(id: "people", symbol: "person.2", title: "Friends and people", how: "Type a name, press return, say what you did. Shows who you haven't talked to in a while.", feature: .people),
        .init(id: "calendar", symbol: "calendar", title: "Calendar", how: "Today tab shows events, tasks and reminders on one timeline.", feature: .calendar),
        .init(id: "checkins", symbol: "sun.horizon", title: "Check-ins", how: "Morning and evening: mood, energy, top priority. Takes 10 seconds.", feature: .checkins),
        .init(id: "habits", symbol: "flame", title: "Habit streaks", how: "One tap to check off, from Home, widgets or the Watch.", feature: .habits),
        .init(id: "next", symbol: "arrow.forward.circle", title: "What should I do now?", how: "One suggestion from your calendar gaps, energy and what's due.", feature: .nextAction),
        .init(id: "focus", symbol: "timer", title: "Focus timer", how: "Times work for an area, with a Live Activity.", feature: .focus),
        .init(id: "goals", symbol: "flag", title: "Goals", how: "Goals with milestones; progress fills in as you finish them.", feature: .goals),
        .init(id: "review", symbol: "calendar.badge.checkmark", title: "Weekly review", how: "Sunday summary of wins, misses and streaks, with next week's focus.", feature: .weeklyReview),
        .init(id: "journal", symbol: "book", title: "Daily journal", how: "Written for you from the day's logs, workouts and check-ins.", feature: .journal),
        .init(id: "money", symbol: "creditcard", title: "Money", how: "\"Spent 12 on lunch\", budgets, subscriptions and savings goals.", feature: .money),
        .init(id: "nutrition", symbol: "drop", title: "Water, meals, supplements", how: "Quick log with daily targets.", feature: .nutrition),
        .init(id: "measurements", symbol: "ruler", title: "Body measurements", how: "Measurements and private progress photos.", feature: .measurements),
        .init(id: "insights", symbol: "chart.xyaxis.line", title: "Insights", how: "Patterns across areas, only with enough data.", feature: .insights),
        .init(id: "nudges", symbol: "hand.wave", title: "Nudges", how: "Gentle reminders like \"no weight logged in 5 days\". Respects quiet hours.", feature: .nudges),
        .init(id: "lists", symbol: "cart", title: "Shopping lists", how: "Lists you can share as text.", feature: .lists),
        .init(id: "documents", symbol: "doc", title: "Documents", how: "Where things are and when they expire.", feature: .documents),
        .init(id: "travel", symbol: "airplane", title: "Travel", how: "Trips with reusable packing lists.", feature: .travel),
    ]

    var body: some View {
        List {
            Section { ForEach(core) { row($0) } } header: { SectionHeader(title: "Always on") }
                .listRowBackground(DS.Palette.surface)
            Section { ForEach(features) { row($0) } } header: { SectionHeader(title: "Turn on what you want") } footer: {
                Text("Turned-on features show up in Home's ••• menu and the Today tab.")
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Everything in Forge")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func row(_ e: Entry) -> some View {
        if let f = e.feature {
            Toggle(isOn: Binding(get: { store.isEnabled(f) }, set: { on in Task { await store.setFeature(f, on) } })) {
                ListRow(title: e.title, subtitle: e.how, symbol: e.symbol)
            }
            .disabled(store.settings == nil)
        } else {
            ListRow(title: e.title, subtitle: e.how, symbol: e.symbol)
        }
    }
}

#Preview("Overview light") {
    OverviewCard(lines: [
        .init(id: "calendar", symbol: "calendar", text: "Dentist", detail: "4:00 PM · 1 more today", target: .calendar),
        .init(id: "reminders", symbol: "bell", text: "Call mom", detail: "Overdue", urgent: true, target: .reminders),
        .init(id: "gym", symbol: "figure.strengthtraining.traditional", text: "Gym day", detail: "Go hard today", target: .gym),
        .init(id: "friend", symbol: "person.2", text: "Reach out to Mia", detail: "45 days since you talked", target: .person(UUID())),
    ]) { _ in }
    .padding().dsScreen().preferredColorScheme(.light)
}

#Preview("Overview dark") {
    OverviewCard(lines: [
        .init(id: "calendar", symbol: "calendar", text: "Nothing else on your calendar", detail: "Free the rest of today", target: .calendar),
        .init(id: "todo", symbol: "checklist", text: "Ship report", detail: "Due tomorrow", target: .item(UUID())),
    ]) { _ in }
    .padding().dsScreen().preferredColorScheme(.dark)
}
