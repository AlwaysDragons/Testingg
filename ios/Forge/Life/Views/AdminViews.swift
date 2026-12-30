import PhotosUI
import SwiftUI
import UIKit

// MARK: - People

struct PeopleView: View {
    @Environment(AdminStore.self) private var admin
    @Environment(LifeStore.self) private var store
    @State private var editing: Person?
    @State private var showNew = false
    /// Friend tracker quick-add: type a name, press return, say what you did.
    @State private var query = ""
    @State private var logging: LogTarget?
    @State private var deleting: Person?

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }
    private var matches: [Friend] {
        guard !trimmed.isEmpty else { return [] }
        return admin.friends.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }.prefix(5).map { $0 }
    }

    var body: some View {
        List {
            Section {
                TextField("Who did you see or talk to?", text: $query, prompt: Text.dsPrompt("Who did you see or talk to?"))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .onSubmit(logTyped)
                ForEach(matches) { f in
                    Button { log(f) } label: { FriendRow(friend: f) }.buttonStyle(.plain)
                }
                if !trimmed.isEmpty, PeopleScreenDedupe.existing(trimmed, in: admin.friends) == nil {
                    Button(action: logTyped) {
                        HStack(spacing: DS.Space.sm) {
                            DSIconBadge(symbol: "plus", color: DS.Palette.area(.people))
                            ListRow(title: "Log time with \u{201C}\(trimmed)\u{201D}", subtitle: "New person")
                        }
                    }
                    .buttonStyle(.plain)
                }
            } footer: { if query.isEmpty && admin.friends.isEmpty { Text("Type a name and press return to log a hangout, call or text.") } }
            .listRowBackground(DS.Palette.surface)

            if trimmed.isEmpty {
                CatchUpSection()   // friends you're seeing less than usual
                if !admin.birthdays.isEmpty {
                    Section {
                        ForEach(admin.birthdays, id: \.self) { b in birthdayRow(b) }
                    } header: { SectionHeader(title: "Upcoming birthdays") }
                    .listRowBackground(DS.Palette.surface)
                }
                let due = PeopleScreenDedupe.reachOut(admin.friends, shownInCatchUp: Set(SocialNudgeStore.shared.nudges.prefix(PeopleScreenDedupe.catchUpLimit).map(\.personId)))   // each person once per screen
                if !due.isEmpty {
                    Section {
                        ForEach(due) { f in friendRow(f) }
                    } header: { SectionHeader(title: "Reach out") }
                    .listRowBackground(DS.Palette.surface)
                }
                let rest = admin.friends.filter { !$0.due }
                Section {
                    if admin.people.isEmpty {
                        if store.hasLoaded {
                            DSEmptyState(symbol: "person.2", title: "No people yet", message: "Birthdays get a reminder the day before.",
                                         color: DS.Palette.area(.people), actionTitle: "Add someone") { showNew = true }
                        } else {
                            ForEach(0..<3, id: \.self) { _ in DSSkeleton(lines: 1).padding(.vertical, DS.Space.xs) }
                        }
                    }
                    ForEach(rest) { f in friendRow(f) }
                } header: { if !rest.isEmpty { SectionHeader(title: "In touch") } }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("People")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showNew = true } label: { Image(systemName: "plus").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }.accessibilityLabel("Add person") } }
        .sheet(item: $editing) { PersonEditor(person: $0) }
        .sheet(isPresented: $showNew) { PersonEditor(person: nil) }
        .sheet(item: $logging) { QuickLogSheet(target: $0) { query = "" } }
        .refreshable { await admin.reload() }
        .confirmationDialog("Delete this person?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { p in
            Button("Delete \u{201C}\(p.name)\u{201D}", role: .destructive) {
                deleting = nil
                Task { await admin.delete(p) }
            }
        } message: { _ in Text("This can't be undone.") }
    }

    /// Return in the search field: an exact (case-insensitive) match logs for them, otherwise a new name.
    private func logTyped() {
        guard !trimmed.isEmpty else { return }
        if let f = PeopleScreenDedupe.existing(trimmed, in: admin.friends) { log(f) }
        else { logging = LogTarget(person: trimmed, title: trimmed) }
    }

    private func log(_ f: Friend) { logging = LogTarget(person: f.id.uuidString.lowercased(), title: f.name) }

    /// "Jake · Tomorrow · turns 30" with the date chip; tap opens their page (gift ideas, notes, call or text).
    /// Long-press: a prefilled "Happy birthday" text you send yourself in Messages, or Edit.
    private func birthdayRow(_ b: Birthday) -> some View {
        let person = admin.people.first { $0.id == b.id }
        let soon = BirthdayLabels.isSoon(b.next)
        let color = soon ? DS.Palette.accent : DS.Palette.area(.people)
        return NavigationLink { PersonDetailView(personId: b.id) } label: {
            HStack(spacing: DS.Space.sm) {
                DSIconBadge(symbol: "gift", color: DS.Palette.area(.people))
                ListRow(title: b.name, subtitle: BirthdayLabels.subtitle(next: b.next, turns: b.turns)) {
                    DSChip(LifeCoding.parse(b.next)?.formatted(.dateTime.month(.abbreviated).day()) ?? b.next, color: color)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(BirthdayLabels.accessibility(name: b.name, next: b.next, turns: b.turns))
        }
        .contextMenu {
            if let url = BirthdayLabels.messageURL(phone: person?.phone, name: b.name) {
                Link(destination: url) { Label("Text happy birthday", systemImage: "message") }
            }
            if let person {
                Button("Edit", systemImage: "pencil") { editing = person }
            }
        }
    }

    private func friendRow(_ f: Friend) -> some View {
        NavigationLink { PersonDetailView(personId: f.id) } label: { FriendRow(friend: f) }
            .swipeActions(edge: .leading) {
                // Full swipe: talked today, in one gesture.
                Button("Talked today", systemImage: "checkmark") {
                    DS.Haptics.success()
                    if let p = admin.people.first(where: { $0.id == f.id }) { Task { await admin.logContact(p) } }
                }
                .tint(DS.Palette.positive)
                Button("Log", systemImage: "plus.bubble") { log(f) }.tint(DS.Palette.area(.people))
            }
            .swipeActions(edge: .trailing) {
                if let p = admin.people.first(where: { $0.id == f.id }) {
                    Button("Delete", systemImage: "trash", role: .destructive) { DS.Haptics.warning(); deleting = p }
                }
            }
            .contextMenu {
                Button("Talked today", systemImage: "checkmark") {
                    DS.Haptics.success()
                    if let p = admin.people.first(where: { $0.id == f.id }) { Task { await admin.logContact(p) } }
                }
                if let p = admin.people.first(where: { $0.id == f.id }) {
                    if let digits = p.phone?.filter({ $0.isNumber || $0 == "+" }), !digits.isEmpty {
                        if let url = URL(string: "tel:\(digits)") { Link(destination: url) { Label("Call", systemImage: "phone") } }
                        if let url = URL(string: "sms:\(digits)") { Link(destination: url) { Label("Text", systemImage: "message") } }
                        Button("Copy number", systemImage: "doc.on.doc") { UIPasteboard.general.string = p.phone }
                    }
                    Button("Edit", systemImage: "pencil") { editing = p }
                }
            }
    }
}

struct PersonEditor: View {
    @Environment(AdminStore.self) private var admin
    @Environment(\.dismiss) private var dismiss
    let person: Person?
    @State private var name = ""
    @State private var hasBirthday = false
    @State private var birthday = Date()
    @State private var notes = ""
    @State private var phone = ""
    @State private var gifts = ""
    @State private var keepInTouch = false
    @State private var every = 30
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                if let e = admin.lastError {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
                Section {
                    TextField("Name", text: $name, prompt: Text.dsPrompt("Name"))
                    TextField("Phone", text: $phone, prompt: Text.dsPrompt("Phone")).keyboardType(.phonePad).textContentType(.telephoneNumber)
                    Toggle("Birthday", isOn: $hasBirthday)
                    if hasBirthday { DatePicker("Date", selection: $birthday, in: ...Date(), displayedComponents: .date) }
                }
                .listRowBackground(DS.Palette.surface)
                Section {
                    Toggle("Keep in touch", isOn: $keepInTouch)
                    if keepInTouch { Stepper("Every \(every) days", value: $every, in: 3...180, step: 1) }
                } footer: { Text("You'll get a gentle nudge when it's been longer (if nudges are on).") }
                .listRowBackground(DS.Palette.surface)
                Section("Gift ideas") {
                    TextField("Comma separated", text: $gifts, prompt: Text.dsPrompt("Comma separated"), axis: .vertical)
                }
                .listRowBackground(DS.Palette.surface)
                Section("Notes") {
                    TextField("Notes", text: $notes, prompt: Text.dsPrompt("Notes"), axis: .vertical).lineLimit(2...6)
                }
                .listRowBackground(DS.Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle(person == nil ? "New person" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving) }
            }
            .onAppear { admin.lastError = nil; load() }
        }
    }

    private func load() {
        guard let p = person else { return }
        name = p.name
        if let b = p.birthday.flatMap(LifeCoding.parse) { hasBirthday = true; birthday = b }
        notes = p.notes ?? ""
        phone = p.phone ?? ""
        gifts = p.gifts.joined(separator: ", ")
        keepInTouch = p.contactEveryDays != nil
        every = p.contactEveryDays ?? 30
    }

    private func save() {
        let list = gifts.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !saving else { return }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines), b = hasBirthday ? birthday : nil
        let note = notes.trimmingCharacters(in: .whitespacesAndNewlines), e = keepInTouch ? every : nil, ph = phone
        guard !n.isEmpty else { return }
        saving = true
        Task {
            // Stays open with the error on failure, so nothing typed is lost.
            if await admin.savePerson(id: person?.id, name: n, birthday: b, notes: note, gifts: list, contactEvery: e, phone: ph) { DS.Haptics.success(); dismiss() }
            saving = false
        }
    }
}

