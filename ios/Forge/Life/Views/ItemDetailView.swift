import SwiftUI

/// Full detail for one item: edit fields, milestones (children) and its history.
struct ItemDetailView: View {
    @Environment(LifeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let item: Item

    @State private var title = ""
    @State private var status = "not_started"
    @State private var progress = 0.0
    @State private var priority = 0
    @State private var hasDue = false
    @State private var due = Date()
    @State private var tags: [String] = []
    @State private var newTag = ""
    @State private var repeatKey = ""          // see `repeatOptions`
    @State private var loadedRepeatKey = ""
    @State private var grace = 0
    @State private var notes = ""
    @State private var showMore = false
    @State private var newMilestone = ""
    @State private var loaded = false
    @State private var deleted = false
    @State private var creatingReminder = false
    @State private var confirmDelete = false

    /// Same choices as reminders, plus Weekdays (daily with weekends not counting, like the habit streaks).
    /// "keep" stands for a rule set elsewhere (e.g. by the assistant) that is left as it is.
    private static let repeatOptions: [(String, String)] = [
        ("", "Never"), ("daily", "Every day"), ("weekdays", "Weekdays"), ("weekly", "Every week"), ("monthly", "Every month"),
    ]

    private var current: Item { store.items.first { $0.id == item.id } ?? item }
    /// The open reminder tied to this to-do (finishing either one finishes both).
    private var linkedReminder: Reminder? { store.reminders.first { $0.itemId == item.id && !$0.isDone && $0.syncStatus != "pending_delete" } }

    @ViewBuilder private var reminderRow: some View {
        if let r = linkedReminder, let at = r.remindAt {
            Label("Reminder " + ReminderDates.label(at), systemImage: "bell")   // date-only shows just the day
                .foregroundStyle(DS.Palette.secondary)
        } else {
            Button("Remind me at the due time", systemImage: "bell") {
                let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
                let at = max(due, Date().addingTimeInterval(60))
                creatingReminder = true   // the link only shows after reload; block a second reminder meanwhile
                Task {
                    if await store.createReminder(title: t.isEmpty ? current.title : t, at: at, area: area, item: current) { DS.Haptics.success() }
                    creatingReminder = false
                }
            }
            .disabled(creatingReminder)
        }
    }
    private var area: Area? { store.area(item.areaId) }

    /// Job board details (data.price / client / address / phone), shown only when the item has them.
    @ViewBuilder private var jobSection: some View {
        let d = current.data
        let price = d["price"]?.double
        let client = d["client"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = d["address"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        let phone = d["phone"]?.string?.filter { $0.isNumber || $0 == "+" }
        if price != nil || client?.isEmpty == false || address?.isEmpty == false || phone?.isEmpty == false {
            Section("Job") {
                if let price { LabeledContent("Price", value: Summaries.number(price) + (area?.config["currency"]?.string.map { " " + $0 } ?? "")) }
                if let client, !client.isEmpty { LabeledContent("Client", value: client) }
                if let address, !address.isEmpty {
                    if let url = URL(string: "https://maps.apple.com/?q=" + (address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")) {
                        Link(destination: url) { Label(address, systemImage: "map") }
                    } else {
                        LabeledContent("Address", value: address)
                    }
                }
                if let phone, !phone.isEmpty, let url = URL(string: "tel:" + phone) {
                    Link(destination: url) { Label(phone, systemImage: "phone") }
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    // Status, progress and the Done toggle drive each other, only when you change one of them.
    private var statusBinding: Binding<String> {
        Binding(get: { status }, set: { new in
            status = new
            switch new {
            case "done": progress = 100
            case "not_started": if store.children(of: current).isEmpty { progress = 0 }
            default: if progress >= 100 { progress = 95 }
            }
        })
    }

    private var progressBinding: Binding<Double> {
        Binding(get: { progress }, set: { new in
            progress = new
            if new >= 100 { status = "done" }
            else if new > 0, status == "not_started" || status == "done" { status = "in_progress" }
            else if new == 0, status == "in_progress" || status == "done" { status = "not_started" }
        })
    }

    private var doneBinding: Binding<Bool> {
        Binding(get: { status == "done" }, set: { on in
            if on { DS.Haptics.success(); status = "done"; progress = 100 }
            else { status = progress > 0 && progress < 100 ? "in_progress" : "not_started"; if progress >= 100 { progress = 0 } }
        })
    }

    var body: some View {
        Form {
            // Title, due date and notes first; the rest is under More.
            Section {
                TextField("Title", text: $title, prompt: Text.dsPrompt("Title"), axis: .vertical)
                Toggle("Done", isOn: doneBinding)
            }
            .listRowBackground(DS.Palette.surface)
            Section {
                Toggle("Due date", isOn: $hasDue)
                if hasDue { DatePicker("Due", selection: $due) }
                if hasDue, repeatKey.isEmpty { reminderRow }
            }
            .listRowBackground(DS.Palette.surface)
            Section("Notes") {
                TextField("Add notes", text: $notes, prompt: Text.dsPrompt("Add notes"), axis: .vertical)
                    .lineLimit(2...8)
            }
            .listRowBackground(DS.Palette.surface)
            DuplicateSuggestionSection(itemId: item.id)   // a reminder for the same work: link or merge

            Section {
                DisclosureGroup("More", isExpanded: $showMore) {
                    Picker("Status", selection: statusBinding) {
                        ForEach(ItemStatus.all, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Progress")
                            Spacer()
                            Text("\(Int(progress))%").foregroundStyle(DS.Palette.secondary).monospacedDigit()
                        }
                        Slider(value: progressBinding, in: 0...100, step: 5)
                            .disabled(!store.children(of: current).isEmpty)  // rolled up from milestones
                    }
                    Picker("Priority", selection: $priority) {
                        ForEach(ItemStatus.priorities, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    Picker("Repeat", selection: $repeatKey) {
                        ForEach(Self.repeatOptions, id: \.0) { Text($0.1).tag($0.0) }
                        if loadedRepeatKey == "keep" { Text("Custom").tag("keep") }
                    }
                    if !repeatKey.isEmpty {
                        Stepper("Grace: \(grace) missed day\(grace == 1 ? "" : "s")", value: $grace, in: 0...3)
                    }
                    tagEditor
                }
            } footer: {
                if !repeatKey.isEmpty { Text("A repeating item is a habit: log it each time and its streak shows in Habits.") }
            }
            .listRowBackground(DS.Palette.surface)

            jobSection

            let children = store.children(of: current)
            if showMore || !children.isEmpty {
                Section {
                    ForEach(children) { child in
                        Button {
                            if !child.isDone { DS.Haptics.success() }
                            Task { await store.setDone(child, !child.isDone) }
                        } label: {
                            ListRow(title: child.title, symbol: child.isDone ? "checkmark.circle.fill" : "circle",
                                    accent: DS.Palette.area(hex: area?.color, kind: area?.kind ?? "custom"), isDone: child.isDone)
                        }
                        .buttonStyle(.plain)
                    }
                    TextField("Add milestone", text: $newMilestone, prompt: Text.dsPrompt("Add milestone"))
                        .autocorrectionDisabled()   // return must not swap the typed text for a suggestion
                        .onSubmit {
                            let t = newMilestone.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !t.isEmpty, let area else { return }
                            newMilestone = ""
                            // Put the text back if the save fails (and nothing new was typed).
                            Task { if !(await store.addItem(to: area, title: t, parent: current)), newMilestone.isEmpty { newMilestone = t } }
                        }
                } header: {
                    Text("Milestones")
                } footer: {
                    if !children.isEmpty { Text("Progress rolls up from milestones.") }
                }
                .listRowBackground(DS.Palette.surface)
            }

            let history = store.logs.filter { $0.itemId == item.id }
            if !history.isEmpty {
                Section("History") {
                    ForEach(history.prefix(30)) { log in
                        ListRow(title: log.note ?? "Done", subtitle: log.loggedAt.formatted(.dateTime.month(.abbreviated).day().year()) + ", " + ReminderDates.clock(log.loggedAt))
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }

            Section {
                Button("Delete item", role: .destructive) { confirmDelete = true }
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(area?.name ?? "Item")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this item?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete item", role: .destructive) {
                deleted = true  // don't save edits for a row that's gone
                Task { await store.delete(current); dismiss() }
            }
        } message: { Text("This can't be undone.") }
        .onAppear(perform: load)
        .onDisappear(perform: save)
    }

    // MARK: Tags as chips, with suggestions from other items

    private var tagSuggestions: [String] {
        let q = newTag.trimmingCharacters(in: .whitespaces).lowercased()
        let all = Set(store.items.flatMap(\.tags)).subtracting(tags)
        return all.filter { q.isEmpty || $0.lowercased().hasPrefix(q) }.sorted().prefix(8).map { $0 }
    }

    @ViewBuilder private var tagEditor: some View {
        if !tags.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Space.s) {
                    ForEach(tags, id: \.self) { t in
                        Button { tags.removeAll { $0 == t } } label: { Label(t, systemImage: "xmark") }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Remove tag \(t)")
                    }
                }
            }
        }
        TextField("Add tag", text: $newTag, prompt: Text.dsPrompt("Add tag"))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .onSubmit { addTags(newTag) }
            .onChange(of: newTag) { _, v in if v.contains(",") { addTags(v) } }
        let suggestions = tagSuggestions
        if !suggestions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Space.s) {
                    ForEach(suggestions, id: \.self) { t in
                        Button(t) { addTags(t) }.buttonStyle(.bordered).tint(DS.Palette.secondary)
                    }
                }
            }
        }
    }

    private func addTags(_ text: String) {
        for t in text.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !t.isEmpty && !tags.contains(t) {
            tags.append(t)
        }
        newTag = ""
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let i = current
        title = i.title
        status = i.status
        progress = Double(i.progress)
        priority = i.priority
        hasDue = i.dueDate != nil
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) ?? Date()
        due = i.dueDate ?? cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        tags = i.tags
        repeatKey = Self.repeatKey(i)
        loadedRepeatKey = repeatKey
        grace = i.data["grace"]?.int ?? 0
        notes = i.data["notes"]?.string ?? ""
        showMore = i.status != "not_started" || i.progress > 0 || i.priority > 0 || !i.tags.isEmpty || i.isHabit
    }

    /// The picker choice for a stored rule.
    static func repeatKey(_ i: Item) -> String {
        guard let r = i.recurrence?.uppercased(), !r.isEmpty else { return "" }
        let weekends = i.data["skip_days"]?.array.compactMap(\.int) == [6, 7]
        switch r {
        case "FREQ=DAILY": return weekends ? "weekdays" : "daily"
        case "FREQ=WEEKLY": return "weekly"
        case "FREQ=MONTHLY": return "monthly"
        default: return "keep"
        }
    }

    /// Saves only what changed when leaving the screen.
    private func save() {
        guard loaded, !deleted else { return }
        let i = current
        var fields: Row = [:]
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, t != i.title { fields["title"] = .string(t) }
        if status != i.status {
            fields["status"] = .string(status)
            fields["completed_at"] = status == "done" ? .of(Date()) : .null
            if status == "done" { fields["progress"] = .int(100) }
        }
        if Int(progress) != i.progress, fields["progress"] == nil { fields["progress"] = .int(Int(progress)) }
        if priority != i.priority { fields["priority"] = .int(priority) }
        let newDue: Date? = hasDue ? due : nil
        if newDue != i.dueDate { fields["due_date"] = .of(newDue) }
        if tags != i.tags { fields["tags"] = .of(tags) }
        var data = i.data
        if repeatKey != loadedRepeatKey {
            switch repeatKey {
            case "": fields["recurrence"] = .null
            case "daily", "weekdays": fields["recurrence"] = .string("FREQ=DAILY")
            case "weekly": fields["recurrence"] = .string("FREQ=WEEKLY")
            case "monthly": fields["recurrence"] = .string("FREQ=MONTHLY")
            default: break   // "keep": leave the stored rule alone
            }
            if repeatKey == "weekdays" { data = data.setting("skip_days", .array([.int(6), .int(7)])) }
            else if loadedRepeatKey == "weekdays" { data = data.setting("skip_days", .array([])) }
        }
        if !repeatKey.isEmpty, grace != (i.data["grace"]?.int ?? 0) { data = data.setting("grace", .int(grace)) }
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if n != (i.data["notes"]?.string ?? "") { data = data.setting("notes", n.isEmpty ? .null : .string(n)) }
        if data != i.data { fields["data"] = data }
        guard !fields.isEmpty else { return }
        Task { await store.update(i, fields) }
    }
}
