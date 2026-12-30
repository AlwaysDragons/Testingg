import EventKit
import Foundation

/// The next 3 weeks for the assistant (AI round 3), sent with each chat message after the usual phone context:
/// calendar events by day with their [ev-…] ids, repeating events collapsed to one line, reminders, work shifts
/// and Lawn Bros jobs beyond this week. Built on the phone (calendar data never leaves it otherwise) and squeezed
/// to fit what's left of the 12,000-character cap. Pure; the gathering is in `ChatAheadSource`.
enum AheadContext {
    struct Event: Equatable, Sendable {
        var shortId: String
        var title: String
        var start: Date
        var end: Date
        var isAllDay: Bool
        var calendar: String
    }

    struct Line: Equatable, Sendable {
        var day: Date
        var text: String
    }

    /// How much detail fits: the first that fits the limit is used.
    struct Detail: Equatable, Sendable {
        var days: Int
        var titleMax: Int
        var calendars: Bool
        var ids: Bool

        static let steps: [Detail] = [
            Detail(days: 21, titleMax: 40, calendars: true, ids: true),
            Detail(days: 21, titleMax: 28, calendars: false, ids: true),
            Detail(days: 14, titleMax: 28, calendars: false, ids: true),
            Detail(days: 21, titleMax: 22, calendars: false, ids: false),
            Detail(days: 10, titleMax: 22, calendars: false, ids: false),
        ]
    }

    /// Events repeating this often (same title and times) are collapsed into one "Repeating" line.
    static let repeatMin = 3

    static func line(events: [Event], reminders: [Line], shifts: [Event], jobs: [Line],
                     now: Date = Date(), calendar: Calendar = .current, limit: Int = 6000) -> String? {
        guard limit > 80 else { return nil }
        var last: String?
        for d in Detail.steps {
            guard let s = build(events: events, reminders: reminders, shifts: shifts, jobs: jobs, now: now, calendar: calendar, detail: d) else { return nil }
            if s.count <= limit { return s }
            last = s
        }
        guard let s = last else { return nil }
        return String(s.prefix(limit - 1)) + "…"
    }

    static func build(events allEvents: [Event], reminders allReminders: [Line], shifts allShifts: [Event], jobs allJobs: [Line],
                      now: Date, calendar: Calendar, detail: Detail) -> String? {
        let from = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let to = calendar.date(byAdding: .day, value: detail.days, to: from) ?? from
        let inRange = { (d: Date) in d >= from && d < to }

        // Each event once (a multi-day all-day event is read on every day it covers).
        var seen = Set<String>()
        let events = allEvents.filter { inRange($0.start) && seen.insert($0.shortId + "\($0.start.timeIntervalSince1970)").inserted }
            .sorted { $0.start == $1.start ? $0.title < $1.title : $0.start < $1.start }
        let reminders = allReminders.filter { inRange($0.day) }.sorted { $0.day < $1.day }
        // Shifts already listed as calendar events aren't repeated.
        let shifts = allShifts.filter { s in inRange(s.start) && !events.contains { $0.start == s.start && $0.title == s.title } }
            .sorted { $0.start < $1.start }
        let jobs = allJobs.filter { inRange($0.day) }.sorted { $0.day < $1.day }
        guard !events.isEmpty || !reminders.isEmpty || !shifts.isEmpty || !jobs.isEmpty else {
            return "Next 3 weeks: nothing in the calendar, no reminders, shifts or Lawn Bros jobs after today"
        }

        // Repeating events: same title, start and end time of day, at least `repeatMin` times.
        func key(_ e: Event) -> String {
            let c = calendar.dateComponents([.hour, .minute], from: e.start)
            let m = Int(e.end.timeIntervalSince(e.start) / 60)
            return "\(e.title.lowercased())|\(e.isAllDay)|\(c.hour ?? 0):\(c.minute ?? 0)|\(m)"
        }
        var groups: [String: [Event]] = [:]
        var order: [String] = []
        for e in events {
            let k = key(e)
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(e)
        }
        let repeating = order.filter { (groups[$0]?.count ?? 0) >= repeatMin }
        let repeatingKeys = Set(repeating)

        func title(_ t: String) -> String {
            let one = t.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            return one.count > detail.titleMax ? String(one.prefix(detail.titleMax - 1)) + "…" : one
        }
        func cal(_ e: Event) -> String { detail.calendars && !e.calendar.isEmpty ? " (\(String(e.calendar.prefix(16))))" : "" }
        func id(_ e: Event) -> String { detail.ids ? " [\(e.shortId)]" : "" }
        func when(_ e: Event) -> String {
            if e.isAllDay {
                let lastDay = calendar.date(byAdding: .second, value: -1, to: e.end) ?? e.end
                return calendar.isDate(lastDay, inSameDayAs: e.start) ? "all day" : "all day through \(shortDate(lastDay, calendar))"
            }
            return "\(clock(e.start, calendar))-\(clock(e.end, calendar))"
        }

        var sections: [String] = []
        let label = "\(shortDate(from, calendar)) – \(shortDate(calendar.date(byAdding: .day, value: -1, to: to) ?? to, calendar))"
        sections.append("Next 3 weeks (\(label); check these before scheduling" + (detail.ids ? "; [ev-…] ids for calendar changes" : "") + ")")

        // Events by day.
        let single = events.filter { !repeatingKeys.contains(key($0)) }
        var days: [String] = []
        var i = 0
        while i < single.count {
            let day = single[i].start
            var items: [String] = []
            while i < single.count, calendar.isDate(single[i].start, inSameDayAs: day) {
                let e = single[i]
                items.append("\(when(e)) \(title(e.title))\(cal(e))\(id(e))")
                i += 1
            }
            days.append("\(dayLabel(day, calendar)): " + items.joined(separator: "; "))
        }
        if !days.isEmpty { sections.append("Events: " + days.joined(separator: " | ")) }

        // Repeating events, one line each.
        let rep = repeating.compactMap { k -> String? in
            guard let list = groups[k], let first = list.first else { return nil }
            let dates = dateList(list.map(\.start), calendar)
            let ids = detail.ids ? " [" + list.map(\.shortId).joined(separator: ", ") + "]" : ""
            return "\(title(first.title)) \(when(first))\(cal(first)) on \(dates)\(ids)"
        }
        if !rep.isEmpty { sections.append("Repeating: " + rep.joined(separator: "; ")) }

        if !reminders.isEmpty {
            sections.append("Reminders: " + reminders.map { "\(dayLabel($0.day, calendar)) \(title($0.text))" }.joined(separator: "; "))
        }
        if !shifts.isEmpty {
            sections.append("Work shifts: " + shifts.map { "\(dayLabel($0.start, calendar)) \(clock($0.start, calendar))-\(clock($0.end, calendar)) \(title($0.title))" }.joined(separator: "; "))
        }
        if !jobs.isEmpty {
            sections.append("Lawn Bros jobs after this week: " + jobs.map(\.text).joined(separator: "; "))
        }
        return sections.joined(separator: ". ")
    }

