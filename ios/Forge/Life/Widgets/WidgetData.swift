import Foundation

// What each Home widget shows, computed from data the stores already loaded. Pure and unit-tested.
// Never invents numbers: unknown values stay nil and the widget says what's missing instead.

// MARK: - Shared

/// Why a widget can't show anything yet, and the one tap that fixes it.
enum WidgetSetup: String, Equatable, Sendable {
    case signIn, allowCalendar, signInLawnBros, connectHevy, createNutrition, addHabit, addPerson, turnOnCheckins, turnOnMoney
    case connectHealth, chooseMetric

    var title: String {
        switch self {
        case .signIn: return "Sign in to see this"
        case .allowCalendar: return "Allow Calendar"
        case .signInLawnBros: return "Sign in to Lawn Bros"
        case .connectHevy: return "Connect Hevy"
        case .createNutrition: return "Track water and food"
        case .addHabit: return "No habits yet"
        case .addPerson: return "No people yet"
        case .turnOnCheckins: return "Check-ins are off"
        case .turnOnMoney: return "Money is off"
        case .connectHealth: return "Connect Apple Health"
        case .chooseMetric: return "Pick a number to show"
        }
    }

    var message: String? {
        switch self {
        case .allowCalendar: return "Your events and shifts come from Calendar."
        case .connectHevy: return "Workouts come from Hevy."
        case .createNutrition: return "Goals for water, protein and calories."
        case .connectHealth: return "Steps, sleep and heart rate come from Apple Health."
        case .chooseMetric: return "Any metric from one of your areas."
        default: return nil
        }
    }

    var actionTitle: String {
        switch self {
        case .signIn: return "Sign in"
        case .allowCalendar: return "Allow"
        case .signInLawnBros: return "Sign in"
        case .connectHevy: return "Connect"
        case .createNutrition: return "Set up"
        case .addHabit: return "Add first habit"
        case .addPerson: return "Add someone"
        case .turnOnCheckins, .turnOnMoney: return "Turn on"
        case .connectHealth: return "Connect"
        case .chooseMetric: return "Choose"
        }
    }
}

/// What an empty widget does: a one-tap setup prompt, or shrink to a small calm card. Never a giant 0 or –.
enum WidgetEmptyChoice: Equatable, Sendable {
    case content
    case setup(WidgetSetup)
    /// Nothing to show right now (e.g. no tasks due): the widget renders small with this line.
    case shrink(String)

    /// Setup beats everything; with data, show it; without, shrink with a calm line.
    static func choose(setup: WidgetSetup?, hasContent: Bool, calmLine: String) -> WidgetEmptyChoice {
        if let setup { return .setup(setup) }
        return hasContent ? .content : .shrink(calmLine)
    }

    /// The size actually drawn: empty widgets never take a wide or large slot.
    func renderedSize(_ size: ForgeWidgetSize) -> ForgeWidgetSize {
        if case .content = self { return size }
        return .small
    }
}

enum WidgetFormat {
    /// "45m", "1h 20m".
    static func duration(minutes m: Int) -> String { HomeCards.minutes(max(0, m)) }

    /// Whole minutes from `a` to `b` (never negative).
    static func minutes(_ a: Date, _ b: Date) -> Int { max(0, Int((b.timeIntervalSince(a) / 60).rounded(.down))) }

    static func clock(_ d: Date, calendar: Calendar = .current) -> String { ReminderDates.clock(d, calendar: calendar) }

    /// Whole days between two dates' calendar days.
    static func days(from a: Date, to b: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: b)).day ?? 0
    }

    static func money(_ v: Double) -> String { PaycheckLogic.money(v) }
}

/// Snooze targets for the Tasks widget.
enum WidgetDates {
    /// 8 PM today; once that has passed, an hour from now.
    static func tonight(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let eight = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: now) ?? now
        return eight > now ? eight : now.addingTimeInterval(3600)
    }

    /// 9 AM tomorrow.
    static func tomorrowMorning(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let t = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: t) ?? t
    }
}

// MARK: - Now / Next

struct NowNextSnapshot: Equatable, Sendable {
    struct Event: Equatable, Sendable, Identifiable {
        var id: String
        var title: String
        var start: Date
        var end: Date
    }

