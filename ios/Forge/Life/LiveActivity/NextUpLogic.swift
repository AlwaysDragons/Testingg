import Foundation

// Pure decisions behind the Next up and Lawn Bros job Live Activities (unit tested).

// MARK: - Next up (event or reminder within the hour)

/// Which calendar event or timed reminder the "Next up" Live Activity counts down to. Replaces the older
/// 30-minute event-only window (EventActivityLogic stays for its tests and the shift filter rules).
enum NextUpLogic {
    struct Item: Equatable, Sendable {
        enum Source: Equatable, Sendable { case event, reminder }
        var id: String
        var title: String
        var start: Date
        /// nil for a reminder (it has only a due time).
        var end: Date?
        var location: String?
        /// Calendar title for an event, area name for a reminder ("" when none).
        var sourceTitle: String
        var colorHex: String?
        var source: Source
    }

    /// Shows from this long before the start; it ends at the start.
    static let lead: TimeInterval = 60 * 60

    /// Inside the window: after now, at most an hour ahead.
    static func inWindow(start: Date, now: Date) -> Bool {
        start > now && start <= now.addingTimeInterval(lead)
    }

    /// Events become items (timed only, not YMCA shifts: those have their own card).
    static func items(events: [EventActivityLogic.Candidate], shiftStarts: [Date]) -> [Item] {
        events
            .filter { !$0.isAllDay && $0.end > $0.start }
            .filter { e in !shiftStarts.contains { abs($0.timeIntervalSince(e.start)) < 10 * 60 } }
            .map { Item(id: $0.id, title: $0.title, start: $0.start, end: $0.end, location: $0.location,
                        sourceTitle: $0.calendarTitle, colorHex: $0.colorHex, source: .event) }
    }

    /// A reminder that can count down: open, timed, title not blank.
    struct ReminderInput: Equatable, Sendable {
        var id: String
        var title: String
        var remindAt: Date?
        var isDone: Bool
        var areaName: String
        var colorHex: String?
        /// In a Face ID-locked area: never on the Lock Screen.
        var isLocked: Bool
    }

    static func items(reminders: [ReminderInput]) -> [Item] {
        reminders.compactMap { r in
            guard !r.isDone, !r.isLocked, let at = r.remindAt else { return nil }
            let t = r.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return nil }
            return Item(id: "reminder:" + r.id, title: t, start: at, end: nil, location: nil,
                        sourceTitle: r.areaName, colorHex: r.colorHex, source: .reminder)
        }
    }

    /// Soonest start inside the window; at the same minute an event wins over a reminder, then by id.
    static func pick(_ items: [Item], now: Date = Date()) -> Item? {
        items.filter { inWindow(start: $0.start, now: now) }
            .sorted { a, b in
                if a.start != b.start { return a.start < b.start }
                if a.source != b.source { return a.source == .event }
                return a.id < b.id
            }
            .first
    }

    /// What to do with the activity on screen (by id) at `now`.
    enum Decision: Equatable {
        case endAll
        case show(Item)
    }

    static func decide(_ items: [Item], enabled: Bool, now: Date = Date()) -> Decision {
        guard enabled, let p = pick(items, now: now) else { return .endAll }
        return .show(p)
    }
}

// MARK: - Lawn Bros job timer

enum LawnJobActivityLogic {
    struct Stop: Equatable, Sendable {
        var id: String
        var firstName: String
        var timeLabel: String
        var isOpen: Bool
    }

    /// "Next: Sarah · 10:30 AM" for the first open job after `current` in today's order (jobs before it
    /// that are still open come after, wrapping); "Last job today" when nothing else is open.
    static func nextLine(_ today: [Stop], current: String) -> String {
        let others: [Stop]
        if let i = today.firstIndex(where: { $0.id == current }) {
            others = Array(today[(i + 1)...]) + Array(today[..<i])
        } else {
            others = today
        }
        let next = others.first { $0.isOpen && $0.id != current }
        return LiveActivityText.lawnNextLine(name: next?.firstName, timeLabel: next?.timeLabel)
    }

    enum Action: Equatable { case start, stop, none }

    /// A job's status changed: "in-progress" starts its timer (only when auto-start is on and it isn't
    /// already being timed); done or cancelled stops the timer if it's this job. Never sends anything.
    static func action(newStatus: String, jobId: String, runningJobId: String?, autoStart: Bool) -> Action {
        switch newStatus {
        case "in-progress":
            return autoStart && runningJobId != jobId ? .start : .none
        case "completed", "cancelled":
            return runningJobId == jobId ? .stop : .none
        default:
            return .none
        }
    }
}
