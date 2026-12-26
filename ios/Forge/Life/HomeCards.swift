import Foundation

// Home's customizable cards: what each area card shows (`areas.config.card`), its size, the opt-in
// widget cards (stored on this device) and how they're ordered together. Pure, unit-tested.
// Never invents numbers: no data means "–" with one calm line.

enum HomeCards {
    /// What an area card shows. Stored as `config.card.show`.
    enum Show: String, CaseIterable, Identifiable, Sendable {
        case auto, open, overdue, nextDue = "next_due", habits, metric, logs, revenue = "job_revenue"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .auto: return "Automatic"
            case .open: return "Open items"
            case .overdue: return "Overdue"
            case .nextDue: return "Next due item"
            case .habits: return "Habits done today"
            case .metric: return "A metric's latest value"
            case .logs: return "Logs this week"
            case .revenue: return "Job revenue this week"
            }
        }
    }

    /// Small = half width in the grid; wide = full width with a secondary line and a sparkline.
    enum Size: String, CaseIterable, Identifiable, Sendable {
        case small, wide
        var id: String { rawValue }
        var title: String { self == .small ? "Small" : "Wide" }
    }

    struct Choice: Equatable, Sendable {
        var show: Show = .auto
        var metric: String? = nil
        var size: Size = .small
    }

    /// What a card shows: the hero (one number + one line) and, for wide cards, a sparkline.
    struct Card: Equatable, Sendable {
        var hero: Summaries.Hero
        var spark: [Double] = []
    }

    // MARK: Stored choice (areas.config.card = {show, metric, size})

    static func choice(_ config: JSONValue) -> Choice {
        let card = config["card"] ?? .null
        return Choice(show: card["show"]?.string.flatMap(Show.init(rawValue:)) ?? .auto,
                      metric: card["metric"]?.string,
                      size: card["size"]?.string.flatMap(Size.init(rawValue:)) ?? .small)
    }

    /// The area's config with `card` replaced; every other key stays.
    static func config(_ config: JSONValue, with c: Choice) -> JSONValue {
        config.setting("card", .object(["show": .string(c.show.rawValue), "metric": .of(c.show == .metric ? c.metric : nil),
                                        "size": .string(c.size.rawValue)]))
    }

    /// "Automatic · Small" for the Edit Home row.
    static func summary(_ c: Choice) -> String {
        let what = c.show == .metric ? (c.metric.map { MetricNames.name($0) } ?? Show.metric.title) : c.show.title
        return what + " · " + c.size.title
    }

    /// Distinct metric names in an area, most recently recorded first (for the metric picker).
    static func metricNames(_ metrics: [Metric]) -> [String] {
        var seen = Set<String>()
        return metrics.sorted { $0.recordedAt > $1.recordedAt }.compactMap { seen.insert($0.name).inserted ? $0.name : nil }
    }

    // MARK: Area card content

    static func content(_ d: Summaries.AreaData, choice: Choice, streaks: [HabitStreak] = [],
                        now: Date = Date(), calendar: Calendar = .current) -> Card {
        switch choice.show {
        case .auto: return auto(d, streaks: streaks, now: now, calendar: calendar)
        case .open: return Card(hero: openHero(d, now: now, calendar: calendar))
        case .overdue: return Card(hero: overdueHero(d, now: now, calendar: calendar))
        case .nextDue: return Card(hero: nextDueHero(d, now: now, calendar: calendar))
        case .habits:
            return Card(hero: habitsHero(d, streaks: streaks, now: now, calendar: calendar)
                        ?? Summaries.Hero(value: "–", label: "habits today", secondary: "No habits yet"),
                        spark: habitSpark(d, now: now, calendar: calendar))
        case .metric:
            let name = choice.metric ?? metricNames(d.metrics).first
            return metricCard(name, d.metrics, now: now, calendar: calendar)
        case .logs: return Card(hero: logsHero(d, now: now, calendar: calendar), spark: logSpark(d.logs, now: now, calendar: calendar))
        case .revenue: return Card(hero: Summaries.jobRevenueHero(d, now: now, calendar: calendar))
        }
    }

    /// Automatic: the fixed heroes that already work (gym, health, nutrition, money, goals, a chosen
    /// hero_metric) stay; habits, dev/tasks and custom areas get a better pick.
    static func auto(_ d: Summaries.AreaData, streaks: [HabitStreak] = [], now: Date, calendar: Calendar) -> Card {
        let config = d.area.config
        let fixed = config["hero_metric"] != nil || config["targets"] != nil || Summaries.isHealthArea(d.area)
            || ["gym", "goals", "finance"].contains(d.area.kind)
        if !fixed {
            switch d.area.kind {
            case "habits":
                if let h = habitsHero(d, streaks: streaks, now: now, calendar: calendar) {
                    return Card(hero: h, spark: habitSpark(d, now: now, calendar: calendar))
                }
            case "dev", "tasks":
                if d.items.contains(where: { !$0.isHabit }) { return Card(hero: tasksHero(d, now: now, calendar: calendar)) }
            default:
                if let name = metricNames(d.metrics).first { return metricCard(name, d.metrics, now: now, calendar: calendar) }
                if !d.logs.isEmpty { return Card(hero: logsHero(d, now: now, calendar: calendar), spark: logSpark(d.logs, now: now, calendar: calendar)) }
            }
        }
        let hero = Summaries.hero(d, now: now, calendar: calendar)
        let spark = hero.trend.isEmpty && hero.label == "logs this week" ? logSpark(d.logs, now: now, calendar: calendar) : hero.trend
        return Card(hero: hero, spark: spark)
    }

    // MARK: Heroes

    private static func openItems(_ d: Summaries.AreaData) -> [Item] { d.items.filter { !$0.isDone && !$0.isHabit } }

    static func openHero(_ d: Summaries.AreaData, now: Date, calendar: Calendar) -> Summaries.Hero {
        let open = openItems(d)
        let overdue = open.filter { Summaries.isOverdue($0, now: now, calendar: calendar) }.count
        return Summaries.Hero(value: "\(open.count)", label: open.count == 1 ? "open item" : "open items",
                              secondary: overdue > 0 ? "\(overdue) overdue" : open.isEmpty ? "All clear" : nil,
                              status: overdue > 0 ? .overdue : .none)
    }

    static func overdueHero(_ d: Summaries.AreaData, now: Date, calendar: Calendar) -> Summaries.Hero {
        let overdue = openItems(d).filter { Summaries.isOverdue($0, now: now, calendar: calendar) }
            .sorted { ($0.dueDate ?? .distantPast) < ($1.dueDate ?? .distantPast) }
        return Summaries.Hero(value: "\(overdue.count)", label: "overdue",
                              secondary: overdue.first?.title ?? "Nothing overdue", status: overdue.isEmpty ? .none : .overdue)
    }

    /// The open item due soonest: its day as the hero ("Today", "Overdue"), its title as the line.
    static func nextDueHero(_ d: Summaries.AreaData, now: Date, calendar: Calendar) -> Summaries.Hero {
        let dated = openItems(d).filter { $0.dueDate != nil }.sorted { $0.dueDate! < $1.dueDate! }
        guard let next = dated.first, let due = next.dueDate else {
            return Summaries.Hero(value: "–", label: "next due", secondary: "Nothing scheduled")
        }
        let late = Summaries.isOverdue(next, now: now, calendar: calendar)
        return Summaries.Hero(value: late ? "Overdue" : dueDay(due, now: now, calendar: calendar), label: "next due",
                              secondary: next.title, status: late ? .overdue : .none)
    }

    /// Dev / tasks: open count, with the next due title (or "All clear" when everything is done).
    static func tasksHero(_ d: Summaries.AreaData, now: Date, calendar: Calendar) -> Summaries.Hero {
        let open = openItems(d)
        guard !open.isEmpty else { return Summaries.Hero(value: "0", label: "open items", secondary: "All clear") }
        let overdue = open.filter { Summaries.isOverdue($0, now: now, calendar: calendar) }.count
        let next = open.filter { $0.dueDate != nil }.min { $0.dueDate! < $1.dueDate! }
        let line: String? = next.map { item in
            let when = Summaries.isOverdue(item, now: now, calendar: calendar) ? "overdue" : dueDay(item.dueDate!, now: now, calendar: calendar).lowercased()
            return "Next: \(item.title), \(when)"
        } ?? (overdue > 0 ? "\(overdue) overdue" : nil)
        return Summaries.Hero(value: "\(open.count)", label: open.count == 1 ? "open item" : "open items",
                              secondary: line, status: overdue > 0 ? .overdue : .none)
    }

    /// Habits done today out of all, with how many are left or the best current streak. nil without habits.
    static func habitsHero(_ d: Summaries.AreaData, streaks: [HabitStreak], now: Date, calendar: Calendar) -> Summaries.Hero? {
        let habits = d.items.filter { $0.isHabit && !$0.isDone }
        guard !habits.isEmpty else { return nil }
        let byId = Dictionary(streaks.map { ($0.itemId, $0) }, uniquingKeysWith: { a, _ in a })
        let done = habits.filter { byId[$0.id]?.doneToday ?? Summaries.isLoggedToday($0, d.logs, now: now, calendar: calendar) }.count
        let left = habits.count - done
        let best = habits.compactMap { byId[$0.id] }.filter { $0.current > 0 }.max { $0.current < $1.current }
        let streak = best.map { "\($0.current)-\($0.unit ?? "day") streak" }
        let line: String
        if left == 0 { line = streak.map { "All done · " + $0 } ?? "All done today" }
        else { line = "\(left) left today" + (streak.map { " · " + $0 } ?? "") }
        return Summaries.Hero(value: "\(done)/\(habits.count)", label: "habits today", secondary: line,
                              progress: Double(done) / Double(habits.count), status: left == 0 ? .good : .none)
    }

    static func logsHero(_ d: Summaries.AreaData, now: Date, calendar: Calendar) -> Summaries.Hero {
        let week = d.logs.filter { $0.loggedAt > now.addingTimeInterval(-7 * 86_400) && $0.loggedAt <= now }.count
        guard let last = d.logs.max(by: { $0.loggedAt < $1.loggedAt }) else {
            return Summaries.Hero(value: "0", label: "logs this week", secondary: "No logs yet")
        }
        return Summaries.Hero(value: "\(week)", label: "logs this week",
                              secondary: "Last log " + Summaries.relative(last.loggedAt, now: now, calendar: calendar))
    }

    /// A metric's latest value with its trend; "–" with "No entries yet" when it has none.
    static func metricCard(_ name: String?, _ metrics: [Metric], now: Date, calendar: Calendar) -> Card {
        guard let name, var h = Summaries.metricHero(name, metrics) else {
            return Card(hero: Summaries.Hero(value: "–", label: name.map { MetricNames.name($0) } ?? "metric", secondary: "No entries yet"))
        }
        if let last = metrics.filter({ $0.name == name }).max(by: { $0.recordedAt < $1.recordedAt }) {
            h.secondary = MetricNames.name(name) + ", " + Summaries.relative(last.recordedAt, now: now, calendar: calendar)
        }
        return Card(hero: h, spark: h.trend)
    }

    // MARK: Sparklines (14 days, oldest first)

    static func logSpark(_ logs: [LogEntry], now: Date, calendar: Calendar, days: Int = 14) -> [Double] {
        guard !logs.isEmpty else { return [] }
        return dailyCounts(logs.map(\.loggedAt), now: now, calendar: calendar, days: days)
    }

    static func habitSpark(_ d: Summaries.AreaData, now: Date, calendar: Calendar, days: Int = 14) -> [Double] {
        let ids = Set(d.items.filter(\.isHabit).map(\.id))
        let dates = d.logs.filter { log in log.itemId.map { ids.contains($0) } ?? false }.map(\.loggedAt)
        return dates.isEmpty ? [] : dailyCounts(dates, now: now, calendar: calendar, days: days)
    }

    static func dailyCounts(_ dates: [Date], now: Date, calendar: Calendar, days: Int) -> [Double] {
        let start = calendar.startOfDay(for: now)
        return (0..<days).reversed().map { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: start) else { return 0 }
            return Double(dates.filter { calendar.isDate($0, inSameDayAs: day) }.count)
        }
    }

    /// "Today", "Tomorrow", a weekday within a week, else a short date.
    static func dueDay(_ d: Date, now: Date, calendar: Calendar) -> String {
        Overview.day(d, now: now, calendar: calendar).capitalizedFirst
    }

    /// "45m", "1h 20m".
    static func minutes(_ m: Int) -> String {
        m < 60 ? "\(m)m" : (m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m")
    }
}

