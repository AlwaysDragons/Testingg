import Foundation

/// One thing to do now, with the one button that does it. Home shows the top 3 (see `TopActions.rank`).
struct TopAction: Identifiable, Equatable, Sendable {
    enum Target: Equatable, Sendable {
        case event(String), shift, task(WidgetTask), gym, lawnBros
        /// A lead's phone number: the button opens the phone app (nothing is sent automatically).
        case call(String)
    }

    var id: String
    var symbol: String
    var title: String
    var detail: String?
    /// The verb on the row's one button ("Call", "Start", "Review", "View").
    var button: String
    var urgency: DSUrgency = .normal
    /// 0...1 while it's happening.
    var progress: Double? = nil
    var target: Target
    /// What widgets below should leave out ("event:<id>", "item:<uuid>", "reminder:<uuid>", "shift:<id>", "gym").
    var covered: Set<String> = []
    var score: Int
}

/// The top actions across areas for the top of Home: what's happening now, a shift or event coming up,
/// overdue reminders and to-dos, waiting Lawn Bros leads, what's due later today, today's workout, and the
/// next commitment in the coming 24 hours. Pure: the caller passes what the stores already hold.
enum TopActions {
    struct Workout: Equatable, Sendable {
        var title: String
        var reason: String
    }

    /// Scores (higher first). Readable on purpose; ties keep this order.
    enum Score {
        static let now = 100, shiftSoon = 95, eventSoon = 85, leadsOld = 82, overdue = 80, leads = 75,
                   dueToday = 60, workout = 50, laterToday = 45, next24h = 40
    }

    /// `tasks`: today's open to-dos and reminders (overdue and due today), from `TasksSnapshot` so the counts match
    /// the Tasks widget, Today and the Reminders list. `leads`: waiting Lawn Bros leads and quotes, longest wait first.
    /// `hidePay`: Money is locked with Face ID, so shifts show no dollar amount.
    static func rank(events: [CalEvent]?, shifts: [PayShift], tasks: [WidgetTask], leads: [LawnBrosSnapshot.Lead],
                     workout: Workout?, trainedToday: Bool, isTrainingDay: Bool,
                     now: Date, calendar: Calendar, hidePay: Bool = false, limit: Int = 3) -> [TopAction] {
        var out: [TopAction] = []
        let endOfDay = ReminderDates.endOfDay(now, calendar: calendar)
        let shiftIds = Set(shifts.map(\.id))
        // A shift that's also a calendar event shows once, as the shift.
        let timed = (events ?? []).filter { !$0.isAllDay && $0.end > now && $0.start < endOfDay && !shiftIds.contains($0.id) }
            .sorted { $0.start < $1.start }
        let liveShifts = shifts.filter { $0.end > now }.sorted { $0.start < $1.start }
        func pay(_ s: PayShift) -> String { hidePay ? "" : " · \(WidgetFormat.money(s.pay))" }

        // Happening now.
        if let c = timed.first(where: { $0.start <= now }) {
            out.append(TopAction(id: "event:" + c.id, symbol: "calendar", title: c.title,
                                 detail: "Now · \(WidgetFormat.duration(minutes: WidgetFormat.minutes(now, c.end))) left", button: "View",
                                 progress: progress(c.start, c.end, now), target: .event(c.id), covered: ["event:" + c.id], score: Score.now))
        }
        if let s = liveShifts.first(where: { $0.start <= now }) {
            out.append(TopAction(id: "shift:" + s.id, symbol: "figure.pool.swim", title: s.title,
                                 detail: "On shift · \(WidgetFormat.duration(minutes: WidgetFormat.minutes(now, s.end))) left", button: "View",
                                 progress: progress(s.start, s.end, now), target: .shift, covered: ["shift:" + s.id, "event:" + s.id], score: Score.now))
        }
        // Coming up: a shift within 2 hours, else within 24 hours; an event within 90 minutes, else later today.
        if let s = liveShifts.first(where: { $0.start > now }), s.start.timeIntervalSince(now) <= 24 * 3600 {
            let mins = WidgetFormat.minutes(now, s.start)
            let soon = s.start.timeIntervalSince(now) <= 2 * 3600
            out.append(TopAction(id: "shift:" + s.id, symbol: "figure.pool.swim", title: s.title,
                                 detail: (soon ? "Shift in \(WidgetFormat.duration(minutes: mins))" : ReminderDates.label(s.start, now: now, calendar: calendar)) + pay(s),
                                 button: "View", urgency: soon && mins <= 30 ? .attention : .normal, target: .shift,
                                 covered: ["shift:" + s.id, "event:" + s.id], score: soon ? Score.shiftSoon : Score.next24h))
        }
        if let n = timed.first(where: { $0.start > now }) {
            let soon = n.start.timeIntervalSince(now) <= 90 * 60
            out.append(TopAction(id: "event:" + n.id, symbol: "calendar", title: n.title,
                                 detail: soon ? "In \(WidgetFormat.duration(minutes: WidgetFormat.minutes(now, n.start))) · \(WidgetFormat.clock(n.start, calendar: calendar))"
                                              : "Next at \(WidgetFormat.clock(n.start, calendar: calendar))",
                                 button: "View", target: .event(n.id), covered: ["event:" + n.id], score: soon ? Score.eventSoon : Score.laterToday))
        }
        // Overdue reminders and to-dos (oldest first), as one row.
        let overdue = tasks.filter(\.isOverdue)
        if let t = overdue.first {
            let more = overdue.count - 1
            out.append(TopAction(id: "overdue", symbol: "exclamationmark.circle", title: t.title,
                                 detail: "Overdue" + (more > 0 ? " · \(more) more" : ""), button: "Review",
                                 urgency: overdue.count >= 3 ? .urgent : .attention, target: .task(t), covered: [t.id], score: Score.overdue))
        }
        // Lawn Bros leads waiting for a reply.
        if let first = leads.first {
            let oldest = leads.compactMap(\.hoursWaiting).max() ?? 0
            let single = leads.count == 1
            let phone = first.phone.trimmingCharacters(in: .whitespaces)
            let wait = waitText(first.hoursWaiting)
            let parts: [String?] = single ? [first.service.isEmpty ? nil : first.service, wait] : [first.name, wait]
            let joined = parts.compactMap { $0 }.joined(separator: " · ")
            let detail: String? = joined.isEmpty ? nil : joined
            out.append(TopAction(id: "leads", symbol: "leaf", title: single ? first.name : SiriSpeech.count(leads.count, "lead") + " waiting",
                                 detail: detail,
                                 button: single && !phone.isEmpty ? "Call" : "Open", urgency: oldest >= 24 ? .urgent : .attention,
                                 target: single && !phone.isEmpty ? .call(phone) : .lawnBros, covered: [],
                                 score: oldest >= 24 ? Score.leadsOld : Score.leads))
        }
        // Due later today.
        let due = tasks.filter { !$0.isOverdue }
        if let t = due.first {
            let more = due.count - 1
            let when = t.due.map { "Due " + ReminderDates.label($0, now: now, calendar: calendar) } ?? "Due today"
            out.append(TopAction(id: "due", symbol: "checklist", title: t.title, detail: when + (more > 0 ? " · \(more) more" : ""),
                                 button: "Review", target: .task(t), covered: [t.id], score: Score.dueToday))
        }
        // Today's workout (not late at night).
        let hour = calendar.component(.hour, from: now)
        if let w = workout, isTrainingDay, !trainedToday, hour >= 5 {
            out.append(TopAction(id: "gym", symbol: "dumbbell", title: w.title, detail: w.reason.isEmpty ? nil : w.reason,
                                 button: "Start", target: .gym, covered: ["gym"], score: Score.workout))
        }
        let ranked = out.enumerated().sorted { a, b in
            a.element.score != b.element.score ? a.element.score > b.element.score : a.offset < b.offset
        }.map(\.element)
        return Array(ranked.prefix(max(0, limit)))
    }

