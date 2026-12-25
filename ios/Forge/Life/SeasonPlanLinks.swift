import Foundation

// One record per Lawn Bros season task: a task can be linked to a reminder, and from then on its date
// and done state come from that reminder (shown the same in the season plan and in Reminders).
// Links live in `DuplicateLinks` (this phone) and are copied to user_settings.features["season_links"]
// so a reinstall or second phone keeps them. Pure parts here are unit-tested.

/// Linked reminders' dates ("yyyy-MM-dd"), by season-task key. Written by the link sync, read by `LBSeasonTask.all`.
enum SeasonLinkDates {
    private static let storageKey = "season.linkedDates"

    static func all(_ d: UserDefaults = .standard) -> [String: String] {
        d.dictionary(forKey: storageKey) as? [String: String] ?? [:]
    }

    static func set(_ dates: [String: String], _ d: UserDefaults = .standard) {
        guard dates != all(d) else { return }
        d.set(dates, forKey: storageKey)
    }

    static func clear(_ d: UserDefaults = .standard) { d.removeObject(forKey: storageKey) }

    /// The plan with each linked task moved to its reminder's day (its key stays the plan's), re-sorted by date.
    static func applied(_ plan: [LBSeasonTask], overrides: [String: String]) -> [LBSeasonTask] {
        guard !overrides.isEmpty else { return plan }
        let moved = plan.map { t -> LBSeasonTask in
            guard let day = overrides[t.key], day != t.date else { return t }
            var n = t
            n.planDate = t.date
            n.date = day
            return n
        }
        // Stable sort: same-day tasks keep the plan's order.
        return moved.enumerated().sorted { a, b in a.element.date == b.element.date ? a.offset < b.offset : a.element.date < b.element.date }.map(\.element)
    }

    static func applied(_ plan: [LBSeasonTask]) -> [LBSeasonTask] { applied(plan, overrides: all()) }
}

/// Matching the season plan against reminders, and what applying a match changes.
enum SeasonPlanMatcher {
    /// One proposed match: a season task, the reminder for the same work, and other copies of it.
    struct Proposal: Identifiable, Hashable, Sendable {
        var taskKey: String
        var taskTitle: String
        var taskDate: Date?
        var reminder: Reminder
        /// More open reminders that look like the same task (offered for deletion only).
        var extraReminders: [Reminder]
        /// Open to-dos that look like the same task (offered for deletion only).
        var extraItems: [Item]
        var id: String { taskKey }
        var datesDiffer: Bool {
            guard let a = taskDate, let b = reminder.remindAt else { return taskDate != nil || reminder.remindAt != nil }
            return !Calendar.current.isDate(a, inSameDayAs: b)
        }
    }

    enum DateChoice: Hashable, Sendable { case season, reminder, custom(Date) }

    /// What applying changes. Nothing is deleted unless the user confirmed the listed extras.
    struct ApplyPlan: Equatable, Sendable {
        var reminderId: UUID
        var taskKey: String
        /// New reminder time, nil when it stays.
        var newRemindAt: Date?
        var deleteReminderIds: [UUID]
        var deleteItemIds: [UUID]
    }

    static func isLawnBros(_ r: Reminder, lawnBrosAreaId: UUID?) -> Bool {
        (lawnBrosAreaId != nil && r.areaId == lawnBrosAreaId) || DuplicateFinder.isLawnBrosTitle(r.title)
    }

