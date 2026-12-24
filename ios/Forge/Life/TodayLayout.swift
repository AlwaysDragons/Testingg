import Foundation

/// How the Today page orders the day: Now/Next, Overdue, the rest of today (with free gaps),
/// then all-day events in one small strip. Pure, so it can be unit-tested.
enum TodayLayout {
    /// One row of the "rest of today" list: an entry, or a free gap between entries.
    enum Row: Equatable, Identifiable {
        case entry(TimelineEntry)
        case free(start: Date, end: Date)

        var id: String {
            switch self {
            case .entry(let e): return e.id
            case .free(let s, _): return "free:\(Int(s.timeIntervalSince1970))"
            }
        }
    }

    struct Day: Equatable {
        /// Events running now, then the next timed entry.
        var nowNext: [TimelineEntry] = []
        /// Timed entries after "next", with free gaps between them.
        var later: [Row] = []
        /// Untimed items and date-only reminders due today.
        var anytime: [TimelineEntry] = []
        /// All-day events (holidays, school closures): shown last, collapsed.
        var allDay: [CalEvent] = []
    }

    /// - Parameter entries: `Timeline.build` output for today. Reminders and items whose time has
    ///   passed are left out (Today lists them under Overdue); events that have ended are dropped.
    static func split(_ entries: [TimelineEntry], now: Date = Date(), minFreeMinutes: Int = 30, calendar: Calendar = .current) -> Day {
        var day = Day()
        var timed: [TimelineEntry] = []
        for var e in entries {
            switch e.kind {
            case .event(let ev):
                if ev.isAllDay { day.allDay.append(ev); continue }
                if ev.end <= now { continue }
                if ev.start <= now { day.nowNext.append(e); continue }
                timed.append(e)
            case .reminder(let r):
                // A date-only reminder has no time: it's "any time today", never "12:00 AM".
                if ReminderDates.isDateOnly(r, calendar: calendar) { e.time = nil; day.anytime.append(e); continue }
                if ReminderDates.isOverdue(r, now: now, calendar: calendar) { continue }
                timed.append(e)
            case .item:
                guard let t = e.time else { day.anytime.append(e); continue }
                if t <= now { continue }
                timed.append(e)
            }
        }
        timed.sort { ($0.time ?? now) < ($1.time ?? now) }
        if let next = timed.first {
            day.nowNext.append(next)
            timed.removeFirst()
        }
        // Free gaps between the end of what's on now/next and each later entry.
        var cursor = day.nowNext.map { $0.end ?? $0.time ?? now }.max() ?? now
        cursor = max(cursor, now)
        for e in timed {
            let start = e.time ?? now
            if Int(start.timeIntervalSince(cursor) / 60) >= minFreeMinutes { day.later.append(.free(start: cursor, end: start)) }
            day.later.append(.entry(e))
            cursor = max(cursor, e.end ?? start)
        }
        return day
    }

    /// "1 h 30 min free", "45 min free".
    static func freeLabel(start: Date, end: Date) -> String {
        let m = max(0, Int(end.timeIntervalSince(start) / 60))
        let text = m >= 60 ? "\(m / 60) h" + (m % 60 == 0 ? "" : " \(m % 60) min") : "\(m) min"
        return text + " free"
    }

    /// "Christmas Eve, School closed" or "Christmas Eve and 2 more".
    static func allDayLabel(_ events: [CalEvent]) -> String {
        let titles = events.map(\.title)
        if titles.count <= 2 { return titles.joined(separator: ", ") }
        return titles[0] + " and \(titles.count - 1) more"
    }

    // MARK: Check-ins

    /// Which check-in to offer now: morning 5 AM-noon, evening from 5 PM. nil in between and late at night.
    static func checkinType(now: Date = Date(), calendar: Calendar = .current) -> String? {
        switch calendar.component(.hour, from: now) {
        case 5..<12: return "morning"
        case 17..<24: return "evening"
        default: return nil
        }
    }

    // MARK: Moving overdue reminders

