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
    @State private var tags = ""
    @State private var repeats = false
    @State private var grace = 0
    @State private var skipWeekends = false
    @State private var newMilestone = ""
    @State private var loaded = false
    @State private var deleted = false
    @State private var creatingReminder = false

    private var current: Item { store.items.first { $0.id == item.id } ?? item }
    /// The open reminder tied to this to-do (finishing either one finishes both).
    private var linkedReminder: Reminder? { store.reminders.first { $0.itemId == item.id && !$0.isDone && $0.syncStatus != "pending_delete" } }

    @ViewBuilder private var reminderRow: some View {
        if let r = linkedReminder, let at = r.remindAt {
            Label("Reminder \(at.formatted(date: .abbreviated, time: .shortened))", systemImage: "bell")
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

    var body: some View {
        Form {
            Section {
                TextField("Title", text: $title, axis: .vertical)
                Picker("Status", selection: $status) {
                    ForEach(ItemStatus.all, id: \.0) { Text($0.1).tag($0.0) }
                }
                VStack(alignment: .leading) {
                    HStack {
                        Text("Progress")
                        Spacer()
                        Text("\(Int(progress))%").foregroundStyle(DS.Palette.secondary).monospacedDigit()
                    }
                    Slider(value: $progress, in: 0...100, step: 5)
                        .disabled(!store.children(of: current).isEmpty)  // rolled up from milestones
                }
                Picker("Priority", selection: $priority) {
                    ForEach(ItemStatus.priorities, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            .listRowBackground(DS.Palette.surface)
            Section {
                Toggle("Due date", isOn: $hasDue)
                if hasDue { DatePicker("Due", selection: $due) }
                if hasDue, !repeats { reminderRow }
                Toggle("Repeats daily (habit)", isOn: $repeats)
                if repeats {
                    Stepper("Grace: \(grace) missed day\(grace == 1 ? "" : "s")", value: $grace, in: 0...3)
                    Toggle("Weekends don't count", isOn: $skipWeekends)
                }
                TextField("Tags, comma separated", text: $tags)
                    .textInputAutocapitalization(.never)
            }
            .listRowBackground(DS.Palette.surface)

            jobSection

            let children = store.children(of: current)
            Section {
                ForEach(children) { child in
                    Button {
                        Task { await store.setDone(child, !child.isDone) }
                    } label: {
                        ListRow(title: child.title, symbol: child.isDone ? "checkmark.circle.fill" : "circle",
                                accent: DS.Palette.area(hex: area?.color, kind: area?.kind ?? "custom"), isDone: child.isDone)
                    }
                    .buttonStyle(.plain)
                }
                TextField("Add milestone", text: $newMilestone)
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

            let history = store.logs.filter { $0.itemId == item.id }
            if !history.isEmpty {
                Section("History") {
                    ForEach(history.prefix(30)) { log in
                        ListRow(title: log.note ?? "Done", subtitle: log.loggedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }

            Section {
                Button("Delete item", role: .destructive) {
                    deleted = true  // don't save edits for a row that's gone
                    Task { await store.delete(current); dismiss() }
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(area?.name ?? "Item")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onDisappear(perform: save)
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
        tags = i.tags.joined(separator: ", ")
        repeats = i.isHabit
        grace = i.data["grace"]?.int ?? 0
        skipWeekends = i.data["skip_days"]?.array.compactMap(\.int) == [6, 7]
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
        let tagList = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if tagList != i.tags { fields["tags"] = .of(tagList) }
        if repeats != i.isHabit { fields["recurrence"] = repeats ? .string("FREQ=DAILY") : .null }
        let oldSkip = i.data["skip_days"]?.array.compactMap(\.int) == [6, 7]
        if repeats, grace != (i.data["grace"]?.int ?? 0) || skipWeekends != oldSkip {
            fields["data"] = i.data.setting("grace", .int(grace)).setting("skip_days", skipWeekends ? .array([.int(6), .int(7)]) : .array([]))
        }
        guard !fields.isEmpty else { return }
        Task { await store.update(i, fields) }
    }
}
