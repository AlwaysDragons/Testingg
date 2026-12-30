import SwiftUI
import UIKit

// Friend tracker: type a name, press return, say what you did. People sorted by how long it's been.

/// Who a quick-log sheet is for (a typed name, or an existing person's id as text).
struct LogTarget: Identifiable, Hashable {
    let id = UUID()
    /// Sent to the database: a name (new or existing, case-insensitive) or a person id.
    let person: String
    /// Shown as the sheet title.
    let title: String
}

/// Quick log: kind, what you did, when. Return saves.
struct QuickLogSheet: View {
    @Environment(AdminStore.self) private var admin
    @Environment(\.dismiss) private var dismiss
    let target: LogTarget
    var onSaved: () -> Void = {}
    @State private var kind: Interaction.Kind = .hangout
    @State private var note = ""
    @State private var date = Date()
    @State private var saving = false
    @FocusState private var noteFocused: Bool

    private var isNew: Bool {
        let key = target.person.trimmingCharacters(in: .whitespaces).lowercased()
        return !admin.people.contains { $0.name.lowercased() == key || $0.id.uuidString.lowercased() == key }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let e = admin.lastError {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
                Section {
                    Picker("Kind", selection: $kind) {
                        ForEach(Interaction.Kind.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    TextField("What did you do?", text: $note, prompt: Text.dsPrompt("What did you do?"))
                        .autocorrectionDisabled()   // Return must not swap the typed text for a suggestion
                        .focused($noteFocused)
                        .submitLabel(.done)
                        .onSubmit(save)
                    DatePicker("When", selection: $date, in: ...Date(), displayedComponents: .date)
                } footer: {
                    if isNew { Text("New name. Saving adds \(target.title) to your people.") }
                }
                .listRowBackground(DS.Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle(target.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(saving) }
            }
            .onAppear { admin.lastError = nil; noteFocused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard !saving else { return }
        saving = true
        // A past day keeps the current time of day so ordering within a day stays natural.
        let when = Calendar.current.isDateInToday(date) ? Date() : date
        Task {
            if await admin.logInteraction(name: target.person, kind: kind, note: note, at: when) {
                DS.Haptics.success()
                onSaved()
                dismiss()
            }
            saving = false
        }
    }
}

/// One person: days since you talked, log button, history (swipe to delete), notes.
struct PersonDetailView: View {
    @Environment(AdminStore.self) private var admin
    @Environment(LifeStore.self) private var store
    let personId: UUID
    @State private var callBackSet = false
    @State private var settingCallBack = false
    @State private var history: [Interaction] = []
    @State private var loaded = false
    @State private var logging: LogTarget?
    @State private var editing: Person?

    private var friend: Friend? { admin.friends.first { $0.id == personId } }
    private var person: Person? { admin.people.first { $0.id == personId } }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    HStack(alignment: .top, spacing: DS.Space.sm) {
                        stat
                        Spacer(minLength: DS.Space.s)
                        if friend?.due == true { DSChip(urgency: .attention, text: "Reach out") }
                    }
                    // The one primary action, in the People color.
                    Button("Log time together", systemImage: "plus.bubble") { logging = target }
                        .buttonStyle(.dsPrimary(DS.Palette.area(.people)))
                }
                .padding(.vertical, DS.Space.s)
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                if !loaded {
                    ForEach(0..<2, id: \.self) { _ in DSSkeleton(lines: 1).padding(.vertical, DS.Space.xs) }
                } else if history.isEmpty {
                    DSEmptyState(symbol: "clock", title: "Nothing logged yet", message: "Log a hangout, call or text to start the timeline.",
                                 color: DS.Palette.area(.people), compact: true)
                }
                ForEach(history) { i in
                    HStack(spacing: DS.Space.sm) {
                        DSIconBadge(symbol: i.symbol, color: DS.Palette.area(.people), size: .small)
                        ListRow(title: i.summary, subtitle: i.note?.isEmpty == false ? Interaction.Kind(rawValue: i.kind)?.label : nil) {
                            RowValue(text: i.happenedAt.formatted(.dateTime.month(.abbreviated).day()))
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            history.removeAll { $0.id == i.id }
                            Task {
                                await admin.delete(i)
                                // The optimistic removal hid it; bring the timeline back if the delete failed.
                                if admin.lastError != nil { history = await admin.history(personId) }
                            }
                        }
                    }
                }
            } header: { if !history.isEmpty { SectionHeader(title: "History") } }
            .listRowBackground(DS.Palette.surface)

            // One tap to call or text (clients, friends). Shown only when a number is saved.
            if let phone = person?.phone, let digits = Self.dialable(phone) {
                Section {
                    if let url = URL(string: "tel:\(digits)") {
                        Link(destination: url) {
                            HStack(spacing: DS.Space.sm) {
                                DSIconBadge(symbol: "phone", color: DS.Palette.area(.people))
                                ListRow(title: "Call", subtitle: phone)
                            }
                        }
                        .accessibilityLabel("Call \(person?.name ?? "") at \(phone)")
                        .contextMenu {
                            Button("Copy number", systemImage: "doc.on.doc") { UIPasteboard.general.string = phone; DS.Haptics.success() }
                        }
                    }
                    if let url = URL(string: "sms:\(digits)") {
                        Link(destination: url) {
                            HStack(spacing: DS.Space.sm) {
                                DSIconBadge(symbol: "message", color: DS.Palette.area(.people))
                                ListRow(title: "Text")
                            }
                        }
                        .accessibilityLabel("Text \(person?.name ?? "")")
                    }
                    // One tap: "Call <name>" reminder tomorrow at 9:00 (uses the default notify mode).
                    Button {
                        guard !settingCallBack else { return }   // one tap, one reminder
                        settingCallBack = true
                        Task {
                            callBackSet = await store.createReminder(title: "Call \(person?.name ?? "back")", at: Self.callBackDate())
                            if callBackSet { DS.Haptics.success() }
                            settingCallBack = false
                        }
                    } label: {
                        HStack(spacing: DS.Space.sm) {
                            DSIconBadge(symbol: callBackSet ? "checkmark" : "bell", color: callBackSet ? DS.Palette.positive : DS.Palette.area(.tasks))
                            ListRow(title: callBackSet ? "Reminder set for tomorrow 9:00 AM" : "Call back tomorrow")
                        }
                    }
                    .disabled(callBackSet || settingCallBack)
                }
                .listRowBackground(DS.Palette.surface)
            }

            // Birthday (with when it's next and the age) and gift ideas, when saved.
            if let person, BirthdayLabels.birthdayText(person.birthday) != nil || !person.gifts.isEmpty {
                Section {
                    if let text = BirthdayLabels.birthdayText(person.birthday) {
                        let next = admin.birthdays.first { $0.id == person.id }
                        HStack(spacing: DS.Space.sm) {
                            DSIconBadge(symbol: "gift", color: DS.Palette.area(.people))
                            ListRow(title: text, subtitle: next.map { BirthdayLabels.subtitle(next: $0.next, turns: $0.turns) })
                        }
                        .accessibilityElement(children: .combine)
                        if let next, BirthdayLabels.isSoon(next.next), let url = BirthdayLabels.messageURL(phone: person.phone, name: person.name) {
                            Link(destination: url) {
                                HStack(spacing: DS.Space.sm) {
                                    DSIconBadge(symbol: "message", color: DS.Palette.area(.people))
                                    ListRow(title: "Text happy birthday", subtitle: "Opens Messages, you send it")
                                }
                            }
                            .accessibilityLabel("Text \(person.name) happy birthday in Messages")
                        }
                    }
                    ForEach(person.gifts, id: \.self) { gift in
                        Label(gift, systemImage: "lightbulb").font(DS.Typo.body).foregroundStyle(DS.Palette.primary)
                            .textSelection(.enabled)
                            .accessibilityLabel("Gift idea: \(gift)")
                    }
                } header: { SectionHeader(title: person.gifts.isEmpty ? "Birthday" : "Birthday and gift ideas") }
                .listRowBackground(DS.Palette.surface)
            }

            if let notes = person?.notes, !notes.isEmpty {
                Section { Text(notes).font(DS.Typo.body).textSelection(.enabled) } header: { SectionHeader(title: "Notes") }
                    .listRowBackground(DS.Palette.surface)
            }

            if let name = person?.name ?? friend?.name { PersonMemoriesSection(name: name) }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(friend?.name ?? person?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let person { ToolbarItem(placement: .topBarTrailing) { Button("Edit") { editing = person }.frame(minHeight: DS.Layout.minTouch) } }
        }
        .sheet(item: $logging) { QuickLogSheet(target: $0) }
        .sheet(item: $editing) { PersonEditor(person: $0) }
        .refreshable {
            await admin.reload()
            history = await admin.history(personId)
            loaded = true
        }
        // Reload the timeline whenever the last contact moves (a new log or a deleted newest entry).
        .task(id: friend?.lastContacted) {
            history = await admin.history(personId)
            loaded = true
        }
    }

    /// Tomorrow at 9:00 in the given calendar's time zone (DST-safe: built from components, not +24h).
    static func callBackDate(from now: Date = Date(), calendar: Calendar = .current) -> Date {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    /// "+1 (555) 010-1234" → "+15550101234"; nil when there are no digits.
    static func dialable(_ phone: String) -> String? {
        let kept = phone.filter { $0.isNumber || $0 == "+" }
        return kept.contains(where: \.isNumber) ? kept : nil
    }

    private var target: LogTarget {
        LogTarget(person: personId.uuidString.lowercased(), title: friend?.name ?? person?.name ?? "")
    }

    @ViewBuilder private var stat: some View {
        let cadence = (friend?.contactEveryDays).map { $0 == 1 ? "Keep in touch every day" : "Keep in touch every \($0) days" }
        switch friend?.daysSince {
        case nil: StatView(value: "New", label: "Nothing logged yet", secondary: cadence)
        case 0?: StatView(value: "Today", label: "Last talked", secondary: cadence)
        case let d?: StatView(value: "\(d)", label: d == 1 ? "Day since you talked" : "Days since you talked", secondary: cadence,
                              valueColor: friend?.due == true ? DS.Palette.warning : DS.Palette.area(.people))
        }
    }
}

/// A friend row: name, last thing you did and when. Due friends get one "Nd" attention chip.
struct FriendRow: View {
    let friend: Friend
    var body: some View {
        HStack(spacing: DS.Space.sm) {
            DSIconBadge(symbol: "person", color: DS.Palette.area(.people))
            ListRow(title: friend.name, subtitle: friend.subtitle) {
                if friend.due, let d = friend.daysSince {
                    DSChip(urgency: .attention, text: "\(d)d")
                        .accessibilityLabel("\(d) days since you talked, reach out")
                }
            }
        }
    }
}
