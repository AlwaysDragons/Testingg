import Foundation

// Quick calendar edits from Today (push an event later, move it to tomorrow), the "starts in / left" labels on
// timeline rows, Today's one-line day summary, and the prefilled event for "Add to Calendar" on a concert.
// Pure, so it can be unit-tested (EventEditingTests). EventKit writes live in CalendarService+Move.swift.

/// One-tap moves for a timed calendar event (long-press on a Today row).
enum EventShift: String, CaseIterable, Sendable, Identifiable {
    case later15, later30, later60, tomorrow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .later15: return "15 min later"
        case .later30: return "30 min later"
        case .later60: return "1 hour later"
        case .tomorrow: return "Tomorrow, same time"
        }
    }

    var symbol: String {
        switch self {
        case .later15, .later30: return "clock.arrow.circlepath"
        case .later60: return "clock"
        case .tomorrow: return "sunrise"
        }
    }

    /// The new start and end. The length is kept. "Tomorrow" keeps the clock time (built from components, so a
    /// DST change overnight doesn't move it by an hour).
    static func shifted(start: Date, end: Date, _ shift: EventShift, calendar: Calendar = .current) -> (start: Date, end: Date) {
        let length = max(0, end.timeIntervalSince(start))
        let newStart: Date
        switch shift {
        case .later15: newStart = start.addingTimeInterval(15 * 60)
        case .later30: newStart = start.addingTimeInterval(30 * 60)
        case .later60: newStart = start.addingTimeInterval(60 * 60)
        case .tomorrow:
            let c = calendar.dateComponents([.hour, .minute, .second], from: start)
            let day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)) ?? start.addingTimeInterval(86_400)
            newStart = calendar.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: c.second ?? 0, of: day) ?? day
        }
        return (newStart, newStart.addingTimeInterval(length))
    }

    /// Which moves to offer: none for all-day events, read-only calendars or Lawn Bros jobs (those are edited in
    /// Lawn Bros). An event already running can only go to tomorrow (pushing it later would hide that it started).
    static func available(isAllDay: Bool, writable: Bool, start: Date, now: Date = Date()) -> [EventShift] {
        guard !isAllDay, writable else { return [] }
        return start <= now ? [.tomorrow] : allCases
    }
}

/// Short status for a timeline row: "25 min left", "Starts in 10 min", "In 1 h 5 min". Pure.
enum TimelineStatus {
    /// nil when it's more than `horizonMinutes` away or already over (the time column says enough).
    static func label(start: Date, end: Date?, now: Date, horizonMinutes: Int = 120) -> String? {
        if start <= now {
            guard let end, end > now else { return nil }
            return duration(end.timeIntervalSince(now)) + " left"
        }
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        guard minutes <= horizonMinutes else { return nil }
        if minutes <= 1 { return "Starting now" }
        return "In " + duration(start.timeIntervalSince(now))
    }

    /// "45 min", "1 h", "1 h 5 min" (rounded up to the minute, at least 1 min).
    static func duration(_ seconds: TimeInterval) -> String {
        let m = max(1, Int((seconds / 60).rounded(.up)))
        if m < 60 { return "\(m) min" }
        return "\(m / 60) h" + (m % 60 == 0 ? "" : " \(m % 60) min")
    }
}

/// One line under Now / Next: "2 events · 3 reminders · 1 to-do left today". Pure.
enum DaySummary {
    static func text(_ day: TodayLayout.Day) -> String? {
        var events = 0, reminders = 0, items = 0
        let entries = day.nowNext + day.anytime + day.later.compactMap { row -> TimelineEntry? in
            if case .entry(let e) = row { return e }
            return nil
        }
        for e in entries {
            switch e.kind {
            case .event: events += 1
            case .reminder: reminders += 1
            case .item: items += 1
            }
        }
        var parts: [String] = []
        if events > 0 { parts.append(events == 1 ? "1 event" : "\(events) events") }
        if reminders > 0 { parts.append(reminders == 1 ? "1 reminder" : "\(reminders) reminders") }
        if items > 0 { parts.append(items == 1 ? "1 to-do" : "\(items) to-dos") }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ") + " left today"
    }
}

/// A prefilled calendar event for a show ("Add to Calendar"). The system editor opens with it and you save it
/// yourself, so nothing is written without your tap. Pure.
struct ConcertCalendarDraft: Equatable, Sendable {
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var location: String
    var notes: String?

    /// Shows with a time last 3 hours by default; without one it's an all-day event on the show's day.
    static func make(_ c: Concert, calendar: Calendar = .current) -> ConcertCalendarDraft? {
        guard let noon = c.day(calendar: calendar) else { return nil }
        let day = calendar.startOfDay(for: noon)
        let location = [c.venue, c.city].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
        let notes = [c.genre, c.whyFit].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
        if let parts = c.showTime?.split(separator: ":").compactMap({ Int($0) }), parts.count >= 2,
           (0..<24).contains(parts[0]), (0..<60).contains(parts[1]),
           let start = calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day) {
            return ConcertCalendarDraft(title: c.artist, start: start, end: start.addingTimeInterval(3 * 3600), isAllDay: false,
                                        location: location, notes: notes.isEmpty ? nil : notes)
        }
        let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        return ConcertCalendarDraft(title: c.artist, start: day, end: next, isAllDay: true, location: location, notes: notes.isEmpty ? nil : notes)
    }
}
