import Foundation

/// Home's "everything at a glance" card: at most five calm lines (calendar, reminders, to-dos, gym,
/// someone to reach out to). Pure: built from data the stores already hold, nothing invented.
enum Overview {
    /// `event` carries a `CalEvent.id`: that one event opens; `calendar` opens the Today tab.
    enum Target: Hashable, Sendable { case calendar, reminders, item(UUID), gym, person(UUID), event(String) }

    struct Line: Identifiable, Hashable, Sendable {
        var id: String
        var symbol: String
        var text: String
        var detail: String?
        /// Overdue / needs attention: the one place color is used.
        var urgent = false
        var target: Target
    }

    /// Gym state from the existing Hevy analysis (read-only).
    struct Gym: Equatable, Sendable {
        var trainedToday: Bool
        /// Weekdays (1 = Sunday … 7 = Saturday) you usually train.
        var trainingDays: Set<Int>
        var thisWeek: Int
        /// "Go hard today" / "Train light today" / "Rest or recover today" when readiness is known.
        var verdict: String?
        /// The one weekly target (GymTarget), today's planned split and the last workout.
        var target: Int? = nil
        var todayFocus: String? = nil
        var lastWorkout: Date? = nil
        /// Why that split ("Legs: last trained Nov 18 · 36 days ago"), from `NextWorkout`.
        var focusReason: String? = nil
    }

    static func build(now: Date = Date(), events: [CalEvent]?, reminders: [Reminder], items: [Item],
                      gym: Gym?, friend: Friend?, birthdays: [Birthday] = [], calendar: Calendar = .current) -> [Line] {
        var out: [Line] = []
        if let events { out.append(calendarLine(events, now: now, calendar: calendar)) }
        if let r = remindersLine(reminders, now: now, calendar: calendar) { out.append(r) }
        if let t = todoLine(items, now: now, calendar: calendar) { out.append(t) }
        if let b = birthdayLine(birthdays, now: now, calendar: calendar) { out.append(b) }
        if let gym { out.append(gymLine(gym, now: now, calendar: calendar)) }
        if let friend { out.append(friendLine(friend)) }
        return Array(out.prefix(5))   // glanceable: five lines max (the friend line goes first)
    }

    // MARK: Lines

    static func calendarLine(_ events: [CalEvent], now: Date, calendar: Calendar) -> Line {
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let timed = events.filter { !$0.isAllDay && $0.end > now && $0.start < endOfToday }.sorted { $0.start < $1.start }
        if let current = timed.first(where: { $0.start <= now }) {
            return Line(id: "calendar", symbol: "calendar", text: current.title, detail: "Now, until " + time(current.end), target: .event(current.id))
        }
        if let next = timed.first {
            let later = timed.count - 1
            return Line(id: "calendar", symbol: "calendar", text: next.title,
                        detail: time(next.start) + (later > 0 ? " · \(later) more today" : ""), target: .event(next.id))
        }
        let allDay = events.first { $0.isAllDay && $0.start < endOfToday && $0.end > calendar.startOfDay(for: now) }
        return Line(id: "calendar", symbol: "calendar", text: "Nothing else on your calendar",
                    detail: allDay.map { "All day: " + $0.title } ?? "Free the rest of today", target: .calendar)
    }

    /// Overdue first, then the next one in the coming 24 hours. A date-only reminder shows its day
    /// ("Today"), never "12:00 AM", and is overdue only once that day has ended.
    static func remindersLine(_ reminders: [Reminder], now: Date, calendar: Calendar) -> Line? {
        let open = reminders.filter { ReminderDates.isOpen($0) && $0.remindAt != nil }
        let horizon = now.addingTimeInterval(86_400)
        let overdue = ReminderDates.overdue(open, now: now, calendar: calendar)
        let soon = open.filter { r in
            guard let at = r.remindAt else { return false }
            return !ReminderDates.isOverdue(at, now: now, calendar: calendar) && at <= horizon
        }.sorted { ReminderDates.sortKey($0, calendar: calendar) < ReminderDates.sortKey($1, calendar: calendar) }
        if let first = overdue.first {
            return Line(id: "reminders", symbol: "bell", text: first.title,
                        detail: (overdue.count == 1 ? "Overdue" : "\(overdue.count) overdue") + (soon.isEmpty ? "" : " · \(soon.count) due soon"),
                        urgent: true, target: .reminders)
        }
        guard let first = soon.first, let at = first.remindAt else { return nil }
        let more = soon.count - 1
        return Line(id: "reminders", symbol: "bell", text: first.title,
                    detail: ReminderDates.label(at, now: now, calendar: calendar) + (more > 0 ? " · \(more) more" : ""), target: .reminders)
    }

    /// Overdue to-dos first, else the next one due in the coming 3 days.
    static func todoLine(_ items: [Item], now: Date, calendar: Calendar) -> Line? {
        let open = items.filter { !$0.isDone && !$0.isHabit && $0.dueDate != nil }.sorted { $0.dueDate! < $1.dueDate! }
        let startOfToday = calendar.startOfDay(for: now)
        let overdue = open.filter { $0.dueDate! < startOfToday }
        if let first = overdue.first {
            let more = overdue.count - 1
            return Line(id: "todo", symbol: "checklist", text: first.title,
                        detail: "Overdue" + (more > 0 ? " · \(more) more overdue" : ""), urgent: true, target: .item(first.id))
        }
        guard let limit = calendar.date(byAdding: .day, value: 3, to: startOfToday),
              let next = open.first(where: { $0.dueDate! < limit }), let due = next.dueDate else { return nil }
        return Line(id: "todo", symbol: "checklist", text: next.title, detail: "Due " + day(due, now: now, calendar: calendar), target: .item(next.id))
    }

