import Foundation
#if canImport(Security)
import Security
#endif

// Widget / Control / Shortcut taps that change data go through a small queue shared by the app and the
// widget extension (App Group file, or the shared keychain when sideloading gave no App Group).
// The intent enqueues the action and patches the snapshot so the widget shows it at once; the app sends
// queued actions to Supabase right away when it can, and again on launch / foreground. Every action has
// an id, the queue ignores ids it has seen, and each Supabase write is idempotent, so retries never
// duplicate anything.

/// One queued change from a widget, Control or Shortcut.
struct WidgetAction: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case completeTask, completeReminder, snoozeReminder, logHabit, addWater, logExpense
    }

    var id: String
    var kind: Kind
    /// Item / reminder / habit UUID.
    var target: String? = nil
    /// Water in ml, or the expense amount.
    var amount: Double? = nil
    /// Snooze until (fixed when the action is made, so a retry snoozes to the same time).
    var until: Date? = nil
    var category: String? = nil
    var note: String? = nil
    var createdAt: Date
    /// Failed sends so far (dropped after `PendingActionList.maxAttempts`).
    var attempts: Int = 0

    /// Completing, logging a habit and snoozing are "set a state" actions: a second one for the same
    /// target while the first is still queued adds nothing (a newer snooze replaces the older one).
    var isStateChange: Bool { kind == .completeTask || kind == .completeReminder || kind == .logHabit || kind == .snoozeReminder }
}

/// The queue's contents, as pure value logic (tested in PendingActionQueueTests).
struct PendingActionList: Codable, Equatable, Sendable {
    /// Not yet confirmed by Supabase, in the order they were made.
    var pending: [WidgetAction] = []
    /// Ids already sent (with when), so a repeated tap or retried intent is ignored.
    var applied: [String: Date] = [:]

    static let maxAttempts = 20
    /// Queued actions older than this are dropped rather than applied late (a 3-day-old snooze is wrong).
    static let maxAge: TimeInterval = 3 * 24 * 60 * 60
    /// How long sent ids are remembered.
    static let ledgerAge: TimeInterval = 7 * 24 * 60 * 60
    static let ledgerMax = 300

    /// Adds `action` unless it was seen before. Returns true if the queue changed.
    @discardableResult
    mutating func enqueue(_ action: WidgetAction) -> Bool {
        guard applied[action.id] == nil, !pending.contains(where: { $0.id == action.id }) else { return false }
        if action.isStateChange, let target = action.target {
            if let i = pending.firstIndex(where: { $0.kind == action.kind && $0.target == target }) {
                guard action.kind == .snoozeReminder else { return false }
                pending.remove(at: i)   // the newer snooze wins
            }
            // Completing a reminder makes a queued snooze of it pointless.
            if action.kind == .completeReminder { pending.removeAll { $0.kind == .snoozeReminder && $0.target == target } }
        }
        pending.append(action)
        return true
    }

    /// What to send, oldest first (ties keep the order they were queued in). Expired ones are left out.
    func drainOrder(now: Date = Date()) -> [WidgetAction] {
        pending.enumerated()
            .filter { now.timeIntervalSince($0.element.createdAt) <= Self.maxAge }
            .sorted { ($0.element.createdAt, $0.offset) < ($1.element.createdAt, $1.offset) }
            .map(\.element)
    }

    /// Supabase confirmed it: remove it and remember the id.
    mutating func markApplied(_ id: String, at date: Date = Date()) {
        pending.removeAll { $0.id == id }
        applied[id] = date
        prune(now: date)
    }

    /// A send failed: count it; give up after `maxAttempts` (remembered as applied so it never comes back).
    mutating func markFailed(_ id: String, at date: Date = Date()) {
        guard let i = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[i].attempts += 1
        if pending[i].attempts >= Self.maxAttempts { markApplied(id, at: date) }
    }

    /// The action can never be applied (e.g. the row was deleted): drop it without retrying.
    mutating func drop(_ id: String, at date: Date = Date()) { markApplied(id, at: date) }