    /// "Tomorrow: 8:00 AM YMCA shift": tomorrow's first timed commitment (a shift or a calendar event).
    /// `tomorrowEvents` nil = no calendar access (then only shifts count, and nothing is said when there are none).
    static func tomorrowLine(tomorrowEvents: [CalEvent]?, shifts: [PayShift], now: Date, calendar: Calendar) -> String? {
        let start = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        let end = ReminderDates.endOfDay(start, calendar: calendar)
        let shiftsTomorrow = shifts.filter { $0.start >= start && $0.start < end }
        let shiftIds = Set(shiftsTomorrow.map(\.id))
        var candidates: [(start: Date, title: String)] = []
        for s in shiftsTomorrow {
            candidates.append((start: s.start, title: s.title.lowercased().contains("shift") ? s.title : s.title + " shift"))
        }
        for e in tomorrowEvents ?? [] where !e.isAllDay && e.start >= start && e.start < end && !shiftIds.contains(e.id) {
            candidates.append((start: e.start, title: e.title))
        }
        guard let first = candidates.min(by: { $0.start < $1.start }) else {
            return tomorrowEvents == nil ? nil : "Tomorrow: nothing scheduled"
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "h:mm a"
        return "Tomorrow: \(f.string(from: first.start)) \(first.title)"
    }

    /// The live numbers under the briefing ("Gym 2/4 this week", "1 overdue", "3 due today"). The AI writes
    /// wording only; these come from the same stores as the widgets, so they can't go stale. `gymTarget` nil hides gym.
    static func facts(workoutsThisWeek: Int?, gymTarget: Int?, overdue: Int, dueToday: Int) -> [String] {
        var out: [String] = []
        if let done = workoutsThisWeek, let target = gymTarget, target > 0 { out.append("Gym \(done)/\(target) this week") }
        if overdue > 0 { out.append("\(overdue) overdue") }
        if dueToday > 0 { out.append("\(dueToday) due today") }
        return out
    }

    private static func progress(_ start: Date, _ end: Date, _ now: Date) -> Double {
        min(1, max(0, now.timeIntervalSince(start) / max(60, end.timeIntervalSince(start))))
    }

    private static func waitText(_ hours: Double?) -> String? {
        guard let h = hours else { return nil }
        return h < 1 ? "Waiting under 1h" : h < 48 ? "Waiting \(Int(h.rounded()))h" : "Waiting \(Int((h / 24).rounded()))d"
    }
}

/// A lift widget whose last set is over 14 days old collapses to one small cell on Home.
enum LiftStaleness {
    static let days = 14

    static func isStale(latest: Date, now: Date, calendar: Calendar = .current) -> Bool {
        WidgetFormat.days(from: latest, to: now, calendar: calendar) > days
    }

    static func choice(title: String, latest: Date, now: Date, calendar: Calendar = .current) -> WidgetEmptyChoice {
        guard isStale(latest: latest, now: now, calendar: calendar) else { return .content }
        let n = WidgetFormat.days(from: latest, to: now, calendar: calendar)
        return .shrink("\(title): last set \(SiriSpeech.count(n, "day")) ago · Gym → Progress")
    }
}