// MARK: Widget cards (opt-in, added from Edit Home → Add card)

enum HomeWidget: String, CaseIterable, Identifiable, Codable, Sendable {
    case today, reminders, people, money, habits, focus, lawnBros = "lawn_bros", inbox, paycheck

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .reminders: return "Reminders"
        case .people: return "People to reach out to"
        case .money: return "Money this month"
        case .habits: return "Habits left today"
        case .focus: return "Focus time today"
        case .lawnBros: return "Lawn Bros"
        case .inbox: return "Inbox"
        case .paycheck: return "YMCA pay"
        }
    }

    /// Short name on the card itself.
    var cardTitle: String {
        switch self {
        case .people: return "People"
        case .money: return "Money"
        case .habits: return "Habits"
        case .focus: return "Focus"
        default: return title
        }
    }

    var symbol: String {
        switch self {
        case .today: return "sun.max"
        case .reminders: return "bell"
        case .people: return "person.2"
        case .money: return "creditcard"
        case .habits: return "flame"
        case .focus: return "timer"
        case .lawnBros: return "leaf"
        case .inbox: return "tray"
        case .paycheck: return "dollarsign.circle"
        }
    }

    var blurb: String {
        switch self {
        case .today: return "Next event and what's due"
        case .reminders: return "Overdue and due today"
        case .people: return "Friends you haven't talked to in a while"
        case .money: return "Spent this month against your budget"
        case .habits: return "How many are left today"
        case .focus: return "Minutes focused today"
        case .lawnBros: return "Today's jobs and leads waiting"
        case .inbox: return "Captures waiting to be filed"
        case .paycheck: return "Next paycheck from your Calendar shifts"
        }
    }

    /// Everything a widget card reads, gathered by Home from the stores (nothing fetched here).
    struct Inputs: Sendable {
        var now = Date()
        var today = Summaries.Today()
        /// nil when the calendar is off or not allowed.
        var events: [CalEvent]? = nil
        var friends: [Friend] = []
        var budget: BudgetStatus? = nil
        /// Open habits (any area); 0 shows "No habits yet".
        var habitCount = 0
        var focusMinutesToday = 0
        var focusRunningArea: String? = nil
        var focusEndsAt: Date? = nil
        var lawnBrosSignedIn = false
        var lawnBrosJobsToday = 0
        var lawnBrosLeads = 0
        var inboxCount = 0
        /// nil without Calendar access (never a made-up $0).
        var paycheck: PaycheckEstimate? = nil
        /// Income this month (YMCA pay, Lawn Bros); nil or empty when neither source is connected.
        var income: MoneyIncome.Month? = nil
    }

    func card(_ i: Inputs, calendar: Calendar = .current) -> HomeCards.Card {
        typealias Hero = Summaries.Hero
        let t = i.today
        switch self {
        case .today:
            let due = t.dueToday + t.remindersAhead
            return HomeCards.Card(hero: Hero(value: "\(due)", label: "due today",
                                             secondary: Self.nextEventLine(i.events, now: i.now, calendar: calendar)
                                                ?? (t.allOverdue > 0 ? "\(t.allOverdue) overdue" : nil),
                                             status: t.allOverdue > 0 ? .overdue : .none))
        case .reminders:
            if t.remindersOverdue > 0 {
                return HomeCards.Card(hero: Hero(value: "\(t.remindersOverdue)", label: "overdue",
                                                 secondary: t.remindersAhead > 0 ? "\(t.remindersAhead) more today" : "Reminders overdue",
                                                 status: .overdue))
            }
            return HomeCards.Card(hero: Hero(value: "\(t.remindersAhead)", label: "reminders today",
                                             secondary: t.remindersAhead == 0 ? "Nothing due" : nil))
        case .people:
            let due = i.friends.filter(\.due)
            guard !i.friends.isEmpty else { return HomeCards.Card(hero: Hero(value: "–", label: "to reach out to", secondary: "No people yet")) }
            let first = due.first { $0.daysSince != nil } ?? due.first
            let line = first.map { f in f.name + (f.daysSince.map { ", \($0) day\($0 == 1 ? "" : "s")" } ?? "") } ?? "Everyone's up to date"
            return HomeCards.Card(hero: Hero(value: "\(due.count)", label: "to reach out to", secondary: line))
        case .money:
            // Income known: net = income − spent, with both shown (sources are on the Money page).
            if let inc = i.income, !inc.isEmpty {
                let currency = i.budget?.currency ?? "USD"
                let spent = i.budget?.spent ?? inc.expenses ?? 0
                let net = inc.income - spent
                return HomeCards.Card(hero: Hero(value: Summaries.money(net, currency), label: "net this month",
                                                 secondary: Summaries.money(inc.income, currency) + " in · " + Summaries.money(spent, currency) + " out",
                                                 status: net < 0 ? .overdue : .none))
            }
            guard let b = i.budget else { return HomeCards.Card(hero: Hero(value: "–", label: "spent this month", secondary: "No spending yet")) }
            let currency = b.currency ?? "USD"
            let line = b.monthlyBudget.map { "of " + Summaries.money($0, currency) } ?? b.daysLeft.map { SiriSpeech.count($0, "day") + " left" }
            return HomeCards.Card(hero: Hero(value: Summaries.money(b.spent, currency), label: "spent this month", secondary: line,
                                             progress: b.monthlyBudget.map { b.spent / max($0, 1) },
                                             status: b.monthlyBudget.map { b.spent > $0 ? .overdue : .none } ?? .none))
        case .habits:
            guard i.habitCount > 0 else { return HomeCards.Card(hero: Hero(value: "–", label: "habits left today", secondary: "No habits yet")) }
            let left = min(t.habitsLeft, i.habitCount)
            return HomeCards.Card(hero: Hero(value: "\(left)", label: left == 1 ? "habit left today" : "habits left today",
                                             secondary: left == 0 ? "All done today" : nil,
                                             progress: Double(i.habitCount - left) / Double(i.habitCount), status: left == 0 ? .good : .none))
        case .focus:
            let running = i.focusRunningArea.map { area in area + (i.focusEndsAt.map { " until " + ReminderDates.clock($0, calendar: calendar) } ?? "") }
            return HomeCards.Card(hero: Hero(value: HomeCards.minutes(i.focusMinutesToday), label: "focus today",
                                             secondary: running ?? (i.focusMinutesToday == 0 ? "No focus yet today" : nil)))
        case .lawnBros:
            guard i.lawnBrosSignedIn else { return HomeCards.Card(hero: Hero(value: "–", label: "Lawn Bros", secondary: "Sign in")) }
            let leads = i.lawnBrosLeads
            return HomeCards.Card(hero: Hero(value: "\(i.lawnBrosJobsToday)", label: i.lawnBrosJobsToday == 1 ? "job today" : "jobs today",
                                             secondary: leads == 0 ? "No leads waiting" : "\(leads) lead\(leads == 1 ? "" : "s") waiting",
                                             status: leads > 0 ? .behind : .none))
        case .inbox:
            return HomeCards.Card(hero: Hero(value: "\(i.inboxCount)", label: "to file", secondary: i.inboxCount == 0 ? "Inbox clear" : nil))
        case .paycheck:
            guard let p = i.paycheck else { return HomeCards.Card(hero: Hero(value: "–", label: "next paycheck", secondary: "Allow Calendar to estimate")) }
            let day = p.payday.formatted(.dateTime.month(.abbreviated).day())
            // Only ended shifts are earned; with shifts still ahead the total is labeled a projection.
            let split = PaycheckLogic.split(p, at: i.now)
            return HomeCards.Card(hero: Hero(value: PaycheckLogic.money(p.gross), label: (split.isFinal ? "on " : "projected for ") + day,
                                             secondary: p.shifts.isEmpty ? "No shifts found yet"
                                                : PaycheckLogic.earnedVsProjected(split) ?? PaycheckLogic.summary(shifts: p.shifts.count, hours: p.hours)))
        }
    }

    /// "Now: Standup", "Dentist at 4 PM", "Nothing else on your calendar"; nil without calendar data.
    static func nextEventLine(_ events: [CalEvent]?, now: Date, calendar: Calendar) -> String? {
        guard let events else { return nil }
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let timed = events.filter { !$0.isAllDay && $0.end > now && $0.start < end }.sorted { $0.start < $1.start }
        if let current = timed.first(where: { $0.start <= now }) { return "Now: " + current.title }
        if let next = timed.first { return next.title + " at " + ReminderDates.clock(next.start, calendar: calendar) }
        return "Nothing else on your calendar"
    }

    /// Minutes of focus finished today (focus logs carry data.minutes once ended).
    static func focusMinutes(_ logs: [LogEntry], now: Date = Date(), calendar: Calendar = .current) -> Int {
        logs.filter { log in
            let flag = log.data["focus"]
            return (flag?.bool == true || flag?.string == "true") && calendar.isDate(log.loggedAt, inSameDayAs: now)
        }.compactMap { $0.data["minutes"]?.int }.reduce(0, +)
    }
}

