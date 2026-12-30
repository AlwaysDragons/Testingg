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

    private static let moodWords = CheckinWords.mood
    private static let energyWords = CheckinWords.energy

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    // Context for today's answer: "Last morning · Yesterday · Mood good · energy low".
                    if let last = lastTime {
                        Text(last).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                    scale("Mood", value: $mood, symbols: ["cloud.rain", "cloud", "cloud.sun", "sun.min", "sun.max"], words: Self.moodWords)
                    scale("Energy", value: $energy, symbols: ["battery.0percent", "battery.25percent", "battery.50percent", "battery.75percent", "battery.100percent"],
                          words: Self.energyWords)
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        Text(type == "morning" ? "Top priority" : "Wins").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        TextField(type == "morning" ? "What matters most today" : "What went well today", text: $line, prompt: Text.dsPrompt(type == "morning" ? "What matters most today" : "What went well today"), axis: .vertical)
                            .lineLimit(1...3)
                            .dsField()
                        if type == "morning", !priorityChoices.isEmpty { priorityPicker }
                    }
                    if let e = everyday.lastError {
                        DSErrorState(title: "Couldn't save", message: e, compact: true).dsCard()
                    }
                }
                .padding(DS.Space.m)
            }
            // Solid bottom dock so the scale never shows through behind Save.
            .dsBottomDock {
                VStack(spacing: DS.Space.xs) {
                    Button("Save") {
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
                    .buttonStyle(.dsPrimary)
                    .dsLoading(saving)
                    .disabled(isEmpty || saving)
                    Text(isEmpty ? "All optional. Pick any one to save." : " ")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        .accessibilityHidden(!isEmpty)
                }
                .padding(.horizontal, DS.Space.m)
                .padding(.bottom, DS.Space.s)
            }
            .dsScreen()
            .navigationTitle(type == "morning" ? "Morning check-in" : "Evening check-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Type", selection: $type) { Text("Morning").tag("morning"); Text("Evening").tag("evening") }
                    } label: { Image(systemName: "ellipsis").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }
                    .accessibilityLabel("Check-in type")
                }
            }
            .onAppear {
                everyday.lastError = nil
                // Opened from a check-in banner: that check-in, whatever the time now.
                if let t = everyday.requestedCheckinType { everyday.requestedCheckinType = nil; type = t }
                load()
            }
            .onChange(of: type) { _, _ in load() }
        }
        .presentationDetents([.medium, .large])
    }

    private var lastTime: String? {
        let day = LifeCoding.dayString(EverydayStore.checkinDay(type: type))
        return CheckinLastTime.line(type: type, checkins: everyday.checkins.map { (type: $0.type, date: $0.date, mood: $0.mood, energy: $0.energy) }, before: day)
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
                            .frame(minHeight: DS.Layout.minTouch)
                            .foregroundStyle(on ? DS.Palette.accent : DS.Palette.secondary)
                            .background(on ? DS.Palette.accent.opacity(0.16) : DS.Palette.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(on ? Color.clear : DS.Palette.hairline, lineWidth: 1))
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
                            .background(selected ? DS.Palette.accent.opacity(0.16) : DS.Palette.raised.opacity(0.5),
                                        in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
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

/// Reviews kept on this device, one per week (Monday date), so past weeks stay readable and your
/// edits survive. A new "Generate" for the same week replaces that week's entry.
enum WeeklyReviewArchive {
    struct Entry: Codable, Equatable {
        var review: WeeklyReview
        var edited: Bool
    }

    private static let key = "life.weeklyReview.archive"

    static func all() -> [String: Entry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let d = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return d
    }

    static func save(_ review: WeeklyReview, week: String, edited: Bool) {
        var d = all()
        d[week] = Entry(review: review, edited: edited)
        // Keep a year of weeks.
        let keep = Set(d.keys.sorted().suffix(52))
        d = d.filter { keep.contains($0.key) }
        if let data = try? JSONEncoder().encode(d) { UserDefaults.standard.set(data, forKey: key) }
    }

    static var currentWeek: String { LifeCoding.dayString(EverydayStore.weekStart()) }
}

/// The week in review: summary, wins, misses, focus, and one-tap suggestions. Editable; past weeks below.
struct WeeklyReviewView: View {
    @Environment(EverydayStore.self) private var everyday
    @Environment(LifeStore.self) private var store
    @State private var added: Set<WeeklyReview.Suggestion> = []
    @State private var archive: [String: WeeklyReviewArchive.Entry] = [:]
    @State private var editing = false
    @State private var confirmRewrite = false

    private var week: String { WeeklyReviewArchive.currentWeek }
    /// Your edited copy wins over the generated one (saved to your account, else this phone's copy).
    private var current: WeeklyReview? { everyday.savedReviews[week]?.review ?? archive[week]?.review ?? everyday.review }
    private var currentEdited: Bool { everyday.savedReviews[week]?.edited ?? archive[week]?.edited ?? false }
    /// The last 8 weeks (saved or not) plus every older saved one, newest first.
    private var pastWeeks: [String] {
        WeeklyReviewSaved.pastWeeks(saved: Set(everyday.savedReviews.keys).union(archive.keys), currentWeek: week)
    }
    private func pastReview(_ w: String) -> (review: WeeklyReview, edited: Bool)? {
        if let r = everyday.savedReviews[w] { return (r.review, r.edited) }
        return archive[w].map { ($0.review, $0.edited) }
    }

    var body: some View {
        List {
            if let r = current {
                ReviewSections(review: r)
                if !r.suggestions.isEmpty {
                    Section {
                        ForEach(r.suggestions, id: \.self) { s in
                            let area = store.area(named: s.area)
                            Button { accept(s) } label: {
                                HStack(spacing: DS.Space.sm) {
                                    DSIconBadge(symbol: area?.symbol ?? "plus", color: DS.Palette.area(for: area))
                                    ListRow(title: s.title, subtitle: s.area) {
                                        if isAdded(s) { DSChip("Added", symbol: "checkmark", color: DS.Palette.positive) }
                                        else { DSChip("Add", symbol: "plus", color: DS.Palette.accent) }
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(isAdded(s))
                            .accessibilityHint(isAdded(s) ? "Added for next Monday" : "Adds it for next Monday")
                            .swipeActions(edge: .leading) {
                                if !isAdded(s) { Button("Add", systemImage: "plus") { accept(s) }.tint(DS.Palette.positive) }
                            }
                        }
                        if r.suggestions.contains(where: { !isAdded($0) }) {
                            Button("Add all") { r.suggestions.forEach(accept) }
                                .buttonStyle(.dsSecondary(size: .small))
                        }
                    } header: { SectionHeader(title: "Suggestions") }
                    .listRowBackground(DS.Palette.surface)
                }
            } else {
                Section {
                    if everyday.isWritingReview {
                        VStack(alignment: .leading, spacing: DS.Space.sm) {
                            DSSkeleton(lines: 4)
                            Text("Writing your review from this week's items, logs and check-ins.")
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                        .padding(.vertical, DS.Space.s)
                    } else {
                        DSEmptyState(symbol: "calendar", title: "This week's review", message: "Wins, misses and one next step, from what you logged.",
                                     actionTitle: "Generate my review") { Task { await everyday.generateReview() } }
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
            if let e = everyday.lastError {
                Section {
                    if current == nil {
                        DSErrorState(title: "Couldn't write the review", message: e, compact: true) { await everyday.generateReview() }
                    } else {
                        DSErrorState(title: "Something went wrong", message: e, compact: true)
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
            if !pastWeeks.isEmpty {
                Section {
                    ForEach(pastWeeks, id: \.self) { w in
                        let saved = pastReview(w)
                        NavigationLink { PastWeekReviewView(week: w) } label: {
                            HStack(spacing: DS.Space.sm) {
                                DSIconBadge(symbol: "calendar", color: DS.Palette.area(.calendar))
                                ListRow(title: WeeklyReviewSaved.weekLabel(w), subtitle: saved.map { $0.review.summary.nilIfEmpty ?? "Saved review" } ?? "No review saved") {
                                    if saved?.edited == true { DSChip("Edited") }
                                }
                            }
                        }
                    }
                } header: { SectionHeader(title: "Past weeks") }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Weekly review")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if current != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Edit", systemImage: "pencil") { editing = true }
                        Button("Generate again", systemImage: "arrow.clockwise") {
                            if currentEdited { confirmRewrite = true } else { Task { await everyday.generateReview() } }
                        }
                        .disabled(everyday.isGenerating)
                    } label: { Image(systemName: "ellipsis").fontWeight(DS.symbolWeight).frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }
                    .accessibilityLabel("More")
                }
            }
        }
        .overlay { if everyday.isWritingReview && current != nil { ProgressView() } }
        .confirmationDialog("Replace your edited review?", isPresented: $confirmRewrite, titleVisibility: .visible) {
            Button("Generate again", role: .destructive) { Task { await everyday.generateReview() } }
        } message: { Text("A new review replaces the edits you made this week.") }
        .sheet(isPresented: $editing) {
            if let r = current {
                WeeklyReviewEditor(review: r) { edited in
                    WeeklyReviewArchive.save(edited, week: week, edited: true)
                    archive = WeeklyReviewArchive.all()
                    Task { await everyday.saveReview(edited, week: week, edited: true) }   // and in your account
                }
            }
        }
        .onAppear { syncArchive(everyday.review, replace: false) }
        .task { await everyday.loadSavedReviews(); archive = WeeklyReviewArchive.all() }
        .onChange(of: everyday.review) { _, new in syncArchive(new, replace: true) }
    }

    /// Keeps this week's generated review in the archive; a fresh generation replaces the stored one.
    private func syncArchive(_ review: WeeklyReview?, replace: Bool) {
        archive = WeeklyReviewArchive.all()
        guard let review, replace || archive[week] == nil else { return }
        WeeklyReviewArchive.save(review, week: week, edited: false)
        archive = WeeklyReviewArchive.all()
    }

    static func weekTitle(_ week: String) -> String {
        guard let d = LifeCoding.parse(week) else { return "Week of " + week }
        return "Week of " + d.formatted(.dateTime.month(.abbreviated).day())
    }

    /// Adds a suggestion as an item due next Monday in its area (or the first area if it no longer exists).
    /// Added from this screen, or already an open item with that title in its area (no duplicates on a second visit).
    private func isAdded(_ s: WeeklyReview.Suggestion) -> Bool {
        added.contains(s) || WeeklyPlan.alreadyAdded(title: s.title, areaId: store.area(named: s.area)?.id, items: store.items)
    }

    private func accept(_ s: WeeklyReview.Suggestion) {
        guard !isAdded(s), let area = store.area(named: s.area) ?? store.visibleAreas.first else { return }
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

/// One past week: its saved review, read-only (a snapshot of that week). "Regenerate" asks first; a week with no
/// saved review offers "Create now", which asks the assistant for that week's review.
struct PastWeekReviewView: View {
    @Environment(EverydayStore.self) private var everyday
    let week: String
    @State private var confirmRegenerate = false

    private var saved: WeeklyReview? { everyday.savedReviews[week]?.review ?? WeeklyReviewArchive.all()[week]?.review }
    private var generating: Bool { everyday.generatingWeeks.contains(week) }

    var body: some View {
        List {
            if let r = saved {
                ReviewSections(review: r)
            } else {
                Section {
                    if generating {
                        VStack(alignment: .leading, spacing: DS.Space.sm) {
                            DSSkeleton(lines: 4)
                            Text("Writing the review from that week's items, logs and check-ins.")
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                        .padding(.vertical, DS.Space.s)
                    } else {
                        DSEmptyState(symbol: "calendar", title: "No review saved", message: "Nothing was saved for this week. Create one from what you logged then.",
                                     actionTitle: "Create now") { Task { await everyday.generateReview(week: week) } }
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
            if let e = everyday.lastError, !generating {
                Section { DSErrorState(title: "Couldn't write the review", message: e, compact: true) }
                    .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(WeeklyReviewSaved.weekLabel(week))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if saved != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Regenerate", systemImage: "arrow.clockwise") { confirmRegenerate = true }
                            .disabled(generating)
                    } label: { Image(systemName: "ellipsis").fontWeight(DS.symbolWeight).frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }
                    .accessibilityLabel("More")
                }
            }
        }
        .overlay { if generating && saved != nil { ProgressView() } }
        .confirmationDialog("Regenerate this week's review?", isPresented: $confirmRegenerate, titleVisibility: .visible) {
            Button("Regenerate", role: .destructive) { Task { await everyday.generateReview(week: week) } }
        } message: { Text("A new review from that week's data replaces the saved one, including any edits.") }
        .onAppear { everyday.lastError = nil }
    }
}

/// Summary, wins, misses and next week's focus (shared by this week and past weeks).
/// With a per-area breakdown from the server, wins, misses and a next step show grouped by area.
private struct ReviewSections: View {
    let review: WeeklyReview
    @Environment(LifeStore.self) private var store

    private func accent(_ name: String) -> Color {
        let a = store.area(named: name)
        return DS.Palette.area(for: a)
    }

    var body: some View {
        if !review.summary.isEmpty {
            Section { Text(review.summary).font(DS.Typo.body) }
                .listRowBackground(DS.Palette.surface)
        }
        let groups = review.areaGroups
        if !groups.isEmpty {
            ForEach(groups, id: \.self) { g in
                Section {
                    ForEach(g.wins, id: \.self) { ListRow(title: $0, symbol: "checkmark", accent: DS.Palette.positive) }
                    ForEach(g.misses, id: \.self) { ListRow(title: $0, symbol: "circle.dashed") }
                    if !g.next.isEmpty { ListRow(title: g.next, subtitle: "Next step", symbol: "arrow.right.circle", accent: accent(g.area)) }
                } header: { SectionHeader(title: g.area) }
                .listRowBackground(DS.Palette.surface)
            }
        } else {
            flatLists
        }
        if !review.focus.isEmpty {
            Section {
                Text(review.focus).font(DS.Typo.body)
            } header: { SectionHeader(title: groups.isEmpty ? "Next step" : "Next week's focus") }
            .listRowBackground(DS.Palette.surface)
        }
    }

    @ViewBuilder private var flatLists: some View {
        if !review.wins.isEmpty {
            Section {
                ForEach(review.wins, id: \.self) { ListRow(title: $0, symbol: "checkmark", accent: DS.Palette.positive) }
            } header: { SectionHeader(title: "Wins") }
            .listRowBackground(DS.Palette.surface)
        }
        if !review.misses.isEmpty {
            Section {
                ForEach(review.misses, id: \.self) { ListRow(title: $0, symbol: "circle.dashed") }
            } header: { SectionHeader(title: "Missed") }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

/// Edit this week's review: one win or miss per line. Saved on this device.
private struct WeeklyReviewEditor: View {
    @Environment(\.dismiss) private var dismiss
    let review: WeeklyReview
    let onSave: (WeeklyReview) -> Void
    @State private var summary = ""
    @State private var wins = ""
    @State private var misses = ""
    @State private var focus = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Summary") { TextField("Summary", text: $summary, prompt: Text.dsPrompt("Summary"), axis: .vertical).lineLimit(2...8) }
                    .listRowBackground(DS.Palette.surface)
                Section { TextField("One per line", text: $wins, prompt: Text.dsPrompt("One per line"), axis: .vertical).lineLimit(2...10) } header: { Text("Wins") }
                    .listRowBackground(DS.Palette.surface)
                Section { TextField("One per line", text: $misses, prompt: Text.dsPrompt("One per line"), axis: .vertical).lineLimit(2...10) } header: { Text("Missed") }
                    .listRowBackground(DS.Palette.surface)
                Section("Next step") { TextField("Next step", text: $focus, prompt: Text.dsPrompt("Next step"), axis: .vertical).lineLimit(1...4) }
                    .listRowBackground(DS.Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Edit review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var r = review
                        r.summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
                        r.wins = Self.lines(wins)
                        r.misses = Self.lines(misses)
                        // Edited wins or misses replace the per-area breakdown, so your edits are what shows.
                        if r.wins != review.wins || r.misses != review.misses { r.areas = nil }
                        r.focus = focus.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(r)
                        DS.Haptics.success()
                        dismiss()
                    }
                    .disabled(!changed)
                }
            }
            .interactiveDismissDisabled(changed)
            .onAppear {
                guard !loaded else { return }
                loaded = true
                summary = review.summary
                wins = review.wins.joined(separator: "\n")
                misses = review.misses.joined(separator: "\n")
                focus = review.focus
            }
        }
    }

    private var changed: Bool {
        loaded && (summary != review.summary || wins != review.wins.joined(separator: "\n")
            || misses != review.misses.joined(separator: "\n") || focus != review.focus)
    }

    static func lines(_ s: String) -> [String] {
        s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// Daily journal, written from the day's logs, check-ins, workouts and completed items. Editable.
struct JournalView: View {
    @Environment(EverydayStore.self) private var everyday
    @State private var editing: Date?
    @State private var search = ""

    var body: some View {
        List {
            Section {
                let today = everyday.entry(for: Date())
                if let today {
                    Text(today.content).font(DS.Typo.body).onTapGesture { editing = Date() }
                        .accessibilityAddTraits(.isButton).accessibilityHint("Edit")
                        .swipeActions(edge: .leading) { Button("Edit", systemImage: "pencil") { editing = Date() }.tint(DS.Palette.accent) }
                } else if everyday.journalGeneratingDay == LifeCoding.dayString(Date()) {
                    DSSkeleton(lines: 3, showsBadge: false).padding(.vertical, DS.Space.s)
                } else {
                    DSEmptyState(symbol: "book", title: "No entry yet today", message: "Written from today's logs, check-ins and workouts.",
                                 compact: true, actionTitle: "Write today's entry") { Task { await everyday.generateJournal(for: Date()) } }
                        .padding(.vertical, DS.Space.xs)
                }
            } header: { SectionHeader(title: "Today") } footer: {
                // "5 days in a row · 42 entries": the habit of writing, at a glance.
                if let line = journalLine { Text(line).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
            }
            .listRowBackground(DS.Palette.surface)
            let todayKey = LifeCoding.dayString(Date())
            let past = everyday.journal.filter { $0.date != todayKey && GlobalSearch.matchesAll($0.content, query: search) }
            if !search.isEmpty && past.isEmpty {
                Section {
                    DSEmptyState(symbol: "magnifyingglass", title: "No entries match", message: "Nothing earlier mentions \u{201C}\(search)\u{201D}.", compact: true)
                }
                .listRowBackground(DS.Palette.surface)
            }
            if !past.isEmpty {
                Section {
                    ForEach(past) { e in
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            // "Yesterday", "Monday", "Sun, Dec 20" (the full date for VoiceOver).
                            Text(JournalDates.label(e.date))
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                                .accessibilityLabel(LifeCoding.parse(e.date)?.formatted(date: .complete, time: .omitted) ?? e.date)
                            Text(e.content).font(DS.Typo.body).lineLimit(4)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { editing = LifeCoding.parse(e.date) }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Edit")
                        .swipeActions(edge: .leading) {
                            Button("Edit", systemImage: "pencil") { editing = LifeCoding.parse(e.date) }.tint(DS.Palette.accent)
                        }
                    }
                } header: { SectionHeader(title: "Earlier") }
                .listRowBackground(DS.Palette.surface)
            }
            if let e = everyday.lastError {
                Section { DSErrorState(title: "Something went wrong", message: e, compact: true) }.listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Journal")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Search journal")
        .refreshable { await everyday.reload() }
        .task { await everyday.backfillYesterday() }
        .task(id: everyday.isConnected) { await everyday.handlePendingJournal() }   // opened from the nightly notification
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { JournalSettingsView() } label: {
                    Image(systemName: "gearshape").fontWeight(DS.symbolWeight).frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                }
                .accessibilityLabel("Journal settings")
            }
        }
        .sheet(item: Binding(get: { editing.map(IdentifiedDate.init) }, set: { editing = $0?.date })) { d in
            JournalEditor(day: d.date)
        }
    }
}

extension JournalView {
    /// Streak and count under Today; nil with no entries.
    fileprivate var journalLine: String? {
        let days = everyday.journal.filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map(\.date)
        guard !days.isEmpty else { return nil }
        let count = days.count == 1 ? "1 entry" : "\(days.count) entries"
        return [DayStreak.label(DayStreak.count(days)), count].compactMap { $0 }.joined(separator: " · ")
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
                // Live word count, so a quick note vs. a full entry is visible while typing.
                Text(JournalDates.wordLabel(text) ?? " ")
                    .font(DS.Typo.caption).monospacedDigit().foregroundStyle(DS.Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, DS.Space.m).padding(.bottom, DS.Space.s)
                    .accessibilityHidden(JournalDates.wordLabel(text) == nil)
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
                            if await everyday.saveJournal(text, for: day) { DS.Haptics.success(); dismiss() }   // stays open on failure
                            saving = false
                        }
                    }
                    // A blank save would replace the entry with nothing and stop it being written again.
                    .disabled(saving || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { everyday.lastError = nil; text = everyday.entry(for: day)?.content ?? "" }
        }
    }
}