    // MARK: Formatting (fixed English formats: the assistant reads them)

    /// "8 AM", "8:30 PM".
    static func clock(_ d: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: d)
        let h = c.hour ?? 0, m = c.minute ?? 0
        let h12 = h % 12 == 0 ? 12 : h % 12
        let ampm = h < 12 ? "AM" : "PM"
        return m == 0 ? "\(h12) \(ampm)" : "\(h12):" + String(format: "%02d", m) + " " + ampm
    }

    /// "Tue Dec 30".
    static func dayLabel(_ d: Date, _ calendar: Calendar) -> String {
        formatter("EEE MMM d", calendar).string(from: d)
    }

    /// "Dec 30".
    static func shortDate(_ d: Date, _ calendar: Calendar) -> String {
        formatter("MMM d", calendar).string(from: d)
    }

    /// "Jan 6, 8, 13, Feb 2" (the month only when it changes).
    static func dateList(_ dates: [Date], _ calendar: Calendar) -> String {
        var out: [String] = []
        var lastMonth = -1
        for d in dates.sorted() {
            let c = calendar.dateComponents([.month, .day], from: d)
            if c.month != lastMonth {
                out.append(shortDate(d, calendar))
                lastMonth = c.month ?? -1
            } else {
                out.append("\(c.day ?? 0)")
            }
        }
        return out.joined(separator: ", ")
    }

    private static func formatter(_ format: String, _ calendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = format
        return f
    }

    /// The reminders after today and within `days`, as lines ("9 AM Pay rent"; no time for all-day ones).
    static func reminderLines(_ reminders: [Reminder], now: Date = Date(), calendar: Calendar = .current, days: Int = 21) -> [Line] {
        let from = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let to = calendar.date(byAdding: .day, value: days, to: from) ?? from
        return reminders.compactMap { r -> Line? in
            guard !r.isDone, r.syncStatus != "pending_delete", let at = r.remindAt, at >= from, at < to else { return nil }
            let text = ReminderDates.isDateOnly(r, calendar: calendar) ? r.title : "\(clock(at, calendar)) \(r.title)"
            return Line(day: at, text: text)
        }
    }
}

/// Reads the next 3 weeks from EventKit, the reminders, the YMCA pay calendar and Lawn Bros, on this phone.
@MainActor
enum ChatAheadSource {
    static let days = 21

