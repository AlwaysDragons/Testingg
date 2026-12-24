import SwiftUI

/// Morning / evening check-in: mood, energy, one line. Every field is optional; any one saves.
struct CheckinSheet: View {
    @Environment(EverydayStore.self) private var everyday
    /// Optional: when present, the morning check-in offers today's overdue and due items as the top priority.
    @Environment(LifeStore.self) private var store: LifeStore?
    @Environment(\.dismiss) private var dismiss
    @State private var type: String
    @State private var mood: Int?
    @State private var energy: Int?
    @State private var line = ""
    @State private var saving = false

    init(type: String? = nil) {
        _type = State(initialValue: type ?? EverydayStore.currentType())
    }

    private static let moodWords = ["Very low", "Low", "Okay", "Good", "Great"]
    private static let energyWords = ["Drained", "Tired", "Steady", "Good", "Energized"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    scale("Mood", value: $mood, symbols: ["cloud.rain", "cloud", "cloud.sun", "sun.min", "sun.max"], words: Self.moodWords)
                    scale("Energy", value: $energy, symbols: ["battery.0percent", "battery.25percent", "battery.50percent", "battery.75percent", "battery.100percent"],
                          words: Self.energyWords)
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        Text(type == "morning" ? "Top priority" : "Wins").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        TextField(type == "morning" ? "What matters most today" : "What went well today", text: $line, axis: .vertical)
                            .lineLimit(1...3)
                            .padding(DS.Space.m)
                            .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                        if type == "morning", !priorityChoices.isEmpty { priorityPicker }
                    }
                    if let e = everyday.lastError {
                        Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical)
                    }
                }
                .padding(DS.Space.m)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: DS.Space.xs) {
                    Button(saving ? "Saving…" : "Save") {
                        guard !saving else { return }
                        saving = true
                        Task {
                            // Stays open with the error if saving fails, so nothing typed is lost.
                            if await everyday.submitCheckin(type: type, mood: mood, energy: energy, wins: trimmedLine, notes: nil) {
                                DS.Haptics.success()
                                dismiss()
                            }
                            saving = false
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(isEmpty || saving)
                    Text(isEmpty ? "All optional. Pick any one to save." : " ")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        .accessibilityHidden(!isEmpty)
                }
                .padding(DS.Space.m)
                .background(DS.Palette.background)
            }
            .dsScreen()
            .navigationTitle(type == "morning" ? "Morning check-in" : "Evening check-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Type", selection: $type) { Text("Morning").tag("morning"); Text("Evening").tag("evening") }
                    } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("Check-in type")
                }
            }
            .onAppear { everyday.lastError = nil; load() }
            .onChange(of: type) { _, _ in load() }
        }
        .presentationDetents([.medium, .large])
    }

    private var trimmedLine: String { line.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isEmpty: Bool { mood == nil && energy == nil && trimmedLine.isEmpty }

    /// Overdue first, then due today: reminders and to-dos, at most six.
    private var priorityChoices: [String] {
        guard let store else { return [] }
        let now = Date()
        let reminders = ReminderDates.overdue(store.reminders, now: now) +
            store.reminders.filter { ReminderDates.isDueLaterToday($0, now: now) }.sorted { ReminderDates.sortKey($0) < ReminderDates.sortKey($1) }
        let items = store.items.filter { !$0.isDone && !$0.isHabit }
            .filter { i in Summaries.isOverdue(i, now: now, calendar: .current) || (i.dueDate.map { Calendar.current.isDate($0, inSameDayAs: now) } ?? false) }
        var seen = Set<String>()
        return (reminders.map(\.title) + items.map(\.title)).filter { seen.insert($0).inserted }.prefix(6).map { $0 }
    }

    private var priorityPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Space.s) {
                ForEach(priorityChoices, id: \.self) { title in
                    let on = trimmedLine == title
                    Button {
                        DS.Haptics.tap()
                        line = on ? "" : title
                    } label: {
                        Text(title).font(DS.Typo.caption).lineLimit(1)
                            .padding(.horizontal, DS.Space.m)
                            .frame(minHeight: 44)
                            .foregroundStyle(on ? DS.Palette.primary : DS.Palette.secondary)
                            .background(on ? DS.Palette.raised : DS.Palette.surface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Top priority: \(title)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private func load() {
        let c = everyday.checkin(type: type)
        mood = c?.mood
        energy = c?.energy
        line = c?.wins ?? ""
    }

    /// Five steps labeled at both ends; the chosen one is filled. Tap it again to clear.
    private func scale(_ title: String, value: Binding<Int?>, symbols: [String], words: [String]) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Text(title).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                Spacer()
                if let v = value.wrappedValue { Text(words[v - 1]).font(DS.Typo.caption).foregroundStyle(DS.Palette.primary) }
            }
            HStack {
                ForEach(1...5, id: \.self) { n in
                    let selected = value.wrappedValue == n
                    Button {
                        DS.Haptics.tap()
                        value.wrappedValue = selected ? nil : n
                    } label: {
                        Image(systemName: symbols[n - 1])
                            .font(.title2.weight(DS.symbolWeight))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(selected ? DS.Palette.accent : DS.Palette.secondary)
                            .background(selected ? DS.Palette.raised : .clear, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title) \(n) of 5, \(words[n - 1])")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            HStack {
                Text(words[0]).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                Spacer()
                Text(words[4]).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
            .accessibilityHidden(true)
        }
    }
}

/// The week in review: summary, wins, misses, focus, and one-tap suggestions.
struct WeeklyReviewView: View {
    @Environment(EverydayStore.self) private var everyday
    @Environment(LifeStore.self) private var store
    @State private var added: Set<WeeklyReview.Suggestion> = []

    var body: some View {
        List {
            if let r = everyday.review {
                Section { Text(r.summary).font(DS.Typo.body) }
                    .listRowBackground(DS.Palette.surface)
                if !r.wins.isEmpty {
                    Section {
                        ForEach(r.wins, id: \.self) { ListRow(title: $0, symbol: "checkmark", accent: DS.Palette.positive) }
                    } header: { SectionHeader(title: "Wins") }
                    .listRowBackground(DS.Palette.surface)
                }
                if !r.misses.isEmpty {
                    Section {
                        ForEach(r.misses, id: \.self) { ListRow(title: $0, symbol: "circle.dashed") }
                    } header: { SectionHeader(title: "Missed") }
                    .listRowBackground(DS.Palette.surface)
                }
                if !r.focus.isEmpty {
                    Section {
                        Text(r.focus).font(DS.Typo.body)
                    } header: { SectionHeader(title: "Next week's focus") }
                    .listRowBackground(DS.Palette.surface)
                }
                if !r.suggestions.isEmpty {
                    Section {
                        ForEach(r.suggestions, id: \.self) { s in
                            Button { accept(s) } label: {
                                ListRow(title: s.title, subtitle: s.area, symbol: added.contains(s) ? "checkmark.circle.fill" : "plus.circle",
                                        accent: added.contains(s) ? DS.Palette.positive : DS.Palette.accent)
                            }
                            .buttonStyle(.plain)
                            .disabled(added.contains(s))
                        }
                        if added.count < r.suggestions.count {
                            Button("Add all") { r.suggestions.forEach(accept) }
                        }
                    } header: { SectionHeader(title: "Suggestions") }
                    .listRowBackground(DS.Palette.surface)
                }
            } else {
                Section {
                    EmptyState(symbol: "calendar", title: "This week's review", message: "A summary of wins, misses and streaks per area.",
                               actionTitle: everyday.isGenerating ? nil : "Write it") { Task { await everyday.generateReview() } }
                    if everyday.isGenerating { ProgressView().frame(maxWidth: .infinity) }
                }
                .listRowBackground(DS.Palette.surface)
            }
            if let e = everyday.lastError {
                Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Weekly review")
        .toolbar {
            if everyday.review != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await everyday.generateReview() } } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(everyday.isGenerating)
                        .accessibilityLabel("Rewrite")
                }
            }
        }
    }

    /// Adds a suggestion as an item due next Monday in its area (or the first area if it no longer exists).
    private func accept(_ s: WeeklyReview.Suggestion) {
        guard !added.contains(s), let area = store.area(named: s.area) ?? store.visibleAreas.first else { return }
        added.insert(s)
        let cal = Calendar.current
        // Next Monday 9:00 wall-clock (DST-safe, unlike adding 9 hours to midnight).
        let monday = cal.date(byAdding: .day, value: 7, to: EverydayStore.weekStart()).flatMap { cal.date(bySettingHour: 9, minute: 0, second: 0, of: $0) }
        Task {
            // Un-tick it if the save failed, so it can be tried again.
            if !(await store.addItem(to: area, title: s.title, due: monday)) { added.remove(s) }
        }
    }
}

/// Daily journal, written from the day's logs, check-ins, workouts and completed items. Editable.
struct JournalView: View {
    @Environment(EverydayStore.self) private var everyday
    @State private var editing: Date?

    var body: some View {
        List {
            Section {
                let today = everyday.entry(for: Date())
                if let today {
                    Text(today.content).font(DS.Typo.body).onTapGesture { editing = Date() }
                        .accessibilityAddTraits(.isButton).accessibilityHint("Edit")
                } else {
                    Button(everyday.isGenerating ? "Writing…" : "Write today's entry") { Task { await everyday.generateJournal(for: Date()) } }
                        .disabled(everyday.isGenerating)
                }
            } header: { SectionHeader(title: "Today") }
            .listRowBackground(DS.Palette.surface)
            let past = everyday.journal.filter { $0.date != LifeCoding.dayString(Date()) }
            if !past.isEmpty {
                Section {
                    ForEach(past) { e in
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            Text(LifeCoding.parse(e.date)?.formatted(date: .complete, time: .omitted) ?? e.date)
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            Text(e.content).font(DS.Typo.body).lineLimit(4)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { editing = LifeCoding.parse(e.date) }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Edit")
                    }
                } header: { SectionHeader(title: "Earlier") }
                .listRowBackground(DS.Palette.surface)
            }
            if let e = everyday.lastError {
                Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Journal")
        .task { await everyday.backfillYesterday() }
        .sheet(item: Binding(get: { editing.map(IdentifiedDate.init) }, set: { editing = $0?.date })) { d in
            JournalEditor(day: d.date)
        }
    }
}

private struct IdentifiedDate: Identifiable {
    let date: Date
    var id: String { LifeCoding.dayString(date) }
}

private struct JournalEditor: View {
    @Environment(EverydayStore.self) private var everyday
    @Environment(\.dismiss) private var dismiss
    let day: Date
    @State private var text = ""
    @State private var saving = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let e = everyday.lastError {
                    Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical).padding(.horizontal, DS.Space.m)
                }
                TextEditor(text: $text)
                    .font(DS.Typo.body)
                    .scrollContentBackground(.hidden)
                    .padding(DS.Space.m)
            }
            .dsScreen()
            .navigationTitle(day.formatted(date: .abbreviated, time: .omitted))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            if await everyday.saveJournal(text, for: day) { dismiss() }   // stays open on failure
                            saving = false
                        }
                    }
                    .disabled(saving)
                }
            }
            .onAppear { everyday.lastError = nil; text = everyday.entry(for: day)?.content ?? "" }
        }
    }
}