    mutating func prune(now: Date = Date()) {
        pending.removeAll { now.timeIntervalSince($0.createdAt) > Self.maxAge }
        applied = applied.filter { now.timeIntervalSince($0.value) <= Self.ledgerAge }
        if applied.count > Self.ledgerMax {
            let keep = applied.sorted { $0.value > $1.value }.prefix(Self.ledgerMax)
            applied = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
    }

    /// `snapshot` with every queued action applied on top, so a fresh snapshot written from server data
    /// that doesn't include them yet still shows what you tapped.
    func overlay(_ snapshot: WidgetSnapshot, now: Date = Date()) -> WidgetSnapshot {
        drainOrder(now: now).reduce(snapshot) { $1.applied(to: $0, now: now) }
    }

    /// This month's spending with the expenses still queued (Siri, Shortcuts) counted on top, for the
    /// Budget widget's money patch after a budget load.
    func withQueuedExpenses(_ money: WidgetSnapshot.Money?, now: Date = Date(), calendar: Calendar = .current) -> WidgetSnapshot.Money? {
        guard let money else { return nil }
        return drainOrder(now: now).reduce(money) { $1.counting(in: $0, now: now, calendar: calendar) }
    }
}

extension WidgetAction {
    /// The snapshot as it will look once this action is in Supabase (optimistic widget update).
    func applied(to snapshot: WidgetSnapshot, now: Date = Date(), calendar: Calendar = .current) -> WidgetSnapshot {
        var s = snapshot
        switch kind {
        case .completeTask, .completeReminder:
            removeTask(from: &s)
        case .snoozeReminder:
            // Snoozed past today: it leaves today's list. Snoozed later today: it stays.
            let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            if let until, until >= endOfToday { removeTask(from: &s) }
            else if let until, let i = s.tasks?.firstIndex(where: { $0.id.lowercased() == target?.lowercased() }) {
                if s.tasks?[i].isOverdue == true { s.tasks?[i].isOverdue = false }
                s.tasks?[i].due = until
            }
        case .logHabit:
            // Not "!doneToday": a snapshot from yesterday can still say done, and today's tap must show.
            if let i = s.habits.firstIndex(where: { $0.id.lowercased() == target?.lowercased() }),
               !s.habits[i].isDone(at: now, snapshotUpdated: s.updated, calendar: calendar) {
                s.habits[i].doneToday = true
                s.habits[i].doneOn = now
                s.habitsLeft = max(0, s.habitsLeft - 1)
            }
        case .addWater:
            guard let amount, amount > 0 else { break }
            if var n = s.nutrition {
                if !calendar.isDate(n.day, inSameDayAs: now) { n.day = calendar.startOfDay(for: now); n.waterMl = 0; n.proteinG = nil; n.calories = nil }
                n.waterMl += amount
                s.nutrition = n
            } else {
                s.nutrition = WidgetSnapshot.NutritionToday(day: calendar.startOfDay(for: now), waterMl: amount, waterGoalMl: nil)
            }
        case .logExpense:
            // The Budget widget counts it at once (this month's numbers only; nothing while Money is locked,
            // when the snapshot has no money). The app's next budget load replaces it with the server's total.
            s.money = s.money.map { counting(in: $0, now: now, calendar: calendar) }
        }
        return s
    }

    /// `m` with this queued expense counted once (a snapshot that already counted it, e.g. the saved copy a
    /// full write starts from, is left as is). Only for this month's numbers.
    func counting(in m: WidgetSnapshot.Money, now: Date = Date(), calendar: Calendar = .current) -> WidgetSnapshot.Money {
        guard kind == .logExpense, let amount, amount > 0, amount.isFinite,
              m.isCurrent(at: now, calendar: calendar), m.isCurrent(at: createdAt, calendar: calendar),
              !(m.queued ?? []).contains(id) else { return m }
        var out = m
        out.spent += amount
        out.queued = (m.queued ?? []) + [id]
        return out
    }

    private func removeTask(from s: inout WidgetSnapshot) {
        guard let target, let i = s.tasks?.firstIndex(where: { $0.id.lowercased() == target.lowercased() }),
              let t = s.tasks?.remove(at: i) else { return }
        switch t.kind {
        case .reminder:
            if t.isOverdue {
                s.overdue = max(0, s.overdue - 1)
                s.remindersOverdue = s.remindersOverdue.map { max(0, $0 - 1) }
            } else {
                s.remindersDue = max(0, s.remindersDue - 1)
            }
        case .item: if t.isOverdue { s.overdue = max(0, s.overdue - 1) } else { s.dueToday = max(0, s.dueToday - 1) }
        }
    }
}

extension WidgetSnapshot {
    /// Id for a widget button whose tap should count once per rendering *and day*: the snapshot plus the
    /// day of `now`. A snapshot the app hasn't rewritten can still be on screen the next day, and the same
    /// button there (the first glass, today's habit) is a new tap, not a repeat the ledger should swallow.
    func dailyActionId(_ kind: String, _ parts: [String], now: Date, calendar: Calendar = .current) -> String {
        ([kind] + parts + [String(Int(calendar.startOfDay(for: now).timeIntervalSince1970)),
                           String(Int(updated.timeIntervalSince1970))]).joined(separator: ":")
    }
}

// Tolerant decoding: a queue written by another build (older without `attempts`, or newer with a kind
// this build doesn't know) must not fail as a whole. A failed decode reads as an empty queue, and the next
// save would then wipe the pending taps and the sent-ids ledger that stops double-applies.
extension WidgetAction {
    private enum Keys: String, CodingKey { case id, kind, target, amount, until, category, note, createdAt, attempts }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(id: try c.decode(String.self, forKey: .id), kind: try c.decode(Kind.self, forKey: .kind),
                  target: try c.decodeIfPresent(String.self, forKey: .target),
                  amount: try c.decodeIfPresent(Double.self, forKey: .amount),
                  until: try c.decodeIfPresent(Date.self, forKey: .until),
                  category: try c.decodeIfPresent(String.self, forKey: .category),
                  note: try c.decodeIfPresent(String.self, forKey: .note),
                  createdAt: try c.decode(Date.self, forKey: .createdAt),
                  attempts: (try? c.decodeIfPresent(Int.self, forKey: .attempts)) ?? 0)
    }
}