    static func gymLine(_ g: Gym, now: Date, calendar: Calendar) -> Line {
        let goal = g.target ?? (g.trainingDays.isEmpty ? nil : g.trainingDays.count)
        var week = goal.map { "\(g.thisWeek) of \($0) workouts this week" } ?? SiriSpeech.count(g.thisWeek, "workout") + " this week"
        if !g.trainedToday, let last = g.lastWorkout {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: now)).day ?? 0
            if days >= 2 { week += " · last \(days) days ago" }
        }
        // No training advice late at night.
        let hour = calendar.component(.hour, from: now)
        let verdict = (hour >= 5 && hour < 21) ? g.verdict : nil
        if g.trainedToday {
            return Line(id: "gym", symbol: "figure.strengthtraining.traditional", text: "Trained today", detail: week, target: .gym)
        }
        let wd = calendar.component(.weekday, from: now)
        if g.trainingDays.contains(wd) {
            let detail = [verdict, g.focusReason ?? week].compactMap { $0 }.joined(separator: " · ")
            return Line(id: "gym", symbol: "figure.strengthtraining.traditional", text: g.todayFocus.map { "\($0) day" } ?? "Gym day",
                        detail: detail, target: .gym)
        }
        // Next usual training day within a week.
        for i in 1...7 {
            guard let d = calendar.date(byAdding: .day, value: i, to: now) else { continue }
            if g.trainingDays.contains(calendar.component(.weekday, from: d)) {
                return Line(id: "gym", symbol: "figure.strengthtraining.traditional", text: "Rest day",
                            detail: "Next gym day " + day(d, now: now, calendar: calendar) + " · " + week, target: .gym)
            }
        }
        return Line(id: "gym", symbol: "figure.strengthtraining.traditional", text: "No gym days set", detail: week, target: .gym)
    }

    /// The nearest birthday in the next 3 days.
    static func birthdayLine(_ birthdays: [Birthday], now: Date, calendar: Calendar) -> Line? {
        let start = calendar.startOfDay(for: now)
        guard let limit = calendar.date(byAdding: .day, value: 3, to: start) else { return nil }
        let soon = birthdays.compactMap { b in LifeCoding.parse(b.next).map { (b, $0) } }
            .filter { $0.1 >= start && $0.1 <= limit }.sorted { $0.1 < $1.1 }
        guard let first = soon.first else { return nil }
        let (b, date) = first
        let when = day(date, now: now, calendar: calendar).capitalizedFirst
        return Line(id: "birthday", symbol: "gift", text: b.name + "'s birthday",
                    detail: when + (b.turns.map { " · turns \($0)" } ?? ""), target: .person(b.id))
    }

    static func friendLine(_ f: Friend) -> Line {
        let detail: String = f.daysSince.map { $0 == 1 ? "1 day since you talked" : "\($0) days since you talked" } ?? "Nothing logged yet"
        return Line(id: "friend", symbol: "person.2", text: "Reach out to " + f.name, detail: detail, target: .person(f.id))
    }

    // MARK: Formatting

    /// 12-hour time ("4 PM", "4:30 PM") whatever the device's region setting.
    static func time(_ d: Date) -> String { ReminderDates.clock(d) }

    /// "today", "tomorrow", or a weekday name within a week, else a short date.
    static func day(_ d: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(d, inSameDayAs: now) { return "today" }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(d, inSameDayAs: t) { return "tomorrow" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: d)).day ?? 99
        return days < 7 ? d.formatted(.dateTime.weekday(.wide)) : d.formatted(.dateTime.month(.abbreviated).day())
    }
}

extension Overview {
    /// One plain sentence about the gym for the AI briefing (the Hevy data stays on the device).
    static func gymContext(_ g: Gym, now: Date = Date(), calendar: Calendar = .current) -> String {
        let line = gymLine(g, now: now, calendar: calendar)
        return "Gym: \(line.text)" + (line.detail.map { " (\($0))" } ?? "")
    }
}

extension AppModel {
    /// Gym state for Home's overview, from the existing Hevy analysis and readiness (read-only).
    /// nil when there's no gym data at all.
    var overviewGym: Overview.Gym? {
        guard hasHevy || !workouts.isEmpty else { return nil }
        let trainedToday = countedWorkouts.contains { Calendar.current.isDateInToday($0.startTime) }
        let planned = plan.first(where: { Calendar.current.isDateInToday($0.date) && $0.isTraining })?.focus?.display
        // Not trained yet today: the split comes from the Hevy history (least recently trained), not
        // the weekday pattern. Trained today: the plan already names what was done.
        let next = trainedToday ? nil : nextWorkout
        // Same workout and reason as Gym Today (GymPlan), e.g. the layoff note after a long gap.
        let rec = next == nil ? nil : GymPlan.recommended(model: self)
        let reason = rec.flatMap { $0.title == next?.focus.display && !$0.reason.isEmpty ? $0.reason : nil } ?? next?.reason
        return Overview.Gym(trainedToday: trainedToday,
                            trainingDays: trainingDays, thisWeek: analysis.workoutsThisWeek,
                            verdict: SkipOrPush.verdict(trustedReadiness?.score)?.label,
                            todayFocus: next?.focus.display ?? planned,
                            lastWorkout: countedWorkouts.map(\.startTime).max(),
                            focusReason: reason)
    }

    /// Same, with the gym area's stored target (one value everywhere, see GymTarget).
    func overviewGym(area: Area?) -> Overview.Gym? {
        guard var g = overviewGym else { return nil }
        g.target = GymTarget.effective(config: area?.config ?? .object([:]), trainingDays: trainingDays).value
        return g
    }
}