    var current: Event?
    /// 0...1 through the current event.
    var progress: Double?
    var minutesLeft: Int?
    var next: Event?
    /// Free time from now (or the end of the current event) until the next event; nil when nothing's next.
    var freeFrom: Date?
    var freeMinutes: Int?
    /// More timed events after `next` today.
    var laterToday: [Event] = []
    /// The day's timed events (for the large timeline).
    var day: [Event] = []

    var hasContent: Bool { current != nil || next != nil }

    var urgency: DSUrgency {
        if next != nil, current == nil, let free = freeMinutes, free <= 15 { return .attention }
        return .normal
    }

    /// `covered`: an event the Right now card already shows; it's left out of the "now" slot.
    static func build(events: [CalEvent], now: Date, calendar: Calendar, covered: Set<String> = []) -> NowNextSnapshot {
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let timed = events.filter { !$0.isAllDay && $0.end > now && $0.start < end }.sorted { $0.start < $1.start }
            .map { Event(id: $0.id, title: $0.title, start: $0.start, end: $0.end) }
        var s = NowNextSnapshot()
        s.day = events.filter { !$0.isAllDay && calendar.isDate($0.start, inSameDayAs: now) }.sorted { $0.start < $1.start }
            .map { Event(id: $0.id, title: $0.title, start: $0.start, end: $0.end) }
        let currentAll = timed.first { $0.start <= now }
        if let c = currentAll, !covered.contains("event:" + c.id) {
            s.current = c
            let span = max(60, c.end.timeIntervalSince(c.start))
            s.progress = min(1, max(0, now.timeIntervalSince(c.start) / span))
            s.minutesLeft = WidgetFormat.minutes(now, c.end)
        }
        let upcoming = timed.filter { $0.start > now }
        if let n = upcoming.first {
            s.next = n
            let from = max(now, currentAll?.end ?? now)
            s.freeFrom = from
            s.freeMinutes = WidgetFormat.minutes(from, n.start)
            s.laterToday = Array(upcoming.dropFirst().prefix(3))
        } else {
            // Nothing else today: free from now, or from when the current event ends.
            s.freeFrom = max(now, currentAll?.end ?? now)
        }
        return s
    }
}

// MARK: - Tasks

struct WidgetTask: Equatable, Sendable, Identifiable {
    enum Source: Equatable, Sendable { case item(UUID), reminder(UUID) }
    var source: Source
    var title: String
    var due: Date?
    var isOverdue: Bool
    var area: String?

    var id: String {
        switch source {
        case .item(let i): return "item:" + i.uuidString
        case .reminder(let r): return "reminder:" + r.uuidString
        }
    }
}

struct TasksSnapshot: Equatable, Sendable {
    var overdue = 0
    var dueToday = 0
    var rows: [WidgetTask] = []

    var hasContent: Bool { overdue + dueToday > 0 }
    var urgency: DSUrgency { overdue >= 3 ? .urgent : overdue > 0 ? .attention : .normal }

    /// metric: "all" | "reminders" | "items". Overdue first (oldest first), then due today by time.
    static func build(items: [Item], reminders: [Reminder], metric: String?, areaName: (UUID?) -> String? = { _ in nil },
                      now: Date, calendar: Calendar, limit: Int = 5, covered: Set<String> = []) -> TasksSnapshot {
        let endOfDay = ReminderDates.endOfDay(now, calendar: calendar)
        var all: [WidgetTask] = []
        if metric != "reminders" {
            for i in items where !i.isDone && !i.isHabit {
                guard let due = i.dueDate, due < endOfDay else { continue }
                all.append(WidgetTask(source: .item(i.id), title: i.title, due: due,
                                      isOverdue: Summaries.isOverdue(i, now: now, calendar: calendar), area: areaName(i.areaId)))
            }
        }
        if metric != "items" {
            for r in reminders where ReminderDates.isOpen(r) {
                guard let at = r.remindAt else { continue }
                let late = ReminderDates.isOverdue(r, now: now, calendar: calendar)
                guard late || ReminderDates.isDueByEndOfToday(r, now: now, calendar: calendar) else { continue }
                all.append(WidgetTask(source: .reminder(r.id), title: r.title, due: at, isOverdue: late, area: areaName(r.areaId)))
            }
        }
        all.sort { a, b in
            if a.isOverdue != b.isOverdue { return a.isOverdue }
            return (a.due ?? .distantFuture) < (b.due ?? .distantFuture)
        }
        var s = TasksSnapshot()
        s.overdue = all.filter(\.isOverdue).count
        s.dueToday = all.count - s.overdue
        s.rows = Array(all.filter { !covered.contains($0.id) }.prefix(limit))
        return s
    }
}