// MARK: - Documents

struct DocumentsView: View {
    @Environment(AdminStore.self) private var admin
    @Environment(LifeStore.self) private var store
    @State private var editing: LifeDocument?
    @State private var showNew = false
    @State private var opening: URL?
    @State private var search = ""
    @State private var deleting: LifeDocument?

    var body: some View {
        List {
            if admin.documents.isEmpty {
                Section {
                    if store.hasLoaded {
                        DSEmptyState(symbol: "doc", title: "No documents yet", message: "Note where things are and when they expire.",
                                     actionTitle: "Add document") { showNew = true }
                    } else {
                        ForEach(0..<3, id: \.self) { _ in DSSkeleton(lines: 1).padding(.vertical, DS.Space.xs) }
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
            let shown = DocumentSearch.filter(admin.documents, query: search)
            if !search.isEmpty && shown.isEmpty && !admin.documents.isEmpty {
                Section {
                    DSEmptyState(symbol: "magnifyingglass", title: "No matches", message: "Nothing matches \u{201C}\(search)\u{201D}.", compact: true)
                }
                .listRowBackground(DS.Palette.surface)
            }
            // Categories A-Z with "Other" last; expired and expiring-soon documents first in each.
            let groups = DocumentGroups.groups(shown)
            ForEach(groups, id: \.category) { group in
                Section {
                    ForEach(group.documents) { d in docRow(d) }
                } header: { SectionHeader(title: group.category) }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Documents")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Search documents")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showNew = true } label: { Image(systemName: "plus").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }.accessibilityLabel("Add document") } }
        .sheet(item: $editing) { DocumentEditor(document: $0) }
        .sheet(isPresented: $showNew) { DocumentEditor(document: nil) }
        .refreshable { await admin.reload() }
        .confirmationDialog("Delete this document?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { d in
            Button("Delete \u{201C}\(d.title)\u{201D}", role: .destructive) {
                deleting = nil
                Task { await admin.delete(d) }
            }
        } message: { d in Text(d.filePath != nil ? "Its saved file is deleted too." : "This can't be undone.") }
    }

    private func docRow(_ d: LifeDocument) -> some View {
        // By whole days: a document that expires today is still good today (it used to read "Expired" from midnight).
        let status = DocumentExpiry.status(d.expiresAt)
        let expired = status.isExpired
        let soon = status.needsAttention && !expired
        let place = d.locationNote?.nilIfBlank
        return Button { editing = d } label: {
            HStack(spacing: DS.Space.sm) {
                DSIconBadge(symbol: d.filePath == nil ? "doc" : "doc.richtext", color: expired ? DS.Palette.critical : soon ? DS.Palette.warning : DS.Palette.accent)
                // Where it is wraps to the detail line; the expiry is the one status chip.
                ListRow(title: d.title, subtitle: place ?? status.line()) {
                    if let chip = status.chip() {
                        if expired { DSChip(urgency: .urgent, text: chip) }
                        else if soon { DSChip(urgency: .attention, text: chip) }
                        else { DSChip(chip) }
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DocumentExpiry.accessibilityLabel(title: d.title, status: status, place: place))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Edit")
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { DS.Haptics.warning(); deleting = d }
        }
        .swipeActions(edge: .leading) {
            if d.filePath != nil {
                Button("Open", systemImage: "arrow.up.forward.square") {
                    Task { if let url = await admin.fileURL(d) { _ = await UIApplication.shared.open(url) } }
                }
                .tint(DS.Palette.accent)
            }
        }
        .contextMenu {
            if d.filePath != nil {
                Button("Open file", systemImage: "arrow.up.forward.square") {
                    Task { if let url = await admin.fileURL(d) { _ = await UIApplication.shared.open(url) } }
                }
            }
            if let place = d.locationNote, !place.isEmpty {
                Button("Copy where it is", systemImage: "doc.on.doc") { UIPasteboard.general.string = place }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = d }
        }
    }
}

private struct DocumentEditor: View {
    @Environment(AdminStore.self) private var admin
    @Environment(\.dismiss) private var dismiss
    let document: LifeDocument?
    @State private var title = ""
    @State private var category = ""
    @State private var location = ""
    @State private var hasExpiry = false
    @State private var expires = Date().addingTimeInterval(365 * 86_400)
    @State private var notes = ""
    @State private var item: PhotosPickerItem?
    @State private var file: Data?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                if let e = admin.lastError {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
                Section {
                    TextField("Title (e.g. Passport)", text: $title, prompt: Text.dsPrompt("Title (e.g. Passport)"))
                    TextField("Category (id, insurance, car…)", text: $category, prompt: Text.dsPrompt("Category (id, insurance, car…)")).textInputAutocapitalization(.never)
                    TextField("Where is it?", text: $location, prompt: Text.dsPrompt("Where is it?"))
                    Toggle("Expires", isOn: $hasExpiry)
                    if hasExpiry { DatePicker("On", selection: $expires, displayedComponents: .date) }
                } footer: { Text("A reminder comes 30 days before it expires.") }
                .listRowBackground(DS.Palette.surface)
                Section {
                    PhotosPicker(selection: $item, matching: .images) {
                        Label(file == nil ? (document?.filePath == nil ? "Attach a photo" : "Replace photo") : "Photo attached", systemImage: "paperclip")
                    }
                    TextField("Notes", text: $notes, prompt: Text.dsPrompt("Notes"), axis: .vertical)
                } footer: { Text("Files go to your private documents bucket and open through a 10-minute link.") }
                .listRowBackground(DS.Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle(document == nil ? "New document" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || saving) }
            }
            .onAppear { admin.lastError = nil; load() }
            .onChange(of: item) { _, new in Task { await loadFile(new) } }
        }
    }

    private func load() {
        guard let d = document else { return }
        title = d.title
        category = d.category ?? ""
        location = d.locationNote ?? ""
        notes = d.notes ?? ""
        if let e = d.expiresAt.flatMap(LifeCoding.parse) { hasExpiry = true; expires = e }
    }

    private func loadFile(_ new: PhotosPickerItem?) async {
        guard let data = try? await new?.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
        file = img.jpegData(compressionQuality: 0.75)
    }

    private func save() {
        guard !saving else { return }
        let ws = CharacterSet.whitespacesAndNewlines
        let t = title.trimmingCharacters(in: ws), c = category.trimmingCharacters(in: ws), l = location.trimmingCharacters(in: ws)
        let e = hasExpiry ? expires : nil, n = notes.trimmingCharacters(in: ws), f = file
        guard !t.isEmpty else { return }
        saving = true
        Task {
            if await admin.saveDocument(existing: document, title: t, category: c, location: l, expires: e, notes: n, file: f) { DS.Haptics.success(); dismiss() }
            saving = false
        }
    }
}

// MARK: - Shopping lists

struct ShoppingListView: View {
    @Environment(LifeStore.self) private var store
    let area: Area
    @State private var list = "Groceries"
    @State private var newItem = ""
    @FocusState private var addFocused: Bool

