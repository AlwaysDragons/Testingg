import SwiftUI

/// Home's "+": one text box for everything. Plain language ("text Sam Friday 5pm", "spent 12 on lunch",
/// "bench 185x5", "waist 32 in") is parsed on-device into a preview you can adjust (kind, area, date),
/// then saved through the usual stores. Anything unclear goes to the assistant (the capture flow).
/// Every save offers Undo.
@MainActor
struct QuickAddSheet: View {
    @Environment(CaptureStore.self) private var captures
    @Environment(LifeStore.self) private var store
    @Environment(MoneyStore.self) private var money
    @Environment(MeasurementStore.self) private var measurements
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var dictation = Dictation()
    @State private var phase: Phase = .editing
    @State private var undoing = false
    @FocusState private var focused: Bool

    // Choices made in the preview; nil / untouched means "what the parser suggests".
    @State private var kindPick: QuickAddKind?
    @State private var areaPick: UUID?
    @State private var areaTouched = false
    @State private var datePick: Date?
    @State private var dateOnlyPick = false
    @State private var dateTouched = false
    @State private var categoryPick: String?
    @State private var repeatPick: String?
    @State private var repeatTouched = false
    /// The parse of `text`, refreshed when the text changes (not on every redraw: the preview reads it ~10 times).
    @State private var parsed: QuickAddDraft?

    /// What a save created, so Undo can remove exactly that.
    enum Created: Equatable {
        case reminder(UUID), item(UUID), log(UUID), expense(UUID), measurement(UUID), capture(UUID)
    }

    struct Saved: Equatable {
        let headline: String
        let detail: String
        let undo: Created?
        /// Whether a reminder will really alert ("Notifications are off…"), so a voice reminder never fails silently.
        var note: String? = nil
    }

    enum Phase: Equatable { case editing, saving, done(Saved), failed(String) }

    // MARK: Derived preview

    /// The repeat rule to save: typed ("every Monday") unless changed in the preview.
    private var repeatRule: String? {
        guard kind.usesDate else { return nil }
        return repeatTouched ? repeatPick : parsed?.repeatRule
    }

    private var priority: Int { kind == .task ? (parsed?.priority ?? 0) : 0 }

    private static let repeatChoices: [(String, String)] = [
        ("", "Never"), ("FREQ=DAILY", "Every day"), (SimpleRRule(freq: .weekly, byDay: [2, 3, 4, 5, 6]).string, "Weekdays"),
        ("FREQ=WEEKLY", "Every week"), ("FREQ=MONTHLY", "Every month"), ("FREQ=YEARLY", "Every year"),
    ]

    private var kindOptions: [QuickAddKind] {
        var k: [QuickAddKind] = []
        if let p = parsed, [QuickAddKind.expense, .measurement, .workout].contains(p.kind) { k.append(p.kind) }
        k += [.reminder, .task, .note]
        if captures.isConnected { k.append(.assistant) }
        return k
    }

    private var kind: QuickAddKind {
        if let k = kindPick, kindOptions.contains(k) { return k }
        guard let p = parsed else { return .task }
        if p.kind == .assistant && !captures.isConnected { return .task }
        return p.kind
    }

    private var title: String {
        guard let p = parsed else { return "" }
        if kind == p.kind { return p.title }
        let dated: Set<QuickAddKind> = [.reminder, .task]
        if dated.contains(p.kind) && dated.contains(kind) { return p.title }
        return QuickAddParser.capitalized(p.raw)
    }

    private var areaRefs: [QuickAddParser.AreaRef] {
        store.visibleAreas.map { QuickAddParser.AreaRef(id: $0.id, name: $0.name, kind: $0.kind) }
    }

    private var areaId: UUID? {
        guard kind.allowsArea else { return nil }
        if areaTouched { return areaPick }
        guard var d = parsed else { return nil }
        d.kind = kind
        return QuickAddParser.suggestedArea(for: d, areas: areaRefs)
    }

    private var date: Date? {
        guard kind.usesDate else { return nil }
        return dateTouched ? datePick : parsed?.date
    }

    private var dateOnly: Bool { dateTouched ? dateOnlyPick : (parsed?.dateOnly ?? false) }

    private var category: String { categoryPick ?? parsed?.category ?? "other" }

    private var measurementUnit: String? {
        guard let p = parsed, let type = p.measurementType else { return nil }
        return p.unit ?? MeasurementUnits.defaultUnit(type, lbs: model.useLbs)
    }