// MARK: - Lawn Bros

struct LawnBrosSnapshot: Equatable, Sendable {
    struct Lead: Equatable, Sendable, Identifiable {
        var id: String          // lead key or quote id
        var name: String
        var service: String
        var area: String
        var phone: String
        var hoursWaiting: Double?
        var isQuote: Bool
        /// Prefilled reply (opened, never sent automatically).
        var draft: String
    }

    struct Job: Equatable, Sendable {
        var id: String
        var customer: String
        var service: String
        var when: String
        var address: String
        var phone: String
    }

    var leads: [Lead] = []
    var leadsWaiting = 0
    var oldestWaitHours: Double?
    var nextJob: Job?
    var rebookDue = 0
    /// Earned from finished jobs this calendar month (nil when there are no jobs at all).
    var earnedThisMonth: Double?

    var hasContent: Bool { leadsWaiting > 0 || nextJob != nil || rebookDue > 0 || (earnedThisMonth ?? 0) > 0 }
    var urgency: DSUrgency {
        guard leadsWaiting > 0 else { return .normal }
        return (oldestWaitHours ?? 0) >= 24 ? .urgent : .attention
    }

    /// "29 leads waiting", "Oldest 3d".
    var waitText: String? {
        guard let h = oldestWaitHours else { return nil }
        return h < 1 ? "Oldest under 1h" : h < 48 ? "Oldest \(Int(h.rounded()))h" : "Oldest \(Int((h / 24).rounded()))d"
    }

    /// Takes the store's already-filtered lists (`openLeads` and `newQuotes` drop test leads).
    static func build(openLeads: [LBNextdoorLead], newQuotes: [LBQuote], jobs: [LBJob], now: Date, calendar: Calendar) -> LawnBrosSnapshot {
        var s = LawnBrosSnapshot()
        let today = LawnBrosLogic.day(now, calendar: calendar)
        var leads: [Lead] = openLeads.map { l in
            Lead(id: l.key, name: l.author.isEmpty ? "Nextdoor lead" : l.author, service: l.services, area: l.area, phone: l.phone,
                 hoursWaiting: LawnBrosLogic.hoursWaiting(l, now: now), isQuote: false, draft: LawnBrosLogic.draft(for: l, now: now))
        }
        leads += newQuotes.map { q in
            let first = LawnBrosLogic.firstName(q.name)
            let hours = LawnBrosLogic.parseTime(q.timestamp).map { now.timeIntervalSince($0) / 3600 }
            return Lead(id: q.id, name: q.name.isEmpty ? "Website quote" : q.name, service: q.services, area: LawnBrosLogic.shortAddress(q.address),
                        phone: q.phone, hoursWaiting: hours, isQuote: true,
                        draft: "Hi \(first.isEmpty ? "there" : first), this is Raoul with Lawn Bros about your quote request. ")
        }
        leads.sort { ($0.hoursWaiting ?? 0) > ($1.hoursWaiting ?? 0) }
        s.leads = leads
        s.leadsWaiting = leads.count
        s.oldestWaitHours = leads.compactMap(\.hoursWaiting).max()
        if let j = jobs.filter({ $0.isOpen && $0.date >= today }).sorted(by: LawnBrosLogic.byTime).first {
            let when = LawnBrosLogic.dayLabel(j.date, now: now, calendar: calendar) + (j.time.isEmpty ? "" : " " + LawnBrosLogic.timeLabel(j.time))
            s.nextJob = Job(id: j.id, customer: j.customer, service: j.service, when: when,
                            address: LawnBrosLogic.shortAddress(j.address), phone: j.phone)
        }
        s.rebookDue = LawnBrosLogic.customers(jobs, today: today).filter(\.due).count
        if !jobs.isEmpty {
            let year = String(today.prefix(4))
            let month = max(0, min(11, calendar.component(.month, from: now) - 1))
            s.earnedThisMonth = LawnBrosLogic.season(year, jobs: jobs, today: today).months[month].earned
        }
        return s
    }
}

// MARK: - YMCA pay

