import Foundation

/// The same piece of work entered twice: a reminder and a to-do (or a Lawn Bros season-plan task)
/// with near-identical titles in the same area, often with different dates ("Test booking on 3 sites",
/// "Poo Crew offer"). Only ever suggested: nothing is deleted. Linking a reminder to a to-do sets
/// `reminders.item_id`, and the database triggers (migration 20261027000024) finish one when the other
/// is finished. A season-plan task lives on this device, so its link does too (`DuplicateLinks`).
enum DuplicateFinder {
    enum Target: Hashable, Sendable {
        case item(UUID)
        /// `LBSeasonTask.key`.
        case season(String)

        var key: String {
            switch self {
            case .item(let id): return "item:" + id.uuidString
            case .season(let k): return "season:" + k
            }
        }
    }

    /// One open season-plan task, as plain values.
    struct SeasonTask: Hashable, Sendable {
        var key: String
        var title: String
        var date: Date?
    }

    struct Pair: Identifiable, Hashable, Sendable {
        var reminder: Reminder
        var target: Target
        var targetTitle: String
        var targetDate: Date?
        var id: String { reminder.id.uuidString + "|" + target.key }
    }

    /// Leading "Bros:" / "Lawn Bros:" / "LB:" markers say where, not what.
    static func normalized(_ title: String) -> String {
        var t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["lawn bros:", "lawn bros -", "bros:", "lb:"] where t.lowercased().hasPrefix(prefix) {
            t = String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        return t
    }

    /// True when a reminder title is marked as Lawn Bros work ("Bros: …").
    static func isLawnBrosTitle(_ title: String) -> Bool {
        let t = title.lowercased().trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("bros:") || t.hasPrefix("lawn bros") || t.hasPrefix("lb:")
    }

    /// Shared meaningful words (see `SimilarEntries.tokens`) and the smaller title's word count.
    static func overlap(_ a: String, _ b: String) -> (shared: Int, smaller: Int) {
        let ta = SimilarEntries.tokens(normalized(a)), tb = SimilarEntries.tokens(normalized(b))
        return (ta.intersection(tb).count, min(ta.count, tb.count))
    }

    /// Likely the same work. In the same area: two shared words, or every word of a title of two or
    /// more words. Without a known area: three shared words, or two that are all of both titles.
    static func isLikelyDuplicate(_ a: String, _ b: String, sameArea: Bool) -> Bool {
        let o = overlap(a, b)
        guard o.smaller > 0 else { return false }
        if sameArea { return o.shared >= 2 || (o.shared == o.smaller && o.smaller >= 2) }
        return o.shared >= 3 || (o.shared >= 2 && o.shared == o.smaller)
    }

    /// Likely duplicate pairs, best match per reminder, at most one reminder per target.
    /// Skips done or repeating reminders (a repeat moves on instead of finishing), reminders already
    /// linked to something, habits, to-dos that already have a reminder, and pairs you dismissed.
    static func pairs(items: [Item], reminders: [Reminder], seasonTasks: [SeasonTask] = [], lawnBrosAreaId: UUID? = nil,
                      linkedSeasonReminders: Set<UUID> = [], dismissed: Set<String> = []) -> [Pair] {
        let open = reminders.filter {
            !$0.isDone && $0.syncStatus != "pending_delete" && ($0.repeatRule ?? "").isEmpty
                && $0.itemId == nil && !linkedSeasonReminders.contains($0.id)
        }
        let withReminder = Set(reminders.compactMap(\.itemId))
        let candidates = items.filter { !$0.isDone && !$0.isHabit && !withReminder.contains($0.id) }
        var out: [Pair] = []
        var usedTargets: Set<String> = []
        for r in open {
            var best: (pair: Pair, score: Int)?
            func consider(_ target: Target, title: String, date: Date?, sameArea: Bool) {
                let pair = Pair(reminder: r, target: target, targetTitle: title, targetDate: date)
                guard !dismissed.contains(pair.id), !usedTargets.contains(target.key),
                      isLikelyDuplicate(r.title, title, sameArea: sameArea) else { return }
                let score = overlap(r.title, title).shared
                if score > (best?.score ?? 0) { best = (pair, score) }
            }
            for item in candidates {
                let sameArea = r.areaId == item.areaId
                    || (r.areaId == nil && isLawnBrosTitle(r.title) && item.areaId == lawnBrosAreaId)
                guard sameArea || r.areaId == nil else { continue }   // different known areas: not the same work
                consider(.item(item.id), title: item.title, date: item.dueDate, sameArea: sameArea)
            }
            let lawnBrosReminder = (lawnBrosAreaId != nil && r.areaId == lawnBrosAreaId) || isLawnBrosTitle(r.title)
            if lawnBrosReminder || r.areaId == nil {
                for t in seasonTasks {
                    consider(.season(t.key), title: t.title, date: t.date, sameArea: lawnBrosReminder)
                }
            }
            if let best {
                out.append(best.pair)
                usedTargets.insert(best.pair.target.key)
            }
        }
        return out
    }

    /// Completion between a reminder and its linked season task: which side to finish now, if any.
    /// Only a completion is carried over (never a reopen), and only once per link.
    enum SeasonSync: Equatable { case none, completeReminder, completeTask }

    static func seasonSync(reminderDone: Bool, taskDone: Bool, alreadySynced: Bool) -> SeasonSync {
        guard !alreadySynced, reminderDone != taskDone else { return .none }
        return reminderDone ? .completeTask : .completeReminder
    }
}

/// Reminder ↔ season-task links and "not the same" answers, kept on this device.
enum DuplicateLinks {
    private static let seasonKey = "duplicates.seasonLinks"
    private static let syncedKey = "duplicates.seasonSynced"
    private static let dismissedKey = "duplicates.dismissed"

