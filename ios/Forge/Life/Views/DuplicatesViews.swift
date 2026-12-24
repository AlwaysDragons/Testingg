import SwiftUI

// Possible duplicates (a reminder and a to-do or season-plan task for the same work): a review list,
// a suggestion on the to-do's page, and the completion carry-over for season-task links.
// Nothing is ever deleted; you choose Link, Merge or Not the same.

@MainActor
enum DuplicateActions {
    /// Open Lawn Bros season-plan tasks from the last 30 days on (only when signed in to Lawn Bros).
    static func seasonTasks(_ lb: LawnBrosStore = .shared) -> [DuplicateFinder.SeasonTask] {
        guard lb.isSignedIn else { return [] }
        let from = LawnBrosLogic.addDays(lb.today, -30)
        return LBSeasonTask.all.filter { $0.date >= from && !lb.tasksDone.contains($0.key) }
            .map { DuplicateFinder.SeasonTask(key: $0.key, title: $0.title, date: LawnBrosLogic.date(fromDay: $0.date)) }
    }

    static func pairs(store: LifeStore, lb: LawnBrosStore = .shared) -> [DuplicateFinder.Pair] {
        DuplicateFinder.pairs(items: store.items, reminders: store.reminders, seasonTasks: seasonTasks(lb),
                              lawnBrosAreaId: store.areas.first(where: LawnBrosView.handles)?.id,
                              linkedSeasonReminders: Set(DuplicateLinks.seasonLinks().keys),
                              dismissed: DuplicateLinks.dismissed())
    }

    /// Ties the two together. A to-do link is `reminders.item_id` (finishing either finishes both, in the
    /// database); a season-task link is kept on this device and carried over by `syncSeasonLinks`.
    static func link(_ pair: DuplicateFinder.Pair, store: LifeStore) async {
        switch pair.target {
        case .item(let id):
            var fields: Row = ["item_id": .of(id)]
            if pair.reminder.areaId == nil, let item = store.items.first(where: { $0.id == id }) { fields["area_id"] = .of(item.areaId) }
            // item_id and area_id aren't Apple Reminders fields: nothing to push.
            await store.perform { try await $0.patch("reminders", id: pair.reminder.id, fields) }
            await store.reload(["reminders"])
        case .season(let key):
            DuplicateLinks.linkSeason(pair.reminder.id, to: key)
            await syncSeasonLinks(store: store)
        }
    }

    /// Link, and give both one date: the reminder's, or the other one's.
    static func merge(_ pair: DuplicateFinder.Pair, useReminderDate: Bool, store: LifeStore) async {
        await link(pair, store: store)
        if useReminderDate {
            if case .item(let id) = pair.target, let at = pair.reminder.remindAt, let item = store.items.first(where: { $0.id == id }) {
                await store.update(item, ["due_date": .of(at)])
            }
        } else if let date = pair.targetDate, let r = store.reminders.first(where: { $0.id == pair.reminder.id }) {
            await store.updateReminder(r, ["remind_at": .of(date)])
        }
    }

    /// Season-task links: when one side is finished, finish the other (once; reopening isn't carried over).
    static func syncSeasonLinks(store: LifeStore, lb: LawnBrosStore = .shared) async {
        for (reminderId, key) in DuplicateLinks.seasonLinks() where !DuplicateLinks.isSynced(reminderId) {
            guard let r = store.reminders.first(where: { $0.id == reminderId }),
                  let task = LBSeasonTask.all.first(where: { $0.key == key }) else { continue }
            let taskDone = lb.tasksDone.contains(key)
            switch DuplicateFinder.seasonSync(reminderDone: r.isDone, taskDone: taskDone, alreadySynced: false) {
            case .completeTask:
                lb.toggleTask(task)
                DuplicateLinks.markSynced(reminderId)
            case .completeReminder:
                await store.completeReminder(r)
                DuplicateLinks.markSynced(reminderId)
            case .none:
                if r.isDone && taskDone { DuplicateLinks.markSynced(reminderId) }
            }
        }
    }

    /// "Reminder Dec 20 · season plan task Dec 18".
    static func subtitle(_ pair: DuplicateFinder.Pair) -> String {
        let r = pair.reminder.remindAt.map { "Reminder " + ReminderDates.label($0) } ?? "Reminder, no date"
        let kind: String
        if case .season = pair.target { kind = "season plan task" } else { kind = "to-do" }
        let other = pair.targetDate.map { "\(kind) " + ReminderDates.label($0) } ?? "\(kind), no date"
        return r + " · " + other
    }
}