struct PaySnapshot: Equatable, Sendable {
    var payday: Date
    var periodLabel: String
    var gross: Double
    var earned: Double
    var inProgress: Double
    var scheduled: Double
    var shiftCount: Int
    var hours: Double
    var nextShift: PayShift?
    var shiftNow: PayShift?
    var isNextPeriod: Bool

    var hasContent: Bool { shiftCount > 0 }
    var urgency: DSUrgency { .normal }

    static func build(this: PaycheckEstimate?, next: PaycheckEstimate?, showNext: Bool, now: Date,
                      calendar: Calendar, covered: Set<String> = []) -> PaySnapshot? {
        guard let e = (showNext ? next : this) ?? this else { return nil }
        let split = PaycheckLogic.split(e, at: now)   // earned only once a shift has ended (Phase 1)
        let upcoming = ((this?.shifts ?? []) + (next?.shifts ?? [])).filter { $0.start > now && !covered.contains("shift:" + $0.id) }
            .sorted { $0.start < $1.start }
        return PaySnapshot(payday: e.payday, periodLabel: e.period.label(calendar: calendar),
                           gross: e.gross, earned: split.earned, inProgress: split.inProgress, scheduled: split.scheduled,
                           shiftCount: e.shifts.count, hours: e.hours, nextShift: upcoming.first,
                           shiftNow: e.shifts.first { PaycheckLogic.state(of: $0, at: now) == .inProgress },
                           isNextPeriod: showNext && next != nil)
    }

}

// MARK: - Gym

struct GymSnapshot: Equatable, Sendable {
    var focus: TrainingCategory
    var reason: String
    var daysSince: [TrainingCategory: Int?]
    /// Day indexes (0 = the locale's first weekday) with a workout this week, and today's index.
    var weekDone: Set<Int>
    var todayIndex: Int
    var thisWeek: Int
    var target: Int?
    var lastTitle: String?
    var lastDate: Date?
    var trainedToday: Bool
    var swapped: Bool

    static let splits: [TrainingCategory] = [.push, .pull, .legs]

    var urgency: DSUrgency {
        let worst = Self.splits.compactMap { daysSince[$0] ?? nil }.max() ?? 0
        return worst >= 10 ? .attention : .normal
    }

    /// The header line when a split is overdue ("Legs: 36 days"), so it doesn't repeat the reason below.
    var urgencyText: String? {
        guard urgency != .normal,
              let worst = Self.splits.compactMap({ c in (daysSince[c] ?? nil).map { (c, $0) } }).max(by: { $0.1 < $1.1 }) else { return nil }
        return "\(worst.0.display): \(worst.1) days"
    }

    /// `swap`: the split chosen with "Swap day" today (stored per instance as "yyyy-MM-dd|split").
    /// `suggestion` is the shared next-workout pick (`AppModel.nextWorkout`, from real Hevy history).
    static func build(workouts: [(title: String, start: Date)], suggestion: NextWorkout.Suggestion?, thisWeek: Int, target: Int?,
                      swap: String?, now: Date, calendar: Calendar) -> GymSnapshot? {
        guard let suggestion else { return nil }
        let lastTrained = suggestion.lastByCategory
        var focus = suggestion.focus
        var reason = suggestion.detail
        var swapped = false
        if let swap, swap.hasPrefix(LifeCoding.dayString(now) + "|"),
           let c = TrainingCategory(rawValue: String(swap.split(separator: "|").last ?? "")), c != focus {
            focus = c
            reason = "Swapped for today"
            swapped = true
        }
        let first = calendar.firstWeekday
        let index: (Date) -> Int = { (calendar.component(.weekday, from: $0) - first + 7) % 7 }
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        let done = Set(workouts.filter { $0.start >= weekStart && $0.start <= now }.map { index($0.start) })
        let last = workouts.max { $0.start < $1.start }
        var since: [TrainingCategory: Int?] = [:]
        for c in splits { since[c] = lastTrained[c].map { WidgetFormat.days(from: $0, to: now, calendar: calendar) } }
        return GymSnapshot(focus: focus, reason: reason, daysSince: since, weekDone: done, todayIndex: index(now), thisWeek: thisWeek,
                           target: target, lastTitle: last?.title, lastDate: last?.start,
                           trainedToday: workouts.contains { calendar.isDate($0.start, inSameDayAs: now) }, swapped: swapped)
    }