    /// Season tasks (open, not yet linked) matched to open Lawn Bros reminders by title. Each reminder is
    /// used once, best overlap first. Other matching reminders and to-dos are listed as extras.
    static func proposals(tasks: [DuplicateFinder.SeasonTask], reminders: [Reminder], items: [Item],
                          lawnBrosAreaId: UUID?, linked: [UUID: String]) -> [Proposal] {
        let linkedKeys = Set(linked.values)
        let open = reminders.filter {
            !$0.isDone && $0.syncStatus != "pending_delete" && ($0.repeatRule ?? "").isEmpty
                && linked[$0.id] == nil && isLawnBros($0, lawnBrosAreaId: lawnBrosAreaId)
        }
        let openItems = items.filter { !$0.isDone && !$0.isHabit && lawnBrosAreaId != nil && $0.areaId == lawnBrosAreaId }
        let candidates = tasks.filter { !linkedKeys.contains($0.key) }

        // Every (task, reminder) match with its score, best first.
        var scored: [(task: DuplicateFinder.SeasonTask, reminder: Reminder, score: Int)] = []
        for t in candidates {
            for r in open where DuplicateFinder.isLikelyDuplicate(r.title, t.title, sameArea: true) {
                scored.append((t, r, DuplicateFinder.overlap(r.title, t.title).shared))
            }
        }
        scored.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.task.key != b.task.key { return a.task.key < b.task.key }
            return a.reminder.id.uuidString < b.reminder.id.uuidString
        }
        var usedReminders = Set<UUID>(), usedTasks = Set<String>()
        var primary: [String: (DuplicateFinder.SeasonTask, Reminder)] = [:]
        for s in scored where !usedReminders.contains(s.reminder.id) && !usedTasks.contains(s.task.key) {
            usedReminders.insert(s.reminder.id)
            usedTasks.insert(s.task.key)
            primary[s.task.key] = (s.task, s.reminder)
        }
        return candidates.compactMap { t -> Proposal? in
            guard let match = primary[t.key] else { return nil }
            let task = match.0, r = match.1
            let extras = open.filter { $0.id != r.id && !usedReminders.contains($0.id) && DuplicateFinder.isLikelyDuplicate($0.title, task.title, sameArea: true) }
            let extraItems = openItems.filter { DuplicateFinder.isLikelyDuplicate($0.title, task.title, sameArea: true) }
            return Proposal(taskKey: task.key, taskTitle: task.title, taskDate: task.date, reminder: r, extraReminders: extras, extraItems: extraItems)
        }
    }

    /// The season task's day at the reminder's time of day (9 AM when the reminder has no time).
    static func seasonTime(day: Date, reminderAt: Date?, calendar: Calendar = .current) -> Date {
        let c = reminderAt.map { calendar.dateComponents([.hour, .minute], from: $0) } ?? DateComponents(hour: 9, minute: 0)
        return calendar.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: day) ?? day
    }

    static func plan(_ p: Proposal, choice: DateChoice, deleteExtras: Bool, calendar: Calendar = .current) -> ApplyPlan {
        var newAt: Date?
        switch choice {
        case .reminder: newAt = nil
        case .season: newAt = p.taskDate.map { seasonTime(day: $0, reminderAt: p.reminder.remindAt, calendar: calendar) }
        case .custom(let d): newAt = d
        }
        if let n = newAt, n == p.reminder.remindAt { newAt = nil }
        return ApplyPlan(reminderId: p.reminder.id, taskKey: p.taskKey, newRemindAt: newAt,
                         deleteReminderIds: deleteExtras ? p.extraReminders.map(\.id) : [],
                         deleteItemIds: deleteExtras ? p.extraItems.map(\.id) : [])
    }

    /// Done state between a linked reminder and its season task. The reminder is the record: when it
    /// changed since last time the task follows; when only the task changed (checked off in the season
    /// plan) the reminder follows. The first time, a finished side finishes the other.
    enum Mirror: Equatable, Sendable { case none, completeTask, reopenTask, completeReminder, reopenReminder }

    static func mirror(reminderDone: Bool, taskDone: Bool, last: Bool?) -> Mirror {
        guard reminderDone != taskDone else { return .none }
        guard let last else { return reminderDone ? .completeTask : .completeReminder }
        if reminderDone != last { return reminderDone ? .completeTask : .reopenTask }
        return taskDone ? .completeReminder : .reopenReminder
    }

    // MARK: Cloud copy (user_settings.features["season_links"])

    static let featureKey = "season_links"

    static func encode(_ links: [UUID: String]) -> String {
        let raw = Dictionary(uniqueKeysWithValues: links.map { ($0.key.uuidString.lowercased(), $0.value) })
        guard let data = try? JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys]) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    static func decode(_ s: String?) -> [UUID: String] {
        guard let data = s?.data(using: .utf8), let raw = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
        return Dictionary(raw.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
    }
}