// MARK: Order of area cards and widget cards together

enum HomeLayout {
    enum Entry: Hashable, Identifiable, Sendable {
        case area(UUID), widget(HomeWidget)
        var id: String {
            switch self {
            case .area(let id): return "a:" + id.uuidString.lowercased()
            case .widget(let w): return "w:" + w.rawValue
            }
        }
    }

    /// What's saved on this device: the order (entry ids), the added widgets and which widgets are wide.
    struct Saved: Codable, Equatable, Sendable {
        var order: [String] = []
        var widgets: [HomeWidget] = []
        var wide: [HomeWidget] = []

        static func decode(_ s: String) -> Saved {
            (s.data(using: .utf8)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        }
        var encoded: String { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }

        /// Adds a widget at the top (no-op if already there).
        mutating func add(_ w: HomeWidget) {
            guard !widgets.contains(w) else { return }
            widgets.append(w)
            order.removeAll { $0 == Entry.widget(w).id }
            order.insert(Entry.widget(w).id, at: 0)
        }

        mutating func remove(_ w: HomeWidget) {
            widgets.removeAll { $0 == w }
            wide.removeAll { $0 == w }
            order.removeAll { $0 == Entry.widget(w).id }
        }

        mutating func setWide(_ w: HomeWidget, _ on: Bool) {
            wide.removeAll { $0 == w }
            if on { wide.append(w) }
        }
    }