    /// The split after `current` in push → pull → legs.
    static func swapTarget(after current: TrainingCategory) -> TrainingCategory {
        let i = splits.firstIndex(of: current) ?? -1
        return splits[(i + 1) % splits.count]
    }
}

// MARK: - Nutrition

struct NutritionSnapshot: Equatable, Sendable {
    var targets: [Nutrition.Target]
    var meals: [RecentMeals.Meal]
    var imperial: Bool

    func target(_ metric: String) -> Nutrition.Target? { targets.first { $0.metric == metric } }

    /// Lead metric for the widget ("water" | "protein" | "calories").
    func lead(_ metric: String?) -> Nutrition.Target? {
        switch metric {
        case "protein": return target("protein_g")
        case "calories": return target("calories")
        default: return target("water_ml")
        }
    }

    /// "40 of 64 fl oz" in the user's units.
    func text(_ t: Nutrition.Target) -> (value: String, unit: String, goal: String) {
        if t.metric == "water_ml" {
            return (WaterAmount.number(ml: t.today, imperial: imperial), WaterAmount.unit(imperial: imperial),
                    WaterAmount.text(ml: t.goal, imperial: imperial))
        }
        return (Summaries.number(t.today), t.unit, "\(Summaries.number(t.goal)) \(t.unit)")
    }
}

// MARK: - Habits

struct HabitsSnapshot: Equatable, Sendable {
    struct Habit: Equatable, Sendable, Identifiable {
        var id: UUID
        var title: String
        var doneToday: Bool
        var streak: Int
        /// Oldest first, today last.
        var last7: [Bool]
    }

    var habits: [Habit]
    var done: Int { habits.filter(\.doneToday).count }
    var left: Int { habits.count - done }
    var bestStreak: Int { habits.map(\.streak).max() ?? 0 }
    var hasContent: Bool { !habits.isEmpty }

    static func build(items: [Item], logs: [LogEntry], streaks: [UUID: HabitStreak], now: Date, calendar: Calendar) -> HabitsSnapshot {
        let start = calendar.startOfDay(for: now)
        let days = (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: start) }
        let habits = items.filter { $0.isHabit && !$0.isDone }.map { item -> Habit in
            let dates = logs.filter { $0.itemId == item.id }.map(\.loggedAt)
            let grid = days.map { d in dates.contains { calendar.isDate($0, inSameDayAs: d) } }
            let s = streaks[item.id]
            return Habit(id: item.id, title: item.title, doneToday: s?.doneToday ?? (grid.last ?? false), streak: s?.current ?? 0, last7: grid)
        }
        // Not done first, so the next tap is always at the top.
        return HabitsSnapshot(habits: habits.sorted { a, b in a.doneToday != b.doneToday ? !a.doneToday : a.title < b.title })
    }
}

// MARK: - People

struct PeopleSnapshot: Equatable, Sendable {
    struct Row: Equatable, Sendable, Identifiable {
        var id: UUID
        var name: String
        var daysSince: Int?
        var phone: String?
    }

    /// The nearest upcoming birthday (from `ai_upcoming_birthdays`), within `birthdayWindow` days.
    struct NextBirthday: Equatable, Sendable {
        var id: UUID
        var name: String
        var date: Date
        /// 0 = today.
        var daysAway: Int
        var turns: Int?
        var phone: String?

        /// "Today", "Tomorrow", "Friday", "Jan 3", plus "turns 30" when known.
        func when(now: Date, calendar: Calendar) -> String {
            Overview.day(date, now: now, calendar: calendar).capitalizedFirst + (turns.map { " · turns \($0)" } ?? "")
        }
    }

    var due: [Row]
    var total: Int
    var birthday: NextBirthday? = nil
    var hasContent: Bool { !due.isEmpty || birthday != nil }
    /// A birthday today or in the next 3 days leads the small widget (it's the time-bound one).
    var birthdaySoon: Bool { (birthday?.daysAway ?? 99) <= 3 }

    static let birthdayWindow = 14