extension PendingActionList {
    private enum Keys: String, CodingKey { case pending, applied }
    /// One queued action, or nil if it can't be read by this build (dropped, the rest are kept).
    private struct LossyAction: Decodable {
        let action: WidgetAction?
        init(from decoder: Decoder) throws { action = try? WidgetAction(from: decoder) }
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let pending = (try? c.decodeIfPresent([LossyAction].self, forKey: .pending))?.compactMap(\.action) ?? []
        let applied = (try? c.decodeIfPresent([String: Date].self, forKey: .applied)) ?? [:]
        self.init(pending: pending, applied: applied)
    }
}

/// Where the queue is kept: `widget-actions.json` in the App Group, else one shared keychain item.
enum PendingActions {
    private static var url: URL? { AppGroup.container?.appendingPathComponent("widget-actions.json") }
    private static let keychainService = "forge.widget-actions"

    static func load() -> PendingActionList {
        let data: Data?
        if let url { data = try? Data(contentsOf: url) } else { data = keychainRead() }
        guard let data else { return PendingActionList() }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return (try? d.decode(PendingActionList.self, from: data)) ?? PendingActionList()
    }

    @discardableResult
    static func save(_ list: PendingActionList) -> Bool {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        guard let data = try? e.encode(list) else { return false }
        if let url { return (try? data.write(to: url, options: .atomic)) != nil }
        return keychainWrite(data)
    }

    /// Read-modify-write under a lock so the app and the widget extension don't overwrite each other.
    @discardableResult
    static func mutate<T>(_ change: (inout PendingActionList) -> T) -> T {
        withLock {
            var list = load()
            let result = change(&list)
            save(list)
            return result
        }
    }

    /// Queues `action` and patches the saved snapshot so widgets show it right away.
    /// Returns false if the id was already seen (nothing changed).
    @discardableResult
    static func enqueue(_ action: WidgetAction) -> Bool {
        let added = mutate { $0.enqueue(action) }
        guard added else { return false }
        if let snap = WidgetSnapshot.load() {
            let patched = action.applied(to: snap)
            if patched != snap { patched.save() }
        }
        return true
    }

    // MARK: Lock (flock on a file in the App Group; in-process lock otherwise)

    private static let localLock = NSLock()

    private static func withLock<T>(_ body: () -> T) -> T {
        localLock.lock()
        defer { localLock.unlock() }
        guard let lockURL = AppGroup.container?.appendingPathComponent("widget-actions.lock") else { return body() }
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return body() }
        defer { close(fd) }
        flock(fd, LOCK_EX)
        defer { flock(fd, LOCK_UN) }
        return body()
    }

    // MARK: Keychain fallback (same `<TEAMID>.forge.shared` group as the snapshot)

    #if canImport(Security)
    private static func query(_ group: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
         kSecAttrAccount as String: "queue", kSecAttrAccessGroup as String: group]
    }
    #endif

    private static func keychainRead() -> Data? {
        #if canImport(Security)
        guard let group = SharedKeychain.accessGroup else { return nil }
        var q = query(group)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
        #else
        return nil
        #endif
    }

    private static func keychainWrite(_ data: Data) -> Bool {
        #if canImport(Security)
        guard let group = SharedKeychain.accessGroup else { return false }
        let q = query(group)
        let attrs: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        let status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        return SecItemAdd(q.merging(attrs, uniquingKeysWith: { _, new in new }) as CFDictionary, nil) == errSecSuccess
        #else
        return false
        #endif
    }
}