    static func seasonLinks(_ d: UserDefaults = .standard) -> [UUID: String] {
        let raw = d.dictionary(forKey: seasonKey) as? [String: String] ?? [:]
        return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
    }

    static func linkSeason(_ reminderId: UUID, to taskKey: String, _ d: UserDefaults = .standard) {
        var raw = d.dictionary(forKey: seasonKey) as? [String: String] ?? [:]
        raw[reminderId.uuidString] = taskKey
        d.set(raw, forKey: seasonKey)
    }

    static func isSynced(_ reminderId: UUID, _ d: UserDefaults = .standard) -> Bool {
        (d.stringArray(forKey: syncedKey) ?? []).contains(reminderId.uuidString)
    }

    static func markSynced(_ reminderId: UUID, _ d: UserDefaults = .standard) {
        var s = Set(d.stringArray(forKey: syncedKey) ?? [])
        s.insert(reminderId.uuidString)
        d.set(Array(s), forKey: syncedKey)
    }

    private static let stateKey = "duplicates.seasonState"

    /// The reminder's done state last time the link was mirrored (nil: never mirrored).
    static func lastState(_ reminderId: UUID, _ d: UserDefaults = .standard) -> Bool? {
        (d.dictionary(forKey: stateKey) as? [String: Bool])?[reminderId.uuidString]
    }

    static func setLastState(_ reminderId: UUID, _ done: Bool, _ d: UserDefaults = .standard) {
        var raw = d.dictionary(forKey: stateKey) as? [String: Bool] ?? [:]
        guard raw[reminderId.uuidString] != done else { return }
        raw[reminderId.uuidString] = done
        d.set(raw, forKey: stateKey)
    }

    /// Adds links from another device (the phone's own links win on a clash).
    static func merge(_ links: [UUID: String], _ d: UserDefaults = .standard) {
        var raw = d.dictionary(forKey: seasonKey) as? [String: String] ?? [:]
        var changed = false
        for (k, v) in links where raw[k.uuidString] == nil { raw[k.uuidString] = v; changed = true }
        if changed { d.set(raw, forKey: seasonKey) }
    }

    static func dismissed(_ d: UserDefaults = .standard) -> Set<String> { Set(d.stringArray(forKey: dismissedKey) ?? []) }

    static func dismiss(_ pair: DuplicateFinder.Pair, _ d: UserDefaults = .standard) {
        var s = dismissed(d)
        s.insert(pair.id)
        d.set(Array(s), forKey: dismissedKey)
    }

    /// Drops everything (on sign-out).
    static func clear(_ d: UserDefaults = .standard) {
        [seasonKey, syncedKey, dismissedKey, stateKey].forEach { d.removeObject(forKey: $0) }
    }
}