    static func build(friends: [Friend], people: [Person], birthdays: [Birthday] = [],
                      now: Date = Date(), calendar: Calendar = .current) -> PeopleSnapshot {
        let phones = Dictionary(people.map { ($0.id, $0.phone) }, uniquingKeysWith: { a, _ in a })
        // Longest gap first; people with nothing logged after those you've actually seen.
        let due = friends.filter(\.due).sorted { a, b in
            switch (a.daysSince, b.daysSince) {
            case let (x?, y?): return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.name < b.name
            }
        }
        let next = birthdays.compactMap { b -> NextBirthday? in
            guard let date = LifeCoding.parse(b.next) else { return nil }
            let days = WidgetFormat.days(from: now, to: date, calendar: calendar)
            guard days >= 0, days <= birthdayWindow else { return nil }
            return NextBirthday(id: b.id, name: b.name, date: date, daysAway: days, turns: b.turns, phone: phones[b.id] ?? nil)
        }.min { $0.daysAway != $1.daysAway ? $0.daysAway < $1.daysAway : $0.name < $1.name }
        return PeopleSnapshot(due: due.map { Row(id: $0.id, name: $0.name, daysSince: $0.daysSince, phone: phones[$0.id] ?? nil) },
                              total: friends.count, birthday: next)
    }
}

// MARK: - Money

struct MoneySnapshot: Equatable, Sendable {
    /// nil = source unknown (Calendar not allowed / Lawn Bros signed out). Never shown as $0.
    var ymca: Double?
    var lawnBros: Double?
    var expenses: Double?
    var currency: String

    var income: Double? { (ymca == nil && lawnBros == nil) ? nil : (ymca ?? 0) + (lawnBros ?? 0) }
    var net: Double? {
        guard income != nil || expenses != nil else { return nil }
        return (income ?? 0) - (expenses ?? 0)
    }
    var hasContent: Bool { (income ?? 0) > 0 || (expenses ?? 0) > 0 }
    var urgency: DSUrgency { (net ?? 0) < 0 ? .attention : .normal }

    func format(_ v: Double) -> String { Summaries.money(v, currency) }

    /// From the shared month income (`MoneyIncome`, the same numbers the Money page shows).
    /// `ymcaKnown` / `lawnBrosKnown` say whether that source could be read at all (Calendar allowed,
    /// signed in); a readable source with no line this month is a real $0.
    static func from(_ m: MoneyIncome.Month, ymcaKnown: Bool, lawnBrosKnown: Bool, currency: String = "USD") -> MoneySnapshot {
        let amount: (String) -> Double = { id in m.lines.first { $0.id == id }?.amount ?? 0 }
        return MoneySnapshot(ymca: ymcaKnown ? amount("ymca") : nil, lawnBros: lawnBrosKnown ? amount("lawnbros") : nil,
                             expenses: m.expenses, currency: currency)
    }
}

// MARK: - Check-in

struct CheckinSnapshot: Equatable, Sendable {
    var type: String      // morning | evening
    var mood: Int?
    var energy: Int?
    var isDone: Bool { mood != nil && energy != nil }
    var title: String { type == "morning" ? "Morning check-in" : "Evening check-in" }

    static func build(checkins: [Checkin], now: Date, calendar: Calendar) -> CheckinSnapshot {
        let type = EverydayStore.currentType(now: now, calendar: calendar)
        let day = LifeCoding.dayString(EverydayStore.checkinDay(type: type, now: now, calendar: calendar), calendar: calendar)
        let c = checkins.first { $0.date == day && $0.type == type }
        return CheckinSnapshot(type: type, mood: c?.mood, energy: c?.energy)
    }
}

// MARK: - Smart order

/// "Move what matters now to the top". Simple, readable rules; pinned widgets keep their slot.
enum SmartOrder {
    struct Context: Equatable, Sendable {
        /// Minutes until the next YMCA shift starts (nil = none soon / unknown).
        var minutesToShift: Int?
        var inShift = false
        /// No calendar event right now.
        var isFree = true
        var leadsWaiting = 0
        var overdueTasks = 0
        var hour = 12
    }

    static func score(_ kind: ForgeWidgetKind, _ c: Context) -> Int {
        let shiftSoon = c.inShift || (c.minutesToShift.map { $0 <= 120 } ?? false)
        switch kind {
        case .paycheck: return shiftSoon ? 100 : 0
        case .nowNext: return shiftSoon ? 90 : (c.isFree ? 0 : 40)
        case .lawnBros: return (c.isFree && !shiftSoon && c.leadsWaiting > 0) ? 80 : 0
        case .tasks: return c.overdueTasks > 0 ? 60 : 0
        case .checkin: return (c.hour < 10 || c.hour >= 20) ? 30 : 0
        default: return 0
        }
    }

