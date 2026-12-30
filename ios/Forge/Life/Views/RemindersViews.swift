import SwiftUI
import EventKit
import UIKit
import UserNotifications

/// Reminders grouped Overdue / Today / Upcoming / Done. Tap the circle to finish one; swipe right for
/// Done, left for Snooze and Delete, each with Undo. Quick add with a bell toggle.
struct RemindersView: View {
    @Environment(LifeStore.self) private var store
    @Environment(ReminderSync.self) private var sync
    @Environment(AreaLock.self) private var areaLock
    @State private var newTitle = ""
    @State private var notify = true
    @State private var editing: Reminder?
    @State private var undo = ReminderUndo()
    @State private var reviewIds: OverdueQueue?
    @State private var prefixOffer: PrefixOffer?
    @FocusState private var addFocused: Bool
    @State private var search = ""
    /// Area ids whose "Bros:"-style offer you dismissed (comma-separated, this device).
    @AppStorage("reminders.prefixOfferDismissed") private var dismissedOffers = ""

    var body: some View {
        let groups = store.reminderGroups()
        // Reminders in Face ID-locked areas stay hidden until the area is unlocked; deletes waiting on Undo too.
        let locked = Set(store.areas.filter { !areaLock.isOpen($0) }.map(\.id))
        let hidden = undo.hiddenIds
        let shown: ([Reminder]) -> [Reminder] = { list in
            list.filter { r in !hidden.contains(r.id) && (r.areaId.map { !locked.contains($0) } ?? true) && ReminderSearch.matches(r, query: search) }
        }
        let overdue = shown(groups.overdue), today = shown(groups.today), upcoming = shown(groups.upcoming), done = shown(groups.done)
        List {
            Section {
                HStack {
                    TextField("New reminder", text: $newTitle, prompt: Text.dsPrompt("New reminder"))
                        .focused($addFocused)
                        .autocorrectionDisabled()   // Return must not swap the typed text for a suggestion
                        .submitLabel(.done)
                        .onSubmit(add)
                    Button { notify.toggle() } label: {
                        Image(systemName: notify ? "bell" : "bell.slash")
                            .font(DS.Typo.body.weight(DS.symbolWeight))
                            .foregroundStyle(notify ? DS.Palette.accent : DS.Palette.secondary)
                            .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(notify ? "Notify on" : "Notify off")
                    .accessibilityHint("Turns the alert for new reminders on or off")
                }
            } footer: {
                // Live preview of what the typed line means ("call Sam fri 5pm", "trash out every tuesday").
                if let d = typedDraft, let at = d.date {
                    Text("Will remind: " + ([ReminderDates.label(at), SimpleRRule(d.repeatRule)?.label].compactMap { $0 }.joined(separator: " · ")))
                } else {
                    Text("Will remind: \(ReminderDates.label(ReminderDefaults.nextSlot())) unless you type a time (\"fri 5pm\", \"every monday\"). Tap a reminder to change it.")
                }
            }
            .listRowBackground(DS.Palette.surface)

            ConflictBannerSection(reminders: overdue + today + upcoming)   // reminders during a shift / class / event
            if let offer = currentOffer(overdue + today + upcoming) {
                Section {
                    Button { prefixOffer = offer } label: {
                        HStack(spacing: DS.Space.sm) {
                            DSIconBadge(symbol: offer.area.symbol, color: DS.Palette.area(for: offer.area))
                            ListRow(title: "Add \(offer.reminders.count) to \(offer.area.name)?",
                                    subtitle: "\(offer.reminders.count == 1 ? "1 reminder starts" : "\(offer.reminders.count) reminders start") with \"\(offer.prefix):\"") {
                                DSChip("Suggested", color: DS.Palette.area(for: offer.area))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions { Button("Not now") { dismissOffer(offer.area.id) } }
                }
                .listRowBackground(DS.Palette.surface)
            }

            if overdue.isEmpty && today.isEmpty && upcoming.isEmpty && done.isEmpty {
                Section {
                    if !search.isEmpty {
                        DSEmptyState(symbol: "magnifyingglass", title: "No matching reminders", compact: true, actionTitle: "Clear search") { search = "" }
                    } else if store.hasLoaded {
                        DSEmptyState(symbol: "bell", title: "No reminders", message: "Add one, or ask the assistant.",
                                     color: DS.Palette.area(.tasks), actionTitle: "New reminder") { addFocused = true }
                    } else {
                        // First load: placeholder rows instead of a blank list.
                        ForEach(0..<3, id: \.self) { _ in DSSkeleton(lines: 1).padding(.vertical, DS.Space.xs) }
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
            if !overdue.isEmpty {
                Section {
                    ForEach(overdue) { r in ReminderRow(reminder: r) { editing = r } }
                } header: {
                    SectionHeader(title: "Overdue · \(overdue.count)", actionTitle: "Review") { reviewIds = OverdueQueue(ids: overdue.map(\.id)) }
                }
                .listRowBackground(DS.Palette.surface)
            }
            section("Today", today)
            // Upcoming by day ("Tomorrow", "Friday · Jan 1", "Later"), so the week reads at a glance.
            ForEach(UpcomingGroups.group(upcoming)) { g in section(g.title, g.reminders) }
            section("Done", Array(done.prefix(20)))
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Reminders")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Search reminders")
        .refreshable {
            await store.reload(["reminders"])
            await sync.sync()
        }
        .environment(undo)
        // Undo lives in the solid bottom dock, so rows never show through it.
        .dsBottomDock(isPresented: undo.pending != nil) { UndoBar(undo: undo) }
        .animation(DS.Motion.spring, value: undo.pending?.id)
        .sheet(item: $editing) { ReminderEditor(reminder: $0) }
        .sheet(item: $reviewIds) { OverdueReviewSheet(ids: $0.ids) }
        .confirmationDialog(prefixOffer.map { "Add \($0.reminders.count) reminders to \($0.area.name)?" } ?? "",
                            isPresented: Binding(get: { prefixOffer != nil }, set: { if !$0 { prefixOffer = nil } }),
                            titleVisibility: .visible, presenting: prefixOffer) { offer in
            Button("Add to \(offer.area.name)") {
                Task {
                    if await store.assignArea(offer.reminders, to: offer.area) { DS.Haptics.success() }
                }
            }
            Button("Not now", role: .cancel) {}
        } message: { offer in
            Text("Only reminders whose title starts with \"\(offer.prefix):\" and have no area. Titles stay as they are.")
        }
        .onDisappear { Task { await undo.commit() } }
        .onAppear { undo.store = store }
    }

    @ViewBuilder
    private func section(_ title: String, _ reminders: [Reminder]) -> some View {
        if !reminders.isEmpty {
            Section {
                ForEach(reminders) { r in ReminderRow(reminder: r) { editing = r } }
            } header: { SectionHeader(title: title) }
            .listRowBackground(DS.Palette.surface)
        }
    }

    /// The largest group of open, area-less reminders whose title prefix names an area.
    private func currentOffer(_ open: [Reminder]) -> PrefixOffer? {
        let dismissed = Set(dismissedOffers.split(separator: ",").map(String.init))
        var byArea: [UUID: (Area, String, [Reminder])] = [:]
        for r in open where r.areaId == nil {
            guard let area = AreaPrefix.area(for: r.title, in: store.visibleAreas), let p = AreaPrefix.prefix(of: r.title),
                  !dismissed.contains(area.id.uuidString) else { continue }
            byArea[area.id, default: (area, p, [])].2.append(r)
        }
        guard let best = byArea.values.max(by: { $0.2.count < $1.2.count }) else { return nil }
        return PrefixOffer(area: best.0, prefix: best.1, reminders: best.2)
    }

    private func dismissOffer(_ id: UUID) {
        var set = Set(dismissedOffers.split(separator: ",").map(String.init))
        set.insert(id.uuidString)
        dismissedOffers = set.sorted().joined(separator: ",")
    }

    /// The typed line read as a reminder (title, day/time, repeat), refreshed as you type.
    private var typedDraft: QuickAddDraft? { QuickAddParser.reminderDraft(newTitle) }

    private func add() {
        let typed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }   // Return on an empty field shouldn't prompt for notifications
        let draft = QuickAddParser.reminderDraft(typed)
        let title = draft?.title ?? typed
        newTitle = ""
        let mode = notify ? (store.settings?.defaultNotifyMode == "none" ? "app" : store.settings?.defaultNotifyMode ?? "app") : "none"
        Task {
            if mode == "app" { await NotificationScheduler.shared.requestPermission() }
            // A typed day/time wins; else the next slot, always timed (12:00 AM would read as date-only).
            let at = draft?.date ?? ReminderDates.keepTimed(ReminderDefaults.nextSlot())
            if !(await store.createReminder(title: title, at: at, notifyMode: mode, repeatRule: draft?.repeatRule)), newTitle.isEmpty { newTitle = typed }
        }
    }
}

/// "12 reminders start with "Bros:" → add them to Lawn Bros?"
struct PrefixOffer: Identifiable {
    var area: Area
    var prefix: String
    var reminders: [Reminder]
    var id: UUID { area.id }
}

/// The overdue reminders to step through, fixed when the review opens.
struct OverdueQueue: Identifiable {
    let id = UUID()
    let ids: [UUID]
}

// MARK: - Undo

/// The last reminder action, undoable for a few seconds. A delete waits until the Undo window
/// closes before it runs, so Undo never has to bring anything back from Apple Reminders.
@Observable
@MainActor
final class ReminderUndo {
    enum Kind: Equatable { case completed(previousAt: Date?), moved(previousAt: Date?), deleted }
    struct Pending: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let reminder: Reminder
        let kind: Kind
    }

    private(set) var pending: Pending?
    /// Reminders hidden while their delete can still be undone.
    private(set) var hiddenIds: Set<UUID> = []
    @ObservationIgnored weak var store: LifeStore?
    @ObservationIgnored private var timer: Task<Void, Never>?
    private static let window: UInt64 = 5_000_000_000

    func complete(_ r: Reminder, store: LifeStore) {
        DS.Haptics.success()
        show(Pending(message: SimpleRRule(r.repeatRule) == nil ? "Done" : "Done · moved to next time", reminder: r, kind: .completed(previousAt: r.remindAt)), store: store)
        Task { await store.completeReminder(r) }
    }

    func move(_ r: Reminder, to date: Date, store: LifeStore) {
        DS.Haptics.tap()
        show(Pending(message: "Moved to \(ReminderDates.label(date))", reminder: r, kind: .moved(previousAt: r.remindAt)), store: store)
        Task { await store.snooze(r, until: date) }
    }

    func delete(_ r: Reminder, store: LifeStore) {
        DS.Haptics.warning()
        hiddenIds.insert(r.id)
        show(Pending(message: "Deleted", reminder: r, kind: .deleted), store: store)
    }

    func undo() async {
        timer?.cancel()
        guard let p = pending, let store else { pending = nil; return }
        pending = nil
        switch p.kind {
        case .deleted:
            hiddenIds.remove(p.reminder.id)
        case .completed(let at), .moved(let at):
            await store.updateReminder(p.reminder, ["remind_at": .of(at), "completed_at": .null])
        }
        DS.Haptics.tap()
    }

    /// Ends the Undo window now: a waiting delete runs.
    func commit() async {
        timer?.cancel()
        guard let p = pending else { return }
        pending = nil
        if p.kind == .deleted, let store {
            await store.deleteReminder(p.reminder)
            hiddenIds.remove(p.reminder.id)
        }
    }

    private func show(_ p: Pending, store: LifeStore) {
        self.store = store
        let previous = pending
        timer?.cancel()
        pending = p
        // A delete still waiting runs before the next action takes the Undo slot.
        if let previous, previous.kind == .deleted {
            Task {
                await store.deleteReminder(previous.reminder)
                self.hiddenIds.remove(previous.reminder.id)
            }
        }
        timer = Task {
            try? await Task.sleep(nanoseconds: Self.window)
            guard !Task.isCancelled, self.pending?.id == p.id else { return }
            await self.commit()
        }
    }
}

/// "Done · Undo" above the bottom edge while an action can be undone.
struct UndoBar: View {
    let undo: ReminderUndo

    var body: some View {
        if let p = undo.pending {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: p.kind == .deleted ? "trash" : "checkmark.circle")
                    .font(DS.Typo.body.weight(DS.symbolWeight))
                    .foregroundStyle(p.kind == .deleted ? DS.Palette.secondary : DS.Palette.positive)
                    .accessibilityHidden(true)
                Text(p.message).font(DS.Typo.body).dsLineLimit(2)
                Spacer(minLength: DS.Space.s)
                Button("Undo") { Task { await undo.undo() } }
                    .buttonStyle(.dsQuiet(size: .small))
                    .accessibilityHint("Reverses the last change")
            }
            .padding(.leading, DS.Space.m)
            .padding(.trailing, DS.Space.xs)
            .padding(.vertical, DS.Space.xxs)
            // Raised card inside the dock (or on its own where a screen still uses a plain inset).
            .dsSurface(.raised, radius: DS.Radius.control)
            .padding(.horizontal, DS.Space.m)
            .padding(.bottom, DS.Space.s)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .animation(DS.Motion.spring, value: p.id)
            .accessibilityElement(children: .contain)
            .onAppear { UIAccessibility.post(notification: .announcement, argument: p.message) }
            .onChange(of: p.id) { _, _ in UIAccessibility.post(notification: .announcement, argument: p.message) }
        }
    }
}

// MARK: - Row

/// One reminder: a circle to finish it, the title (area prefix shown as the area instead), and a short
/// due label ("3 days late", "Today 4 PM"). Swipe right for Done, left for Snooze and Delete.
struct ReminderRow: View {
    @Environment(LifeStore.self) private var store
    @Environment(ReminderUndo.self) private var undo: ReminderUndo?
    /// People, for the yearly birthday reminder's "Text happy birthday" (optional: not every screen has it).
    @Environment(AdminStore.self) private var admin: AdminStore?
    let reminder: Reminder
    /// The timeline shows the time in its own left column instead of the trailing label.
    var timeColumn: String?
    let onTap: () -> Void
    @ScaledMetric(relativeTo: .footnote) private var timeWidth: CGFloat = 64

    init(reminder: Reminder, timeColumn: String? = nil, onTap: @escaping () -> Void) {
        self.reminder = reminder
        self.timeColumn = timeColumn
        self.onTap = onTap
    }

    var body: some View {
        let area = store.area(reminder.areaId)
        let overdue = ReminderDates.isOverdue(reminder)
        HStack(spacing: DS.Space.s) {
            if let timeColumn {
                Text(timeColumn)
                    .font(DS.Typo.caption).monospacedDigit()
                    .foregroundStyle(DS.Palette.secondary)
                    .frame(width: timeWidth, alignment: .leading)
            }
            Button(action: toggle) {
                Image(systemName: reminder.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title3.weight(DS.symbolWeight))
                    .foregroundStyle(reminder.isDone ? DS.Palette.positive : overdue ? DS.Palette.critical : DS.Palette.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(reminder.isDone ? "Mark not done" : "Mark done")
            ListRow(title: AreaPrefix.displayTitle(reminder.title, area: area), subtitle: subtitle(area), isDone: reminder.isDone) {
                if timeColumn == nil, let at = reminder.remindAt, !reminder.isDone {
                    // One status chip: red only when it's late (a problem), neutral otherwise.
                    DSChip(ReminderDates.label(at), symbol: overdue ? DSUrgency.urgent.symbol : nil,
                           color: overdue ? DS.Palette.critical : DS.Palette.secondary)
                        .fixedSize()
                        .accessibilityLabel(ReminderDates.accessibilityLabel(at))
                }
            }
            .onTapGesture(perform: onTap)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Edit")
        }
        .swipeActions(edge: .leading) {
            if reminder.isDone {
                Button("Reopen", systemImage: "arrow.uturn.backward") { Task { await store.reopenReminder(reminder) } }
            } else {
                Button("Done", systemImage: "checkmark") { complete() }
                    .tint(DS.Palette.positive)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) { delete() }
            if !reminder.isDone {
                Button("Tomorrow", systemImage: "sunrise") { move(TodayLayout.moveToTomorrow(reminder.remindAt ?? Date())) }
                    .tint(DS.Palette.accent)
                Button("1 hour", systemImage: "clock") { move(ReminderDates.keepTimed(Date().addingTimeInterval(3600))) }
                    .tint(DS.Palette.warning)
            }
        }
        .contextMenu {
            if !reminder.isDone {
                Button("Done", systemImage: "checkmark") { complete() }
                // Snooze choices fitted to the time of day, each with where it lands ("Tomorrow 9 AM").
                Section("Snooze") {
                    ForEach(SnoozeChoices.choices(at: reminder.remindAt)) { choice in
                        Button { move(choice.date) } label: {
                            Label { Text(choice.title); Text(choice.detail()) } icon: { Image(systemName: choice.symbol) }
                        }
                    }
                    Button("Pick a date…", systemImage: "calendar.badge.clock") { onTap() }
                }
            }
            // "Jake's birthday tomorrow": a Messages draft (you send it) and the gift ideas saved for them.
            if let person = admin.flatMap({ BirthdayReminder.person(for: reminder.title, in: $0.people) }) {
                Section(person.name) {
                    if let url = BirthdayLabels.messageURL(phone: person.phone, name: person.name) {
                        Link(destination: url) { Label("Text happy birthday", systemImage: "message") }
                    }
                    ForEach(person.gifts.prefix(3), id: \.self) { gift in
                        Label(gift, systemImage: "gift")
                    }
                }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { delete() }
        }
    }

    /// The area as a label ("Lawn Bros"), plus the repeat rule.
    private func subtitle(_ area: Area?) -> String? {
        // A snoozed repeating reminder says so, with when the series picks up again.
        if let snoozed = ReminderRepeat.snoozeNote(reminder) { return [area?.name, snoozed].compactMap { $0 }.joined(separator: " · ") }
        return [area?.name, SimpleRRule(reminder.repeatRule)?.label].compactMap { $0 }.joined(separator: " · ").nilIfEmpty
    }

    private func toggle() {
        if reminder.isDone {
            DS.Haptics.tap()
            Task { await store.reopenReminder(reminder) }
        } else {
            complete()
        }
    }

    private func complete() {
        if let undo { undo.complete(reminder, store: store) } else { DS.Haptics.success(); Task { await store.completeReminder(reminder) } }
    }

    private func move(_ date: Date) {
        if let undo { undo.move(reminder, to: date, store: store) } else { Task { await store.snooze(reminder, until: date) } }
    }

    private func delete() {
        if let undo { undo.delete(reminder, store: store) } else { Task { await store.deleteReminder(reminder) } }
    }
}

// MARK: - Review overdue

/// Steps through overdue reminders one at a time: Done, Today, Tomorrow, Pick date, or Delete (confirmed).
struct OverdueReviewSheet: View {
    @Environment(LifeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let ids: [UUID]
    @State private var handled: Set<UUID> = []
    @State private var picking = false
    @State private var pickDate = Date()
    @State private var confirmDelete = false
    @State private var busy = false

    private var queue: [Reminder] {
        ids.compactMap { id in store.reminders.first { $0.id == id } }
            .filter { ReminderDates.isOpen($0) && !handled.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                if let r = queue.first {
                    card(r)
                } else {
                    Spacer()
                    DSEmptyState(symbol: "checkmark.circle", title: "All caught up",
                                 message: handled.isEmpty ? "Nothing overdue." : "\(handled.count) reviewed.",
                                 color: DS.Palette.positive, actionTitle: "Done") { dismiss() }
                    Spacer()
                }
            }
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .dsScreen()
            .navigationTitle("Review overdue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private func card(_ r: Reminder) -> some View {
        let area = store.area(r.areaId)
        let total = handled.count + queue.count
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text("\(handled.count + 1) of \(total)").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            DSProgressBar(progress: Double(handled.count) / Double(max(total, 1)), color: DS.Palette.area(.tasks), height: 4)
        }
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.s) {
                if let area { DSIconBadge(symbol: area.symbol, color: DS.Palette.area(for: area), size: .small) }
                if let area { Text(area.name).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1) }
                Spacer(minLength: DS.Space.s)
                if let at = r.remindAt { DSChip(urgency: .urgent, text: ReminderDates.label(at)) }
            }
            Text(AreaPrefix.displayTitle(r.title, area: area)).font(DS.Typo.title).fixedSize(horizontal: false, vertical: true)
            if let notes = r.notes, !notes.isEmpty {
                Text(notes).font(DS.Typo.body).foregroundStyle(DS.Palette.secondary).lineLimit(4)
            }
        }
        .dsCard()
        if picking {
            DatePicker("New date", selection: $pickDate,
                       displayedComponents: ReminderEditor.components(hasTime: !ReminderDates.isDateOnly(r)))
                .datePickerStyle(.graphical)
            HStack {
                Button("Cancel") { picking = false }.buttonStyle(.dsQuiet)
                Spacer()
                Button("Move") {
                    let date = ReminderDates.isDateOnly(r) ? ReminderDates.dateOnly(pickDate) : ReminderDates.keepTimed(pickDate)
                    act(r) { await store.snooze(r, until: date) }
                }
                .buttonStyle(.dsPrimary(nil, size: .small))
            }
        } else {
            Spacer()
            Button("Done", systemImage: "checkmark") { act(r) { await store.completeReminder(r) }; DS.Haptics.success() }
                .buttonStyle(.dsPrimary(DS.Palette.positive))
                .disabled(busy)
            HStack(spacing: DS.Space.s) {
                Button("Today") { act(r) { await store.snooze(r, until: TodayLayout.moveToToday(r.remindAt ?? Date())) } }
                    .frame(maxWidth: .infinity)
                Button("Tomorrow") { act(r) { await store.snooze(r, until: TodayLayout.moveToTomorrow(r.remindAt ?? Date())) } }
                    .frame(maxWidth: .infinity)
                Button("Pick date") {
                    pickDate = TodayLayout.moveToTomorrow(r.remindAt ?? Date())
                    picking = true
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(DSButtonStyle(kind: .secondary, fullWidth: true))
            .disabled(busy)
            HStack {
                Button("Delete", role: .destructive) { confirmDelete = true }
                    .buttonStyle(.dsQuiet(DS.Palette.critical))
                Spacer()
                Button("Skip") { handled.insert(r.id) }
                    .buttonStyle(.dsQuiet)
            }
            .frame(minHeight: DS.Layout.minTouch)
            .disabled(busy)
            .confirmationDialog("Delete \"\(r.title)\"?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { act(r) { await store.deleteReminder(r) } }
            } message: {
                Text(r.appleReminderId != nil ? "It's also deleted from Apple Reminders." : "This can't be undone.")
            }
        }
    }

    /// Runs one action, then moves to the next reminder.
    private func act(_ r: Reminder, _ work: @escaping () async -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            await work()
            if store.lastError == nil { handled.insert(r.id) }
            picking = false
            busy = false
        }
    }
}

// MARK: - Editor

/// Edit a reminder: title, day and optional time, repeat, notify mode, area, notes. Save turns on
/// once something changed; closing with unsaved edits asks first.
struct ReminderEditor: View {
    @Environment(LifeStore.self) private var store
    @Environment(CalendarService.self) private var calendarService
    @Environment(\.dismiss) private var dismiss
    let reminder: Reminder
    /// A calendar event that looks like this reminder (suggested, never merged), and a link you made.
    @State private var similarEvent: CalEvent?
    @State private var eventLink: ReminderEventLinks.EventLink?

    @State private var title = ""
    @State private var at = Date()
    @State private var hasTime = true
    @State private var repeatChoice = ""
    @State private var customFreq = SimpleRRule.Freq.weekly
    @State private var customInterval = 1
    @State private var customDays: Set<Int> = []
    @State private var mode = "app"
    @State private var areaId: UUID?
    @State private var notes = ""
    @State private var loaded = false
    @State private var saving = false
    @State private var failed = false
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var original = Snapshot()

    /// The values as loaded, to tell whether anything changed.
    private struct Snapshot: Equatable {
        var title = ""
        var at: Date?
        var rule = ""
        var mode = "app"
        var areaId: UUID?
        var notes = ""
    }

    private static let weekdaysRule = SimpleRRule(freq: .weekly, byDay: [2, 3, 4, 5, 6]).string
    private static let custom = "custom"
    private let repeats: [(String, String)] = [("", "Never"), ("FREQ=DAILY", "Every day"), (ReminderEditor.weekdaysRule, "Weekdays"),
                                               ("FREQ=WEEKLY", "Every week"), ("FREQ=MONTHLY", "Every month"), ("FREQ=YEARLY", "Every year")]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title, prompt: Text.dsPrompt("Title"), axis: .vertical)
                        .lineLimit(1...6)
                    if areaId == nil, let suggested = AreaPrefix.area(for: title, in: store.visibleAreas), let p = AreaPrefix.prefix(of: title) {
                        Button { areaId = suggested.id } label: {
                            ListRow(title: "Add to \(suggested.name)", subtitle: "The title starts with \"\(p):\"", symbol: suggested.symbol,
                                    accent: DS.Palette.area(for: suggested))
                        }
                        .buttonStyle(.plain)
                    }
                    eventLinkRow
                }
                .listRowBackground(DS.Palette.surface)

                Section {
                    DatePicker("Date", selection: $at, displayedComponents: Self.components(hasTime: hasTime))
                    Toggle("Time", isOn: $hasTime)
                    HStack(spacing: DS.Space.s) {
                        chip("Later today") { at = TodayLayout.laterToday(); hasTime = true }
                        chip("Tomorrow") { at = TodayLayout.moveToTomorrow(effectiveAt) }
                        chip("Next week") { at = TodayLayout.moveToNextWeek(effectiveAt) }
                    }
                    Picker("Repeat", selection: $repeatChoice) {
                        ForEach(repeats, id: \.0) { Text($0.1).tag($0.0) }
                        Text("Custom").tag(Self.custom)
                        if !repeatChoice.isEmpty, repeatChoice != Self.custom, !repeats.contains(where: { $0.0 == repeatChoice }) {
                            Text(SimpleRRule(repeatChoice)?.label ?? repeatChoice).tag(repeatChoice)
                        }
                    }
                    if repeatChoice == Self.custom { customRepeat }
                } header: { Text("When") } footer: {
                    Text(hasTime ? "Alerts at the time you set." : "No time: shows on that day and isn't overdue until the day ends.")
                }
                .listRowBackground(DS.Palette.surface)

                Section {
                    Picker("Notify", selection: $mode) {
                        Text("App notification").tag("app")
                        Text("Reminders app").tag("reminders_app")
                        Text("Silent").tag("none")
                    }
                    Picker("Area", selection: $areaId) {
                        Text("None").tag(UUID?.none)
                        ForEach(store.visibleAreas) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                }
                .listRowBackground(DS.Palette.surface)

                Section {
                    TextField("Add notes", text: $notes, prompt: Text.dsPrompt("Add notes"), axis: .vertical)
                        .lineLimit(2...8)
                } header: { Text("Notes") }
                .listRowBackground(DS.Palette.surface)

                Section {
                    if !reminder.isDone {
                        Button("Mark done", systemImage: "checkmark.circle") {
                            Task {
                                await store.completeReminder(reminder)
                                if store.lastError == nil { DS.Haptics.success(); dismiss() }
                            }
                        }
                        Button("Snooze 1 hour", systemImage: "clock") {
                            Task {
                                await store.snooze(reminder, until: ReminderDates.keepTimed(Date().addingTimeInterval(3600)))
                                if store.lastError == nil { dismiss() }
                            }
                        }
                    }
                    Button("Delete reminder", systemImage: "trash", role: .destructive) { confirmDelete = true }
                }
                .listRowBackground(DS.Palette.surface)

                if failed, let e = store.lastError {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(isDirty)   // swipe-down can't drop edits; Cancel asks first
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if isDirty { confirmDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(!isDirty || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
                }
            }
            .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
            .confirmationDialog("Delete this reminder?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    Task {
                        await store.deleteReminder(reminder)
                        if store.lastError == nil { dismiss() }
                    }
                }
            } message: {
                Text(reminder.appleReminderId != nil ? "It's also deleted from Apple Reminders." : "This can't be undone.")
            }
            .onChange(of: hasTime) { _, on in
                // Turning the time on for a date-only reminder starts at 9 AM, not midnight.
                if on, ReminderDates.isDateOnly(at), let nine = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: at) { at = nine }
            }
            .onAppear(perform: load)
            .task { loadEventLink() }
        }
    }