    private var lists: [String] {
        Array(Set(store.items(in: area).map(Admin.list) + ["Groceries"])).sorted()
    }

    var body: some View {
        let items = store.items(in: area).filter { Admin.list(of: $0) == list }
        let open = items.filter { !$0.isDone }
        let done = items.filter(\.isDone)
        List {
            Section {
                TextField("Add to \(list)", text: $newItem, prompt: Text.dsPrompt("Add to \(list)"))
                    .focused($addFocused)
                    .autocorrectionDisabled()   // Return must not swap the typed text for a suggestion
                    .submitLabel(.done)
                    .onSubmit(add)
            }
            .listRowBackground(DS.Palette.surface)
            if items.isEmpty {
                Section {
                    DSEmptyState(symbol: "cart", title: "\(list) is empty", actionTitle: "Add an item") { addFocused = true }
                }
                .listRowBackground(DS.Palette.surface)
            }
            Section {
                ForEach(open) { item in
                    Button {
                        DS.Haptics.tap()
                        Task { await store.setDone(item, true) }
                    } label: { ListRow(title: item.title, symbol: "circle", accent: DS.Palette.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityHint("Marks it as in the cart")
                    .swipeActions(edge: .leading) {
                        Button("Got it", systemImage: "checkmark") { DS.Haptics.tap(); Task { await store.setDone(item, true) } }
                            .tint(DS.Palette.positive)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) { Task { await store.delete(item) } }
                    }
                }
            } header: { if !open.isEmpty { SectionHeader(title: "To get · \(open.count)") } }
            .listRowBackground(DS.Palette.surface)
            if !done.isEmpty {
                Section {
                    ForEach(done) { item in
                        Button { Task { await store.setDone(item, false) } } label: {
                            ListRow(title: item.title, symbol: "checkmark.circle.fill", accent: DS.Palette.positive, isDone: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Puts it back on the list")
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) { Task { await store.delete(item) } }
                        }
                    }
                    Button("Clear checked") { Task { for i in done { await store.delete(i) } } }
                        .buttonStyle(.dsQuiet(size: .small))
                } header: { SectionHeader(title: "In the cart") }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(list)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("List", selection: $list) { ForEach(lists, id: \.self) { Text($0).tag($0) } }
                    Button("New list", systemImage: "plus") { list = "List \(lists.count + 1)" }
                    ShareLink(item: Admin.shareText(list: list, items: open)) { Label("Share list", systemImage: "square.and.arrow.up") }
                } label: { Image(systemName: "ellipsis").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }
                .accessibilityLabel("List options")
            }
        }
    }