    /// The next whole hour: where a picked time starts.
    private var nextHour: Date {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .hour, for: Date())?.start ?? Date()
        return cal.date(byAdding: .hour, value: 1, to: start) ?? Date()
    }

    private var canSave: Bool {
        guard phase == .editing, let p = parsed else { return false }
        switch kind {
        case .reminder: return store.isConnected && date != nil
        case .task, .note, .workout: return store.isConnected && store.area(areaId) != nil
        case .expense, .measurement: return p.amount != nil
        case .assistant: return captures.isConnected
        }
    }

    private var detailLine: String {
        guard let p = parsed else { return "" }
        let areaName = store.area(areaId)?.name
        switch kind {
        case .reminder:
            let when = date.map { QuickAddParser.whenLabel($0, dateOnly: dateOnly) } ?? "Pick a time"
            return [when, SimpleRRule(repeatRule)?.label, areaName].compactMap { $0 }.joined(separator: " · ")
        case .task:
            let due = date.map { "Due " + QuickAddParser.whenLabel($0, dateOnly: dateOnly) }
            return [areaName ?? "Pick an area", due, SimpleRRule(repeatRule)?.label, QuickAddParser.priorityLabel(priority)]
                .compactMap { $0 }.joined(separator: " · ")
        case .note: return areaName ?? "Pick an area"
        case .workout: return areaName ?? "Pick an area"
        case .expense: return (p.amount.map(QuickAddParser.number) ?? "") + " · " + category.capitalizedFirst
        case .measurement: return (p.amount.map(QuickAddParser.number) ?? "") + " " + (measurementUnit ?? "")
        case .assistant: return "The assistant picks where it goes"
        }
    }

    // MARK: Body

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .editing, .saving: editor
                case .done(let saved): done(saved)
                case .failed(let message): failed(message)
                }
            }
            .navigationTitle("Quick add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if phase == .editing {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            Task { await dictation.toggle { text = $0 } }
                        } label: {
                            Image(systemName: dictation.isRecording ? "stop.circle" : "mic")
                        }
                        .accessibilityLabel(dictation.isRecording ? "Stop dictation" : "Dictate")
                    }
                }
            }
            .onAppear {
                if text.isEmpty { text = captures.prefill }
                parsed = QuickAddParser.parse(text)
                focused = true
            }
            .onDisappear { dictation.stop() }
            .onChange(of: text) { _, new in
                parsed = QuickAddParser.parse(new)
                if new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { resetPicks() }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var editor: some View {
        Form {
            Section {
                TextField("Text Sam Friday 5pm, spent 12 on lunch…", text: $text, prompt: Text.dsPrompt("Text Sam Friday 5pm, spent 12 on lunch…"), axis: .vertical)
                    .font(DS.Typo.body)
                    .lineLimit(2...6)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { if canSave { save() } }   // Return saves when the preview is complete
                if let e = dictation.error { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }
            }
            .listRowBackground(DS.Palette.surface)
            if parsed != nil { preview }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .safeAreaInset(edge: .bottom) {
            Button { save() } label: {
                if phase == .saving { ProgressView().tint(.white) } else { Text("Save") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!canSave)
            .padding(DS.Space.m)
        }
    }

    @ViewBuilder
    private var preview: some View {
        Section {
            ListRow(title: title, subtitle: detailLine, symbol: kind.symbol, accent: DS.Palette.accent)
            Picker("Kind", selection: Binding(get: { kind }, set: { kindPick = $0 })) {
                ForEach(kindOptions) { k in Text(k.title).tag(k) }
            }
            if kind.allowsArea {
                Picker("Area", selection: Binding(get: { areaId }, set: { areaPick = $0; areaTouched = true })) {
                    if !kind.needsArea { Text("None").tag(UUID?.none) }
                    ForEach(store.visibleAreas) { a in Text(a.name).tag(UUID?.some(a.id)) }
                }
            }
            if kind == .expense {
                Picker("Category", selection: Binding(get: { category }, set: { categoryPick = $0 })) {
                    ForEach(QuickAddParser.expenseCategories, id: \.self) { c in Text(c.capitalizedFirst).tag(c) }
                }
            }
            if kind.usesDate { dateRows }
        } header: {
            Text("Preview")
        } footer: {
            if kind == .assistant { Text("Not sure what this is, so the assistant will sort it. Pick a kind to save it yourself.") }
        }
        .listRowBackground(DS.Palette.surface)
    }

    @ViewBuilder
    private var dateRows: some View {
        if let d = date {
            DatePicker(
                kind == .reminder ? "When" : "Due",
                selection: Binding(get: { d }, set: { pickDate($0, dateOnly: dateOnly) }),
                displayedComponents: dateOnly ? DatePickerComponents.date : [.date, .hourAndMinute]
            )
            .environment(\.locale, Locale(identifier: "en_US"))   // 12-hour clock in the picker too
            Toggle("Time", isOn: Binding(get: { !dateOnly }, set: { timed in
                // Turning the time on starts at 9 AM that day rather than 12:01 AM.
                let start = Calendar.current.date(bySettingHour: ReminderDates.dateOnlyAlertHour, minute: 0, second: 0, of: d) ?? d
                pickDate(timed ? start : d, dateOnly: !timed)
            }))
            repeatRow
            if kind == .task {
                Button("Remove due date") { datePick = nil; dateTouched = true }
            }
        } else {
            if kind == .reminder { quickTimeChips }
            Button(kind == .reminder ? "Pick a time" : "Add a due date") { pickDate(nextHour, dateOnly: kind == .task) }
        }
    }

    /// One tap to set a time when the text had none ("In 1 hour", "Tomorrow 9 AM", …).
    private var quickTimeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Space.s) {
                ForEach(QuickAddParser.quickTimes(), id: \.label) { t in
                    Button {
                        DS.Haptics.tap()
                        pickDate(t.date, dateOnly: false)
                    } label: {
                        DSChip(t.label, symbol: "clock", color: DS.Palette.accent)
                            .frame(minHeight: DS.Layout.minTouch)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remind " + t.label.lowercased())
                }
            }
        }
    }

    /// Repeat: what was typed ("every Monday") or a common choice.
    private var repeatRow: some View {
        let current = repeatRule ?? ""
        return Picker("Repeat", selection: Binding(get: { current }, set: { repeatPick = $0.isEmpty ? nil : $0; repeatTouched = true })) {
            ForEach(Self.repeatChoices, id: \.0) { c in Text(c.1).tag(c.0) }
            if !Self.repeatChoices.contains(where: { $0.0 == current }) {
                Text(SimpleRRule(current)?.label ?? current).tag(current)
            }
        }
    }

    private func done(_ saved: Saved) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text(saved.headline).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            Text(saved.detail).font(DS.Typo.title)
            if let note = saved.note {
                Label(note, systemImage: "bell")
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.secondary)
            }
            Spacer()
            if let created = saved.undo {
                Button("Undo") {
                    undoing = true
                    Task {
                        await undo(created)
                        DS.Haptics.tap()
                        dismiss()
                    }
                }
                .font(DS.Typo.body)
                .frame(maxWidth: .infinity)
                .disabled(undoing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.m)
        .dsScreen()
    }

    private func failed(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text(message).font(DS.Typo.body).foregroundStyle(DS.Palette.critical)
            Spacer()
            Button("Try again") { phase = .editing }   // the text and choices are kept
                .buttonStyle(PrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.m)
        .dsScreen()
    }

    // MARK: Actions

    private func pickDate(_ d: Date, dateOnly only: Bool) {
        datePick = only ? ReminderDates.dateOnly(d) : ReminderDates.keepTimed(d)
        dateOnlyPick = only
        dateTouched = true
    }

    private func resetPicks() {
        kindPick = nil; areaPick = nil; areaTouched = false
        datePick = nil; dateOnlyPick = false; dateTouched = false; categoryPick = nil
        repeatPick = nil; repeatTouched = false
    }

    private func save() {
        guard canSave, let p = parsed else { return }
        dictation.stop()
        let k = kind, t = title, when = date, only = dateOnly, area = store.area(areaId), detail = detailLine
        let rule = repeatRule, level = priority
        let source = dictation.used ? "voice" : "text"
        phase = .saving
        Task {
            if let saved = await write(k, title: t, draft: p, when: when, dateOnly: only, area: area, detail: detail, source: source,
                                       repeatRule: rule, priority: level) {
                DS.Haptics.success()
                phase = .done(saved)
                try? await Task.sleep(nanoseconds: saved.note == nil ? 5_000_000_000 : 8_000_000_000)
                if case .done = phase, !undoing { dismiss() }
            } else {
                phase = .failed(failureMessage(k))
            }
        }
    }

    private func failureMessage(_ k: QuickAddKind) -> String {
        let e: String?
        switch k {
        case .expense: e = money.lastError
        case .measurement: e = measurements.lastError
        case .assistant: e = nil
        default: e = store.lastError
        }
        return e.map { "Couldn't save. " + $0 } ?? "Couldn't save. Check your connection and try again."
    }

    /// Writes through the existing stores, then finds the new row (ids seen before vs after) for Undo.
    private func write(_ k: QuickAddKind, title t: String, draft p: QuickAddDraft, when: Date?, dateOnly only: Bool,
                       area: Area?, detail: String, source: String, repeatRule: String?, priority: Int) async -> Saved? {
        switch k {
        case .reminder:
            guard let when else { return nil }
            let at = only ? ReminderDates.dateOnly(when) : ReminderDates.keepTimed(when)
            let before = Set(store.reminders.map(\.id))
            let mode = store.settings?.defaultNotifyMode ?? "app"
            // Asked in context, like the Reminders screen's quick add (quick add never asked before).
            var allowed = true
            if mode == "app" && store.settings?.notificationsEnabled == true {
                allowed = await NotificationScheduler.shared.requestPermission()
            }
            guard await store.createReminder(title: t, at: at, area: area, repeatRule: repeatRule) else { return nil }
            let id = store.reminders.first { !before.contains($0.id) && $0.title == t }?.id
            let repeats = SimpleRRule(repeatRule).map { " · " + $0.label } ?? ""
            let note = ReminderAlertNote.note(at: at, mode: mode, notificationsEnabled: store.settings?.notificationsEnabled ?? false,
                                              permission: allowed ? .allowed : .denied,
                                              quietStart: store.settings?.quietHoursStart, quietEnd: store.settings?.quietHoursEnd)
            return Saved(headline: "Reminder added", detail: t + " · " + QuickAddParser.whenLabel(at, dateOnly: only) + repeats,
                         undo: id.map(Created.reminder), note: note)
        case .task:
            guard let area else { return nil }
            let due = when.map { only ? ReminderDates.dateOnly($0) : $0 }
            let before = Set(store.items.map(\.id))
            guard await store.addItem(to: area, title: t, due: due, priority: priority, recurrence: repeatRule) else { return nil }
            let id = store.items.first { !before.contains($0.id) && $0.title == t }?.id
            return Saved(headline: "Task added to \(area.name)", detail: t, undo: id.map(Created.item))
        case .note, .workout:
            guard let area else { return nil }
            var data: JSONValue = .emptyObject
            if k == .workout {
                data = .object([
                    "kind": .string("set"), "weight": .of(p.amount), "unit": .of(p.unit), "reps": .of(p.reps), "sets": .of(p.sets),
                ])
            }
            let before = Set(store.logs.map(\.id))
            guard await store.addLog(to: area, note: t, data: data) else { return nil }
            let id = store.logs.first { !before.contains($0.id) && $0.note == t }?.id
            return Saved(headline: k == .workout ? "Set logged in \(area.name)" : "Note added to \(area.name)", detail: t, undo: id.map(Created.log))
        case .expense:
            guard let amount = p.amount else { return nil }
            let before = Set(store.metrics.map(\.id))
            let note: String? = p.title == "Expense" ? nil : p.title
            guard await money.addExpense(amount: amount, category: category, note: note) else { return nil }
            await store.reload(["metrics"])
            let id = store.metrics.first { !before.contains($0.id) && $0.name == "expense" && $0.value == amount }?.id
            return Saved(headline: "Expense logged", detail: (note ?? "Expense") + " · " + detail, undo: id.map(Created.expense))
        case .measurement:
            guard let value = p.amount, let type = p.measurementType, let unit = measurementUnit else { return nil }
            let before = Set(measurements.measurements.map(\.id))
            guard await measurements.add(type: type, value: value, unit: unit, photo: nil) else { return nil }
            let id = measurements.measurements.first { !before.contains($0.id) && $0.type == type }?.id
            return Saved(headline: "Measurement saved", detail: p.title + " " + QuickAddParser.number(value) + " " + unit, undo: id.map(Created.measurement))
        case .assistant:
            guard let result = await captures.capture(text, source: source) else { return nil }
            let (id, outcome) = result
            await store.reloadAll()
            let sorted = outcome?.sorted ?? false
            return Saved(headline: sorted ? "Sorted" : "Saved to inbox", detail: outcome?.summary ?? "Saved. It will be sorted later.",
                         undo: sorted ? .capture(id) : nil)
        }
    }

    private func undo(_ c: Created) async {
        switch c {
        case .reminder(let id):
            if let r = store.reminders.first(where: { $0.id == id }) { await store.deleteReminder(r) }
        case .item(let id):
            if let i = store.items.first(where: { $0.id == id }) { await store.delete(i) }
        case .log(let id):
            await store.perform { try await $0.deleteLog(id) }
            await store.reload(["logs"])
        case .expense(let id):
            await store.perform { try await $0.delete("metrics", id: id) }
            await store.reload(["metrics"])
            await money.reload()
        case .measurement(let id):
            if let m = measurements.measurements.first(where: { $0.id == id }) { await measurements.delete(m) }
        case .capture(let id):
            await captures.undo(id)
            await store.reloadAll()
        }
    }
}