    /// "Today": a date-only reminder becomes today (still date-only); a timed one keeps its time
    /// of day if that's still ahead, otherwise the next free slot.
    static func moveToToday(_ at: Date, now: Date = Date(), calendar: Calendar = .current) -> Date {
        if ReminderDates.isDateOnly(at, calendar: calendar) { return calendar.startOfDay(for: now) }
        let c = calendar.dateComponents([.hour, .minute], from: at)
        if let same = calendar.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: now), same > now { return same }
        return ReminderDates.keepTimed(ReminderDefaults.nextSlot(after: now, calendar: calendar), calendar: calendar)
    }

    /// "Tomorrow": the same time of day tomorrow (date-only stays date-only).
    static func moveToTomorrow(_ at: Date, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        if ReminderDates.isDateOnly(at, calendar: calendar) { return tomorrow }
        let c = calendar.dateComponents([.hour, .minute], from: at)
        return calendar.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: tomorrow) ?? tomorrow
    }

    /// "Next week": the same time of day seven days from today.
    static func moveToNextWeek(_ at: Date, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let base = calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(7 * 86_400)
        if ReminderDates.isDateOnly(at, calendar: calendar) { return base }
        let c = calendar.dateComponents([.hour, .minute], from: at)
        return calendar.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: base) ?? base
    }

    // MARK: Bulk moves for overdue to-dos

    /// Today's Overdue menu: move every overdue to-do to today or tomorrow, or drop its due date.
    enum BulkMove: String, CaseIterable, Sendable {
        case today, tomorrow, clearDate
    }

    /// The new due date for each to-do (nil = no due date). Items without a due date are skipped. Pure.
    static func bulkDue(_ items: [Item], _ move: BulkMove, now: Date = Date(), calendar: Calendar = .current) -> [(id: UUID, due: Date?)] {
        items.compactMap { i -> (id: UUID, due: Date?)? in
            guard let due = i.dueDate else { return nil }
            switch move {
            case .today: return (id: i.id, due: Optional(moveToToday(due, now: now, calendar: calendar)))
            case .tomorrow: return (id: i.id, due: Optional(moveToTomorrow(due, now: now, calendar: calendar)))
            case .clearDate: return (id: i.id, due: nil)
            }
        }
    }

    /// "Later today": three hours from now, on the hour (at most 11 PM), else tomorrow morning.
    static func laterToday(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let target = now.addingTimeInterval(3 * 3600)
        let comps = calendar.dateComponents([.year, .month, .day, .hour], from: target)
        let rounded = calendar.date(from: comps) ?? target
        if calendar.isDate(rounded, inSameDayAs: now), calendar.component(.hour, from: rounded) <= 23, rounded > now { return ReminderDates.keepTimed(rounded, calendar: calendar) }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }
}

/// "Bros: mow Smith yard" → the Lawn Bros area. A title prefix before ":" that names an area
/// (whole word, case-insensitive). Only ever a suggestion: nothing is reassigned without a confirm.
enum AreaPrefix {
    static func prefix(of title: String) -> String? {
        guard let colon = title.firstIndex(of: ":") else { return nil }
        let p = title[..<colon].trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty, p.count <= 24, !p.contains(" ") || p.split(separator: " ").count <= 3 else { return nil }
        return p
    }

    /// The one area whose name contains the prefix as a word ("Bros" → "Lawn Bros"). nil if none or ambiguous.
    static func area(for title: String, in areas: [Area]) -> Area? {
        guard let p = prefix(of: title)?.lowercased() else { return nil }
        let matches = areas.filter { a in
            let words = a.name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            return a.name.lowercased() == p || words.contains(p)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// The title without its prefix when the reminder is already in that area (the area chip shows it).
    static func displayTitle(_ title: String, area: Area?) -> String {
        guard let area, let p = prefix(of: title), let colon = title.firstIndex(of: ":") else { return title }
        let words = area.name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard area.name.lowercased() == p.lowercased() || words.contains(p.lowercased()) else { return title }
        let rest = title[title.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? title : rest
    }
}