    private func add() {
        let t = newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        newItem = ""
        guard !t.isEmpty else { return }
        let l = list
        Task {
            let ok = await store.perform { repo in
                let _: Item = try await repo.createItem(areaId: area.id, title: t, data: .object(["list": .string(l), "shared": .bool(true)]))
            }
            if !ok, newItem.isEmpty { newItem = t }   // put it back so it isn't lost
            await store.reload(["items"])
        }
    }
}

// MARK: - Travel + packing

struct TravelView: View {
    @Environment(LifeStore.self) private var store
    let area: Area
    @State private var showNew = false

    var body: some View {
        let trips = store.items(in: area).filter { $0.parentId == nil }
            .sorted { ($0.data["start"]?.string ?? "") > ($1.data["start"]?.string ?? "") }
        List {
            if trips.isEmpty {
                Section {
                    DSEmptyState(symbol: "airplane", title: "No trips yet", message: "Plan a trip and pack from a reusable list.",
                                 actionTitle: "New trip") { showNew = true }
                }
                .listRowBackground(DS.Palette.surface)
            }
            Section {
                ForEach(trips) { t in
                    NavigationLink { TripView(area: area, trip: t) } label: {
                        let packed = store.children(of: t)
                        let done = packed.filter(\.isDone).count
                        HStack(spacing: DS.Space.sm) {
                            DSIconBadge(symbol: "airplane", color: DS.Palette.area(for: area))
                            ListRow(title: t.title, subtitle: tripDates(t)) {
                                if !packed.isEmpty {
                                    DSChip("\(done)/\(packed.count) packed", symbol: done == packed.count ? "checkmark" : nil,
                                           color: done == packed.count ? DS.Palette.positive : DS.Palette.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Travel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showNew = true } label: { Image(systemName: "plus").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }.accessibilityLabel("New trip") } }
        .sheet(isPresented: $showNew) { NewTripSheet(area: area) }
    }

    private func tripDates(_ t: Item) -> String? {
        guard let s = t.data["start"]?.string.flatMap(LifeCoding.parse) else { return t.data["destination"]?.string }
        let e = t.data["end"]?.string.flatMap(LifeCoding.parse)
        return [s.formatted(date: .abbreviated, time: .omitted), e?.formatted(date: .abbreviated, time: .omitted)].compactMap { $0 }.joined(separator: " – ")
    }
}

private struct NewTripSheet: View {
    @Environment(LifeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let area: Area
    @State private var destination = ""
    @State private var start = Date().addingTimeInterval(7 * 86_400)
    @State private var end = Date().addingTimeInterval(10 * 86_400)
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                if failed, let e = store.lastError {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
                Section {
                    TextField("Destination", text: $destination, prompt: Text.dsPrompt("Destination"))
                    DatePicker("From", selection: $start, displayedComponents: .date)
                    DatePicker("To", selection: $end, in: start..., displayedComponents: .date)
                }
                .listRowBackground(DS.Palette.surface)
            }
            .onChange(of: start) { _, new in if end < new { end = new } }   // moving From past To drags To along
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("New trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let d = destination.trimmingCharacters(in: .whitespacesAndNewlines), s = start, e = max(end, start)
                        guard !saving, !d.isEmpty else { return }
                        saving = true
                        Task {
                            let ok = await store.perform { repo in
                                let _: Item = try await repo.createItem(areaId: area.id, title: d, dueDate: s, data: .object([
                                    "destination": .string(d), "start": .string(LifeCoding.dayString(s)), "end": .string(LifeCoding.dayString(e)),
                                ]))
                            }
                            saving = false
                            // Stays open with the error on failure, so the destination isn't lost.
                            guard ok else { failed = true; return }
                            await store.reload(["items"])
                            DS.Haptics.success()
                            dismiss()
                        }
                    }
                    .disabled(destination.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct TripView: View {
    @Environment(LifeStore.self) private var store
    let area: Area
    let trip: Item
    @State private var newThing = ""
    @State private var templateName = ""
    @State private var showSaveTemplate = false

    private var current: Area { store.area(area.id) ?? area }

    var body: some View {
        let packing = store.children(of: trip)
        List {
            Section {
                TextField("Add to packing list", text: $newThing, prompt: Text.dsPrompt("Add to packing list"))
                    .autocorrectionDisabled()   // Return must not swap the typed text for a suggestion
                    .submitLabel(.done)
                    .onSubmit {
                        let t = newThing
                        newThing = ""
                        Task { await store.addItem(to: current, title: t, parent: trip) }
                    }
            }
            .listRowBackground(DS.Palette.surface)
            Section {
                ForEach(packing.sorted { !$0.isDone && $1.isDone }) { p in
                    Button { DS.Haptics.tap(); Task { await store.setDone(p, !p.isDone) } } label: {
                        ListRow(title: p.title, symbol: p.isDone ? "checkmark.circle.fill" : "circle",
                                accent: p.isDone ? DS.Palette.positive : DS.Palette.secondary, isDone: p.isDone)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(p.title)
                    .accessibilityValue(p.isDone ? "Packed" : "Not packed")
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) { Task { await store.delete(p) } }
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    SectionHeader(title: packing.isEmpty ? "Packing list" : "Packing · \(packing.filter(\.isDone).count)/\(packing.count)")
                    if !packing.isEmpty {
                        DSProgressBar(progress: Double(packing.filter(\.isDone).count) / Double(packing.count), color: DS.Palette.area(for: current))
                            .padding(.horizontal, DS.Space.xs)
                    }
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(trip.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    let templates = Admin.templates(current)
                    ForEach(templates.keys.sorted(), id: \.self) { name in
                        Button("Add “\(name)” list") { addTemplate(templates[name] ?? [], existing: packing) }
                    }
                    if !packing.isEmpty { Button("Save as reusable list", systemImage: "square.and.arrow.down") { showSaveTemplate = true } }
                } label: { Image(systemName: "ellipsis").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }
                .accessibilityLabel("Packing list options")
            }
        }
        .alert("Name this packing list", isPresented: $showSaveTemplate) {
            TextField("e.g. Weekend", text: $templateName, prompt: Text.dsPrompt("e.g. Weekend"))
            Button("Save") { saveTemplate(packing.map(\.title)) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func addTemplate(_ things: [String], existing: [Item]) {
        let have = Set(existing.map { $0.title.lowercased() })
        Task { for t in things where !have.contains(t.lowercased()) { await store.addItem(to: current, title: t, parent: trip) } }
    }

    private func saveTemplate(_ titles: [String]) {
        let name = templateName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        var all = current.config["packing_templates"]?.object ?? [:]
        all[name] = .of(titles)
        Task { await store.updateArea(current, ["config": current.config.setting("packing_templates", .object(all))]) }
        templateName = ""
    }
}

/// Opens a life-admin area (Shopping, Travel), creating it on first use.
struct AdminAreaHost<Content: View>: View {
    @Environment(LifeStore.self) private var store
    let name: String
    let icon: String
    @ViewBuilder let content: (Area) -> Content
    @State private var area: Area?

    var body: some View {
        Group {
            if let area = store.area(area?.id) ?? area { content(area) } else {
                // Skeleton while the area is found or created, instead of a lone spinner.
                ScrollView { DSSkeleton(lines: 4).dsCard().padding(DS.Space.m) }.dsScreen()
            }
        }
        .task { if area == nil { area = await store.adminArea(named: name, icon: icon) } }
    }
}