    /// A linked event opens; a similar one is offered (Link / Not the same). One control per row.
    @ViewBuilder
    private var eventLinkRow: some View {
        if let link = eventLink {
            NavigationLink { EventDetailHost(eventId: link.eventId) } label: {
                ListRow(title: link.title, subtitle: "Linked calendar event", symbol: "link")
            }
            .contextMenu {
                Button("Unlink", systemImage: "xmark") {
                    ReminderEventLinks.unlink(reminder.id)
                    eventLink = nil
                }
            }
        } else if let e = similarEvent {
            Menu {
                Button("Link to this event", systemImage: "link") {
                    let link = ReminderEventLinks.EventLink(eventId: e.id, title: e.title)
                    ReminderEventLinks.save(link, for: reminder.id)
                    eventLink = link
                    DS.Haptics.tap()
                }
                Button("Not the same", systemImage: "xmark") {
                    ReminderEventLinks.dismiss(e.id, for: reminder.id)
                    similarEvent = nil
                }
            } label: {
                ListRow(title: "Also on your calendar", subtitle: e.isAllDay ? "\(e.title) · all day" : "\(e.title) · \(ReminderDates.clock(e.start))",
                        symbol: "calendar")
            }
            .accessibilityHint("Link this reminder to the event, or dismiss the suggestion")
        }
    }