    static func line(store: LifeStore, calendar: CalendarService, areaLock: AreaLock?, limit: Int, now: Date = Date()) -> String? {
        let cal = Calendar.current
        let from = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now
        let to = cal.date(byAdding: .day, value: days, to: from) ?? from
        let events = store.isEnabled(.calendar) && calendar.authorized ? calendar.aheadEvents(from: from, to: to) : []
        return AheadContext.line(events: events, reminders: AheadContext.reminderLines(store.reminders, now: now, days: days),
                                 shifts: shifts(from: from, to: to), jobs: jobs(store: store, areaLock: areaLock, now: now),
                                 now: now, limit: limit)
    }

    /// Work shifts from the pay calendar (same keywords as YMCA pay); empty without Calendar access.
    private static func shifts(from: Date, to: Date) -> [AheadContext.Event] {
        let settings = PaySettings.decode(UserDefaults.standard.string(forKey: PaySettings.storageKey) ?? "")
        let raw = PayCalendar.events(from: from, to: to, calendarId: settings.calendarId)
        return PaycheckLogic.shifts(raw, settings: settings).map {
            AheadContext.Event(shortId: "", title: $0.title, start: $0.start, end: $0.end, isAllDay: false, calendar: "")
        }
    }

    /// Lawn Bros jobs 7–21 days out (this week's are in the Lawn Bros block), with their ids; none while locked.
    private static func jobs(store: LifeStore, areaLock: AreaLock?, now: Date) -> [AheadContext.Line] {
        let lb = LawnBrosStore.shared
        guard lb.isSignedIn else { return [] }
        if let a = LawnBrosToday.area(store.areas), !(areaLock?.isOpen(a) ?? !AreaLock.isLocked(a)) { return [] }
        let today = LawnBrosLogic.day(now)
        let weekEnd = LawnBrosLogic.addDays(today, 6)
        let last = LawnBrosLogic.addDays(today, days)
        return lb.jobs.filter { $0.isActive && $0.date > weekEnd && $0.date <= last }.sorted(by: LawnBrosLogic.byTime).compactMap { j in
            guard let day = LawnBrosLogic.date(fromDay: j.date) else { return nil }
            var s = "[\(j.id)] \(LawnBrosContext.shortDay(j.date))"
            if !j.time.isEmpty { s += " " + LawnBrosLogic.timeLabel(j.time) }
            s += " " + (j.customer.isEmpty ? "customer?" : j.customer)
            if !j.service.isEmpty { s += " " + j.service }
            if j.price > 0 { s += " " + LawnBrosLogic.quoteMoney(j.price) }
            return AheadContext.Line(day: day, text: s)
        }
    }
}

extension CalendarService {
    /// Shown calendars' events in [from, to) in one EventKit read, with the same ids as Today (`CalendarShortId`).
    func aheadEvents(from: Date, to: Date) -> [AheadContext.Event] {
        guard authorized else { return [] }
        let shown = calendars.filter { !hidden.contains($0.calendarIdentifier) }
        guard !shown.isEmpty, to > from else { return [] }
        return eventStore.events(matching: eventStore.predicateForEvents(withStart: from, end: to, calendars: shown))
            .sorted { $0.startDate < $1.startDate }
            .map { e in
                let id = (e.eventIdentifier ?? UUID().uuidString) + "@\(Int(e.startDate.timeIntervalSince1970))"
                return AheadContext.Event(shortId: CalendarShortId.make(id), title: e.title ?? "Event", start: e.startDate, end: e.endDate,
                                          isAllDay: e.isAllDay, calendar: e.calendar?.title ?? "")
            }
    }
}

extension LifeTabs {
    /// The chat's phone context: the usual block (same as the briefing's), then the next 3 weeks with what's left
    /// of the 12,000-character cap. Briefings and widgets keep the shorter block (their requests are capped lower).
    @MainActor
    static func chatContext(store: LifeStore, calendar: CalendarService, model: AppModel, admin: AdminStore? = nil, areaLock: AreaLock? = nil) -> String? {
        var base = deviceContext(store: store, calendar: calendar, model: model, admin: admin, areaLock: areaLock)
        // Chat only (round 7): the next YMCA paycheck estimate, the same number Home shows.
        if let pay = payContextLine(store: store, areaLock: areaLock) { base = base.map { $0 + ". " + pay } ?? pay }
        let room = AgentClient.maxDeviceContext - 1500 - (base?.count ?? 0)   // 1,500 kept for the Gmail line sent first
        guard let ahead = ChatAheadSource.line(store: store, calendar: calendar, areaLock: areaLock, limit: min(6000, room)) else { return base }
        guard let base else { return ahead }
        return base + ". " + ahead
    }
}