/// Link / Merge / Not the same for one pair (a menu, so the row has one control).
struct DuplicatePairMenu<RowLabel: View>: View {
    @Environment(LifeStore.self) private var store
    let pair: DuplicateFinder.Pair
    var onDone: () -> Void = {}
    @ViewBuilder var label: RowLabel

    var body: some View {
        Menu {
            Button("Link them", systemImage: "link") { run { await DuplicateActions.link(pair, store: store) } }
            if pair.reminder.remindAt != nil && !isSeason {
                Button("Merge, keep the reminder's date", systemImage: "arrow.triangle.merge") {
                    run { await DuplicateActions.merge(pair, useReminderDate: true, store: store) }
                }
            }
            if pair.targetDate != nil {
                Button("Merge, keep the \(isSeason ? "season plan" : "to-do") date", systemImage: "arrow.triangle.merge") {
                    run { await DuplicateActions.merge(pair, useReminderDate: false, store: store) }
                }
            }
            Divider()
            Button("Not the same", systemImage: "xmark") { DuplicateLinks.dismiss(pair); onDone() }
        } label: { label }
        .accessibilityHint("Link, merge or keep separate. Nothing is deleted.")
    }

    private var isSeason: Bool { if case .season = pair.target { return true } else { return false } }

    private func run(_ work: @escaping () async -> Void) {
        Task { await work(); DS.Haptics.success(); onDone() }
    }
}

/// Every likely duplicate, one row each.
struct DuplicateReviewView: View {
    @Environment(LifeStore.self) private var store
    @State private var refresh = 0

    var body: some View {
        let pairs = { _ = refresh; return DuplicateActions.pairs(store: store) }()
        List {
            if pairs.isEmpty {
                Section { EmptyState(symbol: "checkmark.circle", title: "No duplicates", message: "Reminders and to-dos that look like the same work show up here.") }
                    .listRowBackground(DS.Palette.surface)
            } else {
                Section {
                    ForEach(pairs) { pair in
                        DuplicatePairMenu(pair: pair, onDone: { refresh += 1 }) {
                            ListRow(title: pair.reminder.title, subtitle: "Also “\(pair.targetTitle)”\n" + DuplicateActions.subtitle(pair),
                                    symbol: "square.on.square") {
                                Image(systemName: "ellipsis.circle").foregroundStyle(DS.Palette.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("Linked ones finish together. Merge also gives both the same date. Nothing is deleted.")
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Possible duplicates")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// On a to-do's page: "Looks like the reminder …" with the same choices. Nothing when there's no match.
struct DuplicateSuggestionSection: View {
    @Environment(LifeStore.self) private var store
    let itemId: UUID
    @State private var refresh = 0

    var body: some View {
        let pair = { _ = refresh; return DuplicateActions.pairs(store: store).first { $0.target == .item(itemId) } }()
        if let pair {
            Section {
                DuplicatePairMenu(pair: pair, onDone: { refresh += 1 }) {
                    ListRow(title: "Looks like “\(pair.reminder.title)”", subtitle: DuplicateActions.subtitle(pair), symbol: "square.on.square") {
                        Image(systemName: "ellipsis.circle").foregroundStyle(DS.Palette.secondary)
                    }
                }
                .buttonStyle(.plain)
            } footer: { Text("A reminder for the same work. Link them so finishing one finishes both.") }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

/// Carries completions across season-task links whenever reminders or season tasks change.
struct DuplicateLinkSync: ViewModifier {
    @Environment(LifeStore.self) private var store

    private var key: String {
        let done = store.reminders.filter(\.isDone).count
        return "\(done)|\(LawnBrosStore.shared.tasksDone.count)|\(store.reminders.count)"
    }

    func body(content: Content) -> some View {
        content.task(id: key) {
            guard !DuplicateLinks.seasonLinks().isEmpty else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await DuplicateActions.syncSeasonLinks(store: store)
        }
    }
}

extension View {
    /// Keeps reminders and their linked season-plan tasks finished together.
    func duplicateLinkSync() -> some View { modifier(DuplicateLinkSync()) }
}