    /// Unpinned entries sorted by score (stable); pinned entries stay at their index.
    static func apply(_ entries: [HomeEntry], _ c: Context) -> [HomeEntry] {
        let movable = entries.enumerated().filter { !$0.element.isPinned }
        let sorted = movable.sorted { a, b in
            let sa = scoreOf(a.element, c), sb = scoreOf(b.element, c)
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map(\.element)
        var out = entries
        var it = sorted.makeIterator()
        for (i, e) in entries.enumerated() where !e.isPinned {
            if let next = it.next() { out[i] = next }
        }
        return out
    }

    private static func scoreOf(_ e: HomeEntry, _ c: Context) -> Int {
        if case .widget(let w) = e { return score(w.kind, c) }
        return 0
    }
}

// MARK: - Right now

/// The single most relevant thing right now, for the card at the top of Home.
struct RightNowPick: Equatable, Sendable {
    enum Target: Equatable, Sendable { case event(String), shift, task(WidgetTask), gym, nothing }

    var symbol: String
    var title: String
    var detail: String?
    var urgency: DSUrgency = .normal
    /// 0...1 when the item is happening now.
    var progress: Double?
    var target: Target
    /// What widgets below should leave out ("event:<id>", "item:<uuid>", "reminder:<uuid>", "shift:<id>", "gym").
    var covered: Set<String> = []

    /// Current event → shift within 2h → next event within 90 min → overdue task → next event today →
    /// gym when it's a training day and not trained yet → free.
    /// `hidePay`: the Money area is locked with Face ID, so a shift shows no dollar amount.
    static func pick(events: [CalEvent]?, shifts: [PayShift], overdue: [WidgetTask], gym: GymSnapshot?, isTrainingDay: Bool,
                     now: Date, calendar: Calendar, hidePay: Bool = false) -> RightNowPick {
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let timed = (events ?? []).filter { !$0.isAllDay && $0.end > now && $0.start < endOfDay }.sorted { $0.start < $1.start }
        if let c = timed.first(where: { $0.start <= now }) {
            let left = WidgetFormat.minutes(now, c.end)
            let span = max(60, c.end.timeIntervalSince(c.start))
            return RightNowPick(symbol: "calendar", title: c.title, detail: "Now · \(WidgetFormat.duration(minutes: left)) left",
                                progress: min(1, now.timeIntervalSince(c.start) / span), target: .event(c.id), covered: ["event:" + c.id])
        }
        if let s = shifts.filter({ $0.start > now && $0.start.timeIntervalSince(now) <= 2 * 3600 }).min(by: { $0.start < $1.start }) {
            let mins = WidgetFormat.minutes(now, s.start)
            return RightNowPick(symbol: "figure.pool.swim", title: s.title,
                                detail: "Shift in \(WidgetFormat.duration(minutes: mins))" + (hidePay ? "" : " · \(WidgetFormat.money(s.pay))"),
                                urgency: mins <= 30 ? .attention : .normal, target: .shift, covered: ["shift:" + s.id, "event:" + s.id])
        }
        if let n = timed.first, n.start.timeIntervalSince(now) <= 90 * 60 {
            return RightNowPick(symbol: "calendar", title: n.title,
                                detail: "In \(WidgetFormat.duration(minutes: WidgetFormat.minutes(now, n.start))) · \(WidgetFormat.clock(n.start, calendar: calendar))",
                                target: .event(n.id), covered: ["event:" + n.id])
        }
        if let t = overdue.first {
            let more = overdue.count - 1
            return RightNowPick(symbol: "exclamationmark.circle", title: t.title,
                                detail: "Overdue" + (more > 0 ? " · \(more) more" : ""), urgency: .attention, target: .task(t), covered: [t.id])
        }
        if let n = timed.first {
            return RightNowPick(symbol: "calendar", title: n.title, detail: "Next at \(WidgetFormat.clock(n.start, calendar: calendar))",
                                target: .event(n.id), covered: ["event:" + n.id])
        }
        if let g = gym, isTrainingDay, !g.trainedToday {
            return RightNowPick(symbol: "dumbbell", title: "\(g.focus.display) day", detail: g.reason, target: .gym, covered: ["gym"])
        }
        return RightNowPick(symbol: "sun.max", title: events == nil ? "Nothing urgent" : "Free the rest of today",
                            detail: nil, target: .nothing)
    }
}
