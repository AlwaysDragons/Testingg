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
        let linked = Set(DuplicateLinks.seasonLinks().values)   // a linked task already has its reminder
        return LBSeasonTask.all.filter { $0.date >= from && !lb.tasksDone.contains($0.key) && !linked.contains($0.key) }
            .map { DuplicateFinder.SeasonTask(key: $0.key, title: $0.title, date: LawnBrosLogic.date(fromDay: $0.date)) }
    }

    static func pairs(store: LifeStore, lb: LawnBrosStore = .shared) -> [DuplicateFinder.Pair] {
        let tasks = seasonTasks(lb)
        let lawnBrosAreaId = store.areas.first(where: LawnBrosView.handles)?.id
        let linked = Set(DuplicateLinks.seasonLinks().keys)
        let dismissed = DuplicateLinks.dismissed()
        // Today asks on every redraw (each minute, each tap); the match compares every reminder with
        // every to-do, so it reruns only when one of its inputs changed.
        var h = Hasher()
        h.combine(store.items)
        h.combine(store.reminders)
        h.combine(tasks)
        h.combine(lawnBrosAreaId)
        h.combine(linked)
        h.combine(dismissed)
        let key = h.finalize()
        if let memo, memo.key == key { return memo.pairs }
        let result = DuplicateFinder.pairs(items: store.items, reminders: store.reminders, seasonTasks: tasks,
                                           lawnBrosAreaId: lawnBrosAreaId, linkedSeasonReminders: linked, dismissed: dismissed)
        memo = (key, result)
        return result
    }
    private static var memo: (key: Int, pairs: [DuplicateFinder.Pair])?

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

    /// Season-task links: the reminder is the record. Its date becomes the task's date, and done state is
    /// mirrored both ways (`SeasonPlanMatcher.mirror`). Links are also copied to user_settings.features.
    static func syncSeasonLinks(store: LifeStore, lb: LawnBrosStore = .shared) async {
        adoptCloudLinks(store: store)
        var dates: [String: String] = [:]
        for (reminderId, key) in DuplicateLinks.seasonLinks() {
            guard let r = store.reminders.first(where: { $0.id == reminderId }), r.syncStatus != "pending_delete",
                  let task = LBSeasonTask.plan.first(where: { $0.key == key }) else { continue }
            if let at = r.remindAt { dates[key] = LawnBrosLogic.day(at) }
            let taskDone = lb.tasksDone.contains(key)
            switch SeasonPlanMatcher.mirror(reminderDone: r.isDone, taskDone: taskDone, last: DuplicateLinks.lastState(reminderId)) {
            case .completeTask, .reopenTask:
                lb.toggleTask(task)
                DuplicateLinks.setLastState(reminderId, r.isDone)
            case .completeReminder:
                await store.completeReminder(r)
                DuplicateLinks.setLastState(reminderId, true)
            case .reopenReminder:
                await store.reopenReminder(r)
                DuplicateLinks.setLastState(reminderId, false)
            case .none:
                DuplicateLinks.setLastState(reminderId, r.isDone)
            }
        }
        SeasonLinkDates.set(dates)
        await pushCloudLinks(store: store)
    }

    /// Links saved on another device (user_settings.features["season_links"]).
    static func adoptCloudLinks(store: LifeStore) {
        let cloud = SeasonPlanMatcher.decode(store.settings?.features[SeasonPlanMatcher.featureKey]?.string)
        if !cloud.isEmpty { DuplicateLinks.merge(cloud) }
    }

    /// Copies this phone's links to user_settings.features when they differ (signed out: phone only).
    static func pushCloudLinks(store: LifeStore) async {
        guard let s = store.settings else { return }
        let local = DuplicateLinks.seasonLinks()
        guard !local.isEmpty, SeasonPlanMatcher.decode(s.features[SeasonPlanMatcher.featureKey]?.string) != local else { return }
        await store.updateSettings(["features": s.features.setting(SeasonPlanMatcher.featureKey, .string(SeasonPlanMatcher.encode(local)))])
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
            if LawnBrosStore.shared.isSignedIn {
                Section {
                    NavigationLink { SeasonPlanReviewView() } label: {
                        ListRow(title: "Season plan vs Reminders", subtitle: "Pick one date per task and link them", symbol: "leaf")
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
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
        let linked = DuplicateLinks.seasonLinks()
        let state = store.reminders.filter { linked[$0.id] != nil }
            .map { "\($0.id.uuidString.prefix(6))\($0.isDone ? 1 : 0)\(Int($0.remindAt?.timeIntervalSince1970 ?? 0))" }.sorted().joined()
        let done = LawnBrosStore.shared.tasksDone.sorted().joined().hashValue
        return "\(state)|\(done)|\(store.reminders.count)|\(linked.count)"
    }

    func body(content: Content) -> some View {
        content.task(id: key) {
            guard !DuplicateLinks.seasonLinks().isEmpty
                    || store.settings?.features[SeasonPlanMatcher.featureKey]?.string != nil else { return }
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
