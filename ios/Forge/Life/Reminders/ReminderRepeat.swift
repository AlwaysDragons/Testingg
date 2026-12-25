import Foundation

/// Snoozing a repeating reminder without losing its schedule.
///
/// Snooze (or "Today/Tomorrow") moves `remind_at` to the snooze time, which is what fires. The series'
/// own slot (e.g. "Mon, Wed, Fri 7 AM") is remembered on this phone as the snooze *anchor*, so when the
/// snoozed reminder is done it moves to the next real occurrence instead of drifting (a MO/WE/FR weigh-in
/// snoozed to Saturday 9:13 AM goes to Monday 7 AM, not Monday 9:13 AM). Without an anchor (snoozed on another
/// device) a weekly reminder sitting on a day its rule doesn't list still reads as snoozed, and the rule's
/// own day logic (`SimpleRRule.next`) moves it back onto the pattern.
enum ReminderRepeat {
    private static let anchorsKey = "life.reminders.snoozeAnchors"

    // MARK: Pure rules

    /// A weekly BYDAY reminder sitting on a weekday its rule doesn't list (it was snoozed or moved).
    static func isOffPattern(rule: SimpleRRule, at: Date, calendar: Calendar = .current) -> Bool {
        rule.freq == .weekly && !rule.byDay.isEmpty && !rule.byDay.contains(calendar.component(.weekday, from: at))
    }

    /// The anchor to keep when snoozing: an existing one stays (snoozing twice keeps the series slot); else the
    /// current time when it's on the pattern; else none (an off-pattern time isn't a series slot).
    static func anchorForSnooze(rule: SimpleRRule?, current: Date?, existing: Date?, calendar: Calendar = .current) -> Date? {
        guard let rule else { return nil }
        if let existing { return existing }
        guard let current, !isOffPattern(rule: rule, at: current, calendar: calendar) else { return nil }
        return current
    }

    /// Where a repeating reminder goes when it's done: the next series occurrence after both now and the snoozed time.
    static func nextAfterDone(rule: SimpleRRule, at: Date, anchor: Date?, now: Date, calendar: Calendar = .current) -> Date {
        guard let anchor else { return rule.next(after: at, now: now, calendar: calendar) }
        return rule.next(after: anchor, now: max(now, at), calendar: calendar)
    }

    /// The series' next occurrence after the snoozed time, when the reminder is snoozed; nil when it's on schedule.
    static func nextRepeat(rule: SimpleRRule, at: Date, anchor: Date?, calendar: Calendar = .current) -> Date? {
        if let anchor {
            guard abs(anchor.timeIntervalSince(at)) >= 1 else { return nil }   // back on its slot (e.g. a snooze undone)
            return rule.next(after: anchor, now: at, calendar: calendar)
        }
        guard isOffPattern(rule: rule, at: at, calendar: calendar) else { return nil }
        return rule.next(after: at, now: at, calendar: calendar)
    }

    /// "Snoozed · next repeat Mon 7 AM", or nil for a reminder on its normal schedule.
    static func snoozeNote(rule: SimpleRRule?, at: Date?, anchor: Date?, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let rule, let at, let next = nextRepeat(rule: rule, at: at, anchor: anchor, calendar: calendar) else { return nil }
        return "Snoozed · next repeat " + ReminderDates.label(next, now: now, calendar: calendar)
    }

    // MARK: This phone's anchors

    static func anchor(_ id: UUID, defaults: UserDefaults = .standard) -> Date? {
        (defaults.dictionary(forKey: anchorsKey)?[id.uuidString] as? Double).map { Date(timeIntervalSince1970: $0) }
    }

    static func setAnchor(_ date: Date?, for id: UUID, defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: anchorsKey) ?? [:]
        if let date { all[id.uuidString] = date.timeIntervalSince1970 } else { all.removeValue(forKey: id.uuidString) }
        defaults.set(all, forKey: anchorsKey)
    }

    // MARK: Using them

    /// Call before snoozing a reminder: remembers its series slot (repeating reminders only).
    static func rememberBeforeSnooze(_ r: Reminder, calendar: Calendar = .current) {
        guard let rule = SimpleRRule(r.repeatRule) else { return }
        setAnchor(anchorForSnooze(rule: rule, current: r.remindAt, existing: anchor(r.id), calendar: calendar), for: r.id)
    }

    /// The next occurrence for a repeating reminder marked done (uses and keeps this phone's anchor; call `didComplete` after saving).
    static func nextAfterDone(_ r: Reminder, rule: SimpleRRule, at: Date, now: Date = Date(), calendar: Calendar = .current) -> Date {
        nextAfterDone(rule: rule, at: at, anchor: anchor(r.id), now: now, calendar: calendar)
    }

    static func didComplete(_ r: Reminder) { setAnchor(nil, for: r.id) }

    /// "Snoozed · next repeat Mon 7 AM" for a reminder row.
    static func snoozeNote(_ r: Reminder, now: Date = Date(), calendar: Calendar = .current) -> String? {
        snoozeNote(rule: SimpleRRule(r.repeatRule), at: r.remindAt, anchor: anchor(r.id), now: now, calendar: calendar)
    }

    /// Bookkeeping for notification and widget actions on a reminder ("done", "snooze10", "snooze60", "tomorrow").
    static func noteAction(_ action: String, reminder r: Reminder) {
        guard SimpleRRule(r.repeatRule) != nil else { return }
        switch action {
        case "done": didComplete(r)
        case "snooze10", "snooze60", "tomorrow": rememberBeforeSnooze(r)
        default: break
        }
    }
}