    private func loadEventLink() {
        eventLink = ReminderEventLinks.link(for: reminder.id)
        guard eventLink == nil, let at = reminder.remindAt else { return }
        similarEvent = SimilarEntries.match(reminder, events: calendarService.events(on: at))
            .flatMap { ReminderEventLinks.isDismissed($0.id, for: reminder.id) ? nil : $0 }
    }

    private var customRepeat: some View {
        Group {
            Picker("Every", selection: $customFreq) {
                Text("Day").tag(SimpleRRule.Freq.daily)
                Text("Week").tag(SimpleRRule.Freq.weekly)
                Text("Month").tag(SimpleRRule.Freq.monthly)
                Text("Year").tag(SimpleRRule.Freq.yearly)
            }
            Stepper(customInterval == 1 ? "Every \(unitName(customFreq))" : "Every \(customInterval) \(unitName(customFreq))s",
                    value: $customInterval, in: 1...99)
            if customFreq == .weekly {
                HStack(spacing: DS.Space.xs) {
                    ForEach(1...7, id: \.self) { d in
                        let on = customDays.contains(d)
                        Button {
                            if on { customDays.remove(d) } else { customDays.insert(d) }
                        } label: {
                            Text(Calendar.current.veryShortWeekdaySymbols[d - 1])
                                .font(DS.Typo.caption)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(on ? DS.Palette.primary : DS.Palette.secondary)
                                .background(on ? DS.Palette.raised : .clear, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Calendar.current.weekdaySymbols[d - 1])
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
    }

    static func components(hasTime: Bool) -> DatePickerComponents {
        hasTime ? [.date, .hourAndMinute] : [.date]
    }

    private func unitName(_ f: SimpleRRule.Freq) -> String {
        switch f { case .daily: return "day"; case .weekly: return "week"; case .monthly: return "month"; case .yearly: return "year" }
    }

    private func chip(_ label: String, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .font(DS.Typo.caption)
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)
    }

    /// What will be saved: local midnight for a date-only reminder, never midnight for a timed one.
    private var effectiveAt: Date { hasTime ? ReminderDates.keepTimed(at) : ReminderDates.dateOnly(at) }

    private var rule: String {
        guard repeatChoice == Self.custom else { return repeatChoice }
        return SimpleRRule(freq: customFreq, interval: customInterval, byDay: customFreq == .weekly ? customDays.sorted() : []).string
    }

    private var current: Snapshot {
        Snapshot(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                 at: original.at == nil && !dateChanged ? nil : effectiveAt,
                 rule: rule, mode: mode, areaId: areaId, notes: notes.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A reminder with no date stays dateless until you change the date.
    @State private var loadedAt = Date()
    @State private var loadedHasTime = true
    private var dateChanged: Bool { at != loadedAt || hasTime != loadedHasTime }

    private var isDirty: Bool { loaded && current != original }

    private func load() {
        guard !loaded else { return }   // never reset edits if the view reappears
        title = reminder.title
        let dateOnly = ReminderDates.isDateOnly(reminder)
        hasTime = !dateOnly
        loadedHasTime = !dateOnly
        let start = reminder.remindAt ?? ReminderDefaults.nextSlot()
        at = start
        loadedAt = start
        let r = reminder.repeatRule ?? ""
        var originalRule = r
        if r.isEmpty || repeats.contains(where: { $0.0 == r }) {
            repeatChoice = r
        } else if let parsed = SimpleRRule(r), parsed.string == r.uppercased().replacingOccurrences(of: "RRULE:", with: "") {
            repeatChoice = Self.custom
            customFreq = parsed.freq
            customInterval = parsed.interval
            customDays = Set(parsed.byDay)
            originalRule = parsed.string
        } else {
            repeatChoice = r   // a rule this editor can't build (e.g. with an end date) is kept as is
        }
        mode = reminder.notifyMode
        areaId = reminder.areaId
        notes = reminder.notes ?? ""
        original = Snapshot(title: reminder.title.trimmingCharacters(in: .whitespacesAndNewlines),
                            at: reminder.remindAt.map { dateOnly ? ReminderDates.dateOnly($0) : $0 },
                            rule: originalRule, mode: reminder.notifyMode, areaId: reminder.areaId,
                            notes: (reminder.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        loaded = true
    }

    private func save() async {
        guard !saving else { return }
        saving = true   // one tap, one save
        defer { saving = false }
        let now = current
        // Only what changed is written, so an untouched field (or an unusual repeat rule) is never rewritten.
        var fields: Row = [:]
        if now.title != original.title { fields["title"] = .string(now.title) }
        if now.at != original.at, let d = now.at { fields["remind_at"] = .of(d) }
        if now.rule != original.rule { fields["repeat_rule"] = now.rule.isEmpty ? .null : .string(now.rule) }
        if now.mode != original.mode { fields["notify_mode"] = .string(now.mode) }
        if now.areaId != original.areaId { fields["area_id"] = .of(now.areaId) }
        if now.notes != original.notes { fields["notes"] = now.notes.isEmpty ? .null : .string(now.notes) }
        guard !fields.isEmpty else { dismiss(); return }
        if now.mode == "app" { await NotificationScheduler.shared.requestPermission() }
        // A new time or rule set here is the series' new slot: forget a snooze anchor (an off-pattern day still reads as snoozed).
        if fields["remind_at"] != nil || fields["repeat_rule"] != nil { ReminderRepeat.setAnchor(nil, for: reminder.id) }
        await store.updateReminder(reminder, fields)
        failed = store.lastError != nil
        if !failed { DS.Haptics.success(); dismiss() }   // stays open with the error, so edits aren't lost
    }
}

/// Settings → Reminders and notifications.
struct RemindersSettingsView: View {
    @Environment(LifeStore.self) private var store
    @Environment(ReminderSync.self) private var sync
    /// iOS has notifications turned off for Forge, so the toggle alone can't deliver anything.
    @State private var systemDenied = false

    var body: some View {
        Form {
            SignInNotice()
            Section {
                Toggle("Notifications", isOn: Binding(
                    get: { store.settings?.notificationsEnabled ?? false },
                    set: { on in
                        Task {
                            if on { await NotificationScheduler.shared.requestPermission() }
                            await store.updateSettings(["notifications_enabled": .bool(on)])
                            await checkSystemPermission()
                        }
                    }))
                if systemDenied && (store.settings?.notificationsEnabled ?? false) {
                    Button("Notifications are off for Forge in iOS Settings. Open Settings") { SystemAccess.openSettings() }
                        .font(DS.Typo.caption)
                        .foregroundStyle(DS.Palette.critical)
                }
                Picker("Default for new reminders", selection: Binding(
                    get: { store.settings?.defaultNotifyMode ?? "app" },
                    set: { v in Task { await store.updateSettings(["default_notify_mode": .string(v)]) } })) {
                    Text("App notification").tag("app")
                    Text("Reminders app").tag("reminders_app")
                    Text("Silent").tag("none")
                }
                timeRow("Quiet hours start", key: "quiet_hours_start", value: store.settings?.quietHoursStart, fallback: "22:00")
                timeRow("Quiet hours end", key: "quiet_hours_end", value: store.settings?.quietHoursEnd, fallback: "07:00")
                timeRow("Daily briefing", key: "briefing_time", value: store.settings?.briefingTime, fallback: "07:30")
                if store.isEnabled(.checkins) {
                    timeRow("Morning check-in", key: "checkin_morning_time", value: store.settings?.checkinMorningTime, fallback: "08:00")
                    timeRow("Evening check-in", key: "checkin_evening_time", value: store.settings?.checkinEveningTime, fallback: "21:00")
                }
            } header: { Text("Notifications") } footer: {
                Text("Alerts that fall in quiet hours arrive when they end. Non-essential notifications stay off until you turn them on.")
            }
            .listRowBackground(DS.Palette.surface)
            .disabled(store.settings == nil)   // saved to your account: nothing to change until it's loaded

            Section {
                if !sync.authorized {
                    if SystemAccess.isDenied(.reminder) {
                        // iOS won't ask again once access was turned off: only Settings can fix it.
                        Button("Open Settings to allow Reminders") { SystemAccess.openSettings() }
                    } else {
                        Button("Connect Apple Reminders") { Task { if await sync.requestAccess() { await sync.sync() } } }
                    }
                } else {
                    ForEach(sync.lists, id: \.calendarIdentifier) { list in
                        ListSyncRow(list: list)
                    }
                    Picker("New reminders go to", selection: Binding(
                        get: { sync.defaultListId ?? "" },
                        set: { sync.defaultListId = $0.isEmpty ? nil : $0 })) {
                        Text("Default list").tag("")
                        ForEach(sync.lists, id: \.calendarIdentifier) { Text($0.title).tag($0.calendarIdentifier) }
                    }
                    if let d = sync.lastSynced {
                        LabeledContent("Last synced", value: ReminderDates.label(d))
                    }
                }
            } header: { Text("Apple Reminders") } footer: {
                Text("Chosen lists sync both ways. If both sides change, the most recent edit wins.")
            }
            .listRowBackground(DS.Palette.surface)
            if let e = sync.lastError {
                Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Reminders")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { sync.refreshLists() }
        .task { await checkSystemPermission() }
    }

    private func checkSystemPermission() async {
        systemDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    /// An optional time-of-day setting stored as a Postgres `time`.
    private func timeRow(_ label: String, key: String, value: String?, fallback: String) -> some View {
        let on = Binding(get: { value != nil },
                         set: { enabled in Task { await store.updateSettings([key: enabled ? .string(fallback + ":00") : .null]) } })
        let time = Binding(
            get: { TimeOfDay.date(from: value ?? fallback) },
            set: { d in Task { await store.updateSettings([key: .string(TimeOfDay.string(from: d))]) } })
        return VStack(alignment: .leading) {
            Toggle(label, isOn: on)
            if value != nil { DatePicker(label, selection: time, displayedComponents: .hourAndMinute).labelsHidden() }
        }
    }
}

private struct ListSyncRow: View {
    @Environment(LifeStore.self) private var store
    @Environment(ReminderSync.self) private var sync
    let list: EKCalendar

    var body: some View {
        VStack(alignment: .leading) {
            Toggle(list.title, isOn: Binding(get: { sync.isSynced(list) }, set: { sync.setList(list, synced: $0, area: sync.area(for: list)) }))
            if sync.isSynced(list) {
                Picker("Area", selection: Binding(get: { sync.area(for: list) }, set: { sync.setList(list, synced: true, area: $0) })) {
                    Text("No area").tag(UUID?.none)
                    ForEach(store.visibleAreas) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                .font(DS.Typo.caption)
            }
        }
    }
}

/// "HH:mm:ss" ↔ a Date today.
enum TimeOfDay {
    static func date(from s: String) -> Date {
        let m = QuietHours.minutes(s) ?? 0
        let cal = Calendar.current
        // Wall-clock time today (DST-safe, unlike startOfDay + seconds).
        return cal.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? cal.startOfDay(for: Date())
    }
    static func string(from d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d:00", c.hour ?? 0, c.minute ?? 0)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