    /// Widgets keep their saved slots; area slots are filled in the areas' own order (sort_order, which
    /// syncs), so a reorder on another device still shows up. New areas and widgets go at the end.
    static func merge(order: [String], areas: [UUID], widgets: [HomeWidget]) -> [Entry] {
        var queue = areas[...]
        var placed = Set<HomeWidget>()
        var out: [Entry] = []
        for token in order {
            if token.hasPrefix("w:"), let w = HomeWidget(rawValue: String(token.dropFirst(2))), widgets.contains(w), !placed.contains(w) {
                out.append(.widget(w))
                placed.insert(w)
            } else if token.hasPrefix("a:"), let next = queue.popFirst() {
                out.append(.area(next))
            }
        }
        out += queue.map { .area($0) }
        out += widgets.filter { !placed.contains($0) }.map { .widget($0) }
        return out
    }

    /// Rows for the grid: a wide card takes a row; small cards pair up in order.
    static func rows(wide: [Bool]) -> [[Int]] {
        var rows: [[Int]] = []
        var pending: Int?
        for (i, w) in wide.enumerated() {
            if w {
                if let p = pending { rows.append([p]); pending = nil }
                rows.append([i])
            } else if let p = pending {
                rows.append([p, i]); pending = nil
            } else {
                pending = i
            }
        }
        if let p = pending { rows.append([p]) }
        return rows
    }
}
