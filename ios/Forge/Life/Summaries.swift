import Foundation

/// Glance-layer numbers, computed locally from loaded rows. Pure functions, unit-tested on Linux.
enum Summaries {
    enum Status: Equatable, Sendable { case none, good, behind, overdue }

    /// The one hero stat an area card shows.
    struct Hero: Equatable, Sendable {
        var value: String
        var label: String
        var secondary: String?
        var progress: Double?      // ring, 0...1
        var trend: [Double] = []   // sparkline
        var status: Status = .none
        /// Nothing to show yet ("–", "nothing yet"): Home folds these cards into one quiet row.
        var isEmpty: Bool { value == "–" && label == "nothing yet" }
    }

    struct Today: Equatable, Sendable {
        var dueToday = 0
        var overdue = 0
        var remindersDue = 0
        /// Of `remindersDue`, the ones already late (date-only reminders only after their day ends).
        var remindersOverdue = 0
        var habitsLeft = 0
        var isClear: Bool { dueToday + overdue + remindersDue + habitsLeft == 0 }
        /// Everything late (to-dos and reminders): the one overdue number Home, widgets, Siri and the assistant share.
        var allOverdue: Int { overdue + remindersOverdue }
        /// Reminders still ahead today (not yet late).
        var remindersAhead: Int { max(0, remindersDue - remindersOverdue) }
    }

    /// Inputs for one area (pre-filtered by the store).
    struct AreaData: Sendable {
        var area: Area
        var items: [Item] = []
        var logs: [LogEntry] = []
        var metrics: [Metric] = []
        /// Gym only: workouts this week and the weekly target (from the existing Hevy analysis).
        var workoutsThisWeek: Int?
        var weeklyTarget: Int?
        /// Gym only: today's readiness (0-100) for "skip or push today?".
        var readiness: Int?
        /// Finance only: income this month (YMCA pay, Lawn Bros), see `MoneyIncome`.
        var income: MoneyIncome.Month? = nil
    }

    // MARK: Hero stat

    static func hero(_ d: AreaData, now: Date = Date(), calendar: Calendar = .current) -> Hero {
        let config = d.area.config
        // A job board (e.g. a lawn care business): money earned from jobs finished this week.
        if config["hero_metric"]?.string == jobRevenueKey { return jobRevenueHero(d, now: now, calendar: calendar) }
        // Health keeps one fixed main metric (readiness, never a stale one); open items are only a secondary label.
        let heroMetric = config["hero_metric"]?.string
        // Nutrition (an area with daily targets): today's intake against its target, never a guess.
        if heroMetric == nil, config["targets"] != nil { return nutritionHero(d, now: now, calendar: calendar) }
        if isHealthArea(d.area), heroMetric == nil || heroMetric == "readiness" { return healthHero(d, now: now, calendar: calendar) }
        // An explicit metric to feature, e.g. {"hero_metric": "sleep_hours"}.
        if let name = heroMetric, let h = metricHero(name, d.metrics) { return h }

        switch d.area.kind {
        case "gym":
            let done = d.workoutsThisWeek ?? 0
            let target = max(1, config["weekly_target"]?.int ?? d.weeklyTarget ?? 3)
            let behind = done < expectedByNow(target: target, now: now, calendar: calendar)
            // "0/3" with "workouts this week": no readiness word here, it read like the Push split.
            return Hero(value: "\(done)/\(target)", label: "workouts this week",
                        progress: Double(done) / Double(target),
                        status: done >= target ? .good : behind ? .behind : .none)
        case "habits":
            let habits = d.items.filter { $0.isHabit && !$0.isDone }
            if !habits.isEmpty {
                let doneToday = habits.filter { isLoggedToday($0, d.logs, now: now, calendar: calendar) }.count
                return Hero(value: "\(doneToday)/\(habits.count)", label: "habits today", progress: Double(doneToday) / Double(habits.count),
                            status: doneToday == habits.count ? .good : .none)
            }
        case "goals":
            let goals = d.items.filter { $0.parentId == nil && !$0.isDone }
            if !goals.isEmpty {
                let avg = goals.map(\.progress).reduce(0, +) / goals.count
                return Hero(value: "\(avg)%", label: goals.count == 1 ? goals[0].title : "average across \(goals.count) goals",
                            progress: Double(avg) / 100)
            }
        case "finance":
            let spent = monthTotal("expense", d.metrics, now: now, calendar: calendar)
            // Income known (YMCA pay, Lawn Bros): net this month = income − expenses logged here.
            if let income = d.income, !income.isEmpty {
                let currency = config["currency"]?.string ?? "USD"
                let net = income.income - spent
                return Hero(value: money(net, currency), label: "net this month",
                            secondary: "\(money(income.income, currency)) in · \(money(spent, currency)) out",
                            status: net < 0 ? .overdue : .none)
            }
            if spent > 0 || d.metrics.contains(where: { $0.name == "expense" }) {
                let currency = config["currency"]?.string ?? "USD"
                let budget = config["monthly_budget"]?.double
                return Hero(value: money(spent, currency), label: "spent this month",
                            secondary: budget.map { "of \(money($0, currency))" },
                            progress: budget.map { spent / max($0, 1) },
                            status: budget.map { spent > $0 ? .overdue : .none } ?? .none)
            }
        default:
            break
        }

        let open = d.items.filter { !$0.isDone }
        if !open.isEmpty {
            let overdue = open.filter { isOverdue($0, now: now, calendar: calendar) }.count
            return Hero(value: "\(open.count)", label: open.count == 1 ? "open item" : "open items",
                        secondary: overdue > 0 ? "\(overdue) overdue" : nil, status: overdue > 0 ? .overdue : .none)
        }
        if let latest = d.metrics.max(by: { $0.recordedAt < $1.recordedAt }), let h = metricHero(latest.name, d.metrics) { return h }
        if let last = d.logs.max(by: { $0.loggedAt < $1.loggedAt }) {
            return Hero(value: "\(d.logs.filter { $0.loggedAt > now.addingTimeInterval(-7 * 86_400) }.count)", label: "logs this week",
                        secondary: "last \(relative(last.loggedAt, now: now, calendar: calendar))")
        }
        return Hero(value: "–", label: "nothing yet")
    }

    /// The Apple Health area ("Health", created by HealthKitIntegration), or any area of kind "health".
    static func isHealthArea(_ area: Area) -> Bool {
        area.kind == "health" || area.name.caseInsensitiveCompare("Health") == .orderedSame
    }

    /// Readiness when it's known for today (passed in, or today's stored "readiness" metric, which the app
    /// only writes when the score rests on recent body data); otherwise "–" with "Not enough data". Never a stale score.
    static func healthHero(_ d: AreaData, now: Date, calendar: Calendar) -> Hero {
        // Only points with body data behind them (old builds saved training-load-only scores like 100).
        let stored = ReadinessGate.supportedMetrics(d.metrics, calendar: calendar)
            .filter { $0.name == "readiness" && calendar.isDate($0.recordedAt, inSameDayAs: now) }
            .max { $0.recordedAt < $1.recordedAt }.map { Int($0.value.rounded()) }
        let open = d.items.filter { !$0.isDone }.count
        let openLabel: String? = open == 0 ? nil : open == 1 ? "1 open item" : "\(open) open items"
        guard let score = d.readiness ?? stored else {
            return Hero(value: "–", label: "readiness", secondary: ["No data", openLabel].compactMap { $0 }.joined(separator: " · "))
        }
        return Hero(value: "\(score)", label: "readiness", secondary: openLabel, progress: Double(max(0, min(100, score))) / 100)
    }

    /// The first target logged today (else the first target): "80" with "g protein today" and "of 140 g".
    static func nutritionHero(_ d: AreaData, now: Date, calendar: Calendar, imperial: Bool = WaterUnits.imperial) -> Hero {
        let targets = Nutrition.targets(config: d.area.config, metrics: d.metrics, now: now, calendar: calendar)
            .map { $0.inDisplayUnits(imperial: imperial) }   // water in fl oz when imperial is on
        guard let t = targets.first(where: { $0.today > 0 }) ?? targets.first else { return Hero(value: "–", label: "nothing yet") }
        return Hero(value: number(t.today), label: "\(t.unit) \(t.label.lowercased()) today",
                    secondary: "of \(number(t.goal)) \(t.unit) \(t.label.lowercased())",
                    progress: t.progress, status: t.goal > 0 && t.today >= t.goal ? .good : .none)
    }

    /// Latest value of a metric with a 14-point trend.
    /// config.hero_metric value for a job board: jobs are items with data.price; done = paid/finished.
    static let jobRevenueKey = "job_revenue"

    /// Sum of data.price over jobs completed this (Monday-start) week; secondary line counts jobs still booked this week.
    static func jobRevenueHero(_ d: AreaData, now: Date, calendar: Calendar) -> Hero {
        var cal = calendar
        cal.firstWeekday = 2
        let jobs = d.items.filter { !$0.isHabit && $0.parentId == nil }
        func thisWeek(_ date: Date?) -> Bool { date.map { cal.isDate($0, equalTo: now, toGranularity: .weekOfYear) } ?? false }
        let earned = jobs.filter { $0.isDone && thisWeek($0.completedAt) }.compactMap { $0.data["price"]?.double }.reduce(0, +)
        let booked = jobs.filter { !$0.isDone && thisWeek($0.dueDate) }.count
        let currency = d.area.config["currency"]?.string.map { " " + $0 } ?? ""
        return Hero(value: number(earned) + currency, label: "earned this week",
                    secondary: booked == 0 ? nil : "\(booked) job\(booked == 1 ? "" : "s") booked")
    }

    static func metricHero(_ name: String, _ metrics: [Metric], imperial: Bool = WaterUnits.imperial) -> Hero? {
        let series = metrics.filter { $0.name == name }.sorted { $0.recordedAt < $1.recordedAt }
        guard let last = series.last else { return nil }
        if WaterUnits.isMl(last.unit) {   // water: fl oz when imperial is on (stored in ml)
            return Hero(value: WaterUnits.text(ml: last.value, imperial: imperial), label: label(forMetric: name),
                        trend: series.suffix(14).map { WaterUnits.display(ml: $0.value, imperial: imperial) })
        }
        return Hero(value: number(last.value) + (last.unit.map { unitSuffix($0) } ?? ""), label: label(forMetric: name),
                    trend: series.suffix(14).map(\.value))
    }

    // MARK: Today strip

    static func today(items: [Item], reminders: [Reminder], logs: [LogEntry], now: Date = Date(), calendar: Calendar = .current) -> Today {
        var t = Today()
        for item in items where !item.isDone {
            if item.isHabit {
                if !isLoggedToday(item, logs, now: now, calendar: calendar), !isSkipDay(item, now: now, calendar: calendar) { t.habitsLeft += 1 }
            } else if isOverdue(item, now: now, calendar: calendar) {
                t.overdue += 1
            } else if let due = item.dueDate, calendar.isDate(due, inSameDayAs: now) {
                t.dueToday += 1
            }
        }
        // Same rule as the Reminders list: due before tomorrow, including overdue. A date-only reminder
        // counts for its day without being overdue until that day ends.
        t.remindersDue = reminders.filter { ReminderDates.isDueByEndOfToday($0, now: now, calendar: calendar) }.count
        t.remindersOverdue = reminders.filter { ReminderDates.isOverdue($0, now: now, calendar: calendar) }.count
        return t
    }

    /// One calm sentence for the briefing line when no AI briefing is available.
    static func line(_ t: Today) -> String {
        if t.isClear { return "Nothing due today." }
        var parts: [String] = []
        if t.dueToday > 0 { parts.append("\(t.dueToday) due today") }
        if t.overdue > 0 { parts.append("\(t.overdue) overdue") }
        if t.remindersDue > 0 { parts.append(t.remindersDue == 1 ? "1 reminder" : "\(t.remindersDue) reminders") }
        if t.habitsLeft > 0 { parts.append(t.habitsLeft == 1 ? "1 habit left" : "\(t.habitsLeft) habits left") }
        return parts.joined(separator: ", ").prefix(1).uppercased() + parts.joined(separator: ", ").dropFirst() + "."
    }

    // MARK: Item grouping (Area detail → Items)

    enum DueGroup: String, CaseIterable, Sendable {
        case overdue = "Overdue", today = "Today", tomorrow = "Tomorrow", week = "This week", later = "Later", none = "No date", done = "Done"
    }

    static func group(_ items: [Item], now: Date = Date(), calendar: Calendar = .current) -> [(DueGroup, [Item])] {
        let startToday = calendar.startOfDay(for: now)
        // Calendar math, so a daylight-saving change doesn't shift the buckets by an hour.
        func day(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: startToday) ?? startToday.addingTimeInterval(Double(n) * 86_400) }
        let startTomorrow = day(1)
        let startDayAfter = day(2)
        let weekEnd = day(7)
        var buckets: [DueGroup: [Item]] = [:]
        for item in items {
            let g: DueGroup
            if item.isDone { g = .done }
            else if let due = item.dueDate {
                if isOverdue(item, now: now, calendar: calendar) { g = .overdue }
                else if due < startTomorrow { g = .today }
                else if due < startDayAfter { g = .tomorrow }
                else if due < weekEnd { g = .week }
                else { g = .later }
            } else { g = .none }
            buckets[g, default: []].append(item)
        }
        return DueGroup.allCases.compactMap { g in
            guard var list = buckets[g], !list.isEmpty else { return nil }
            list.sort { a, b in
                if g == .done { return (a.completedAt ?? .distantPast) > (b.completedAt ?? .distantPast) }
                if a.priority != b.priority { return a.priority > b.priority }
                return (a.dueDate ?? .distantFuture) < (b.dueDate ?? .distantFuture)
            }
            return (g, list)
        }
    }

    // MARK: Helpers

    /// Overdue = due before today, or due earlier today at a specific time that has passed.
    /// A daily habit's day that doesn't count (data.skip_days, ISO weekdays: 6, 7 = weekend), like the server's streaks.
    static func isSkipDay(_ item: Item, now: Date, calendar: Calendar) -> Bool {
        guard let skip = item.data["skip_days"]?.array.compactMap(\.int), !skip.isEmpty else { return false }
        let iso = (calendar.component(.weekday, from: now) + 5) % 7 + 1   // Monday = 1 ... Sunday = 7
        return skip.contains(iso)
    }

    static func isOverdue(_ item: Item, now: Date, calendar: Calendar) -> Bool {
        guard !item.isDone, let due = item.dueDate else { return false }
        if due < calendar.startOfDay(for: now) { return true }
        let comps = calendar.dateComponents([.hour, .minute], from: due)
        let hasTime = (comps.hour ?? 0) != 0 || (comps.minute ?? 0) != 0
        return hasTime && due < now && calendar.isDate(due, inSameDayAs: now)
    }

    static func isLoggedToday(_ item: Item, _ logs: [LogEntry], now: Date, calendar: Calendar) -> Bool {
        // Weekly/monthly habits count as done for their whole period, not just the day they were logged.
        let r = item.recurrence?.uppercased() ?? ""
        let period: Calendar.Component = r.contains("FREQ=MONTHLY") ? .month : r.contains("FREQ=WEEKLY") ? .weekOfYear : .day
        // Monday-start weeks like the server's streaks (date_trunc('week')); a Sunday-first locale
        // would otherwise show Monday's log as "not done" again every Sunday.
        var cal = calendar
        if period == .weekOfYear { cal.firstWeekday = 2 }
        return logs.contains { $0.itemId == item.id && cal.isDate($0.loggedAt, equalTo: now, toGranularity: period) }
    }

    /// Workouts you'd expect by now for an even spread over a Monday-start week.
    static func expectedByNow(target: Int, now: Date, calendar: Calendar) -> Int {
        let weekday = calendar.component(.weekday, from: now)   // 1 = Sunday
        let dayIndex = (weekday + 5) % 7                          // Monday = 0 ... Sunday = 6
        return Int((Double(target) * Double(dayIndex) / 7).rounded(.down))
    }

    static func monthTotal(_ name: String, _ metrics: [Metric], now: Date, calendar: Calendar) -> Double {
        metrics.filter { $0.name == name && calendar.isDate($0.recordedAt, equalTo: now, toGranularity: .month) }.map(\.value).reduce(0, +)
    }

    static func number(_ v: Double) -> String {
        if v.rounded() == v && abs(v) < 1e9 { return String(Int(v)) }
        return String(format: abs(v) >= 100 ? "%.0f" : "%.1f", v)
    }

    static func unitSuffix(_ unit: String) -> String {
        ["%", "h", "kg", "lb", "k"].contains(unit) ? unit : " " + unit
    }

    static func money(_ v: Double, _ currency: String) -> String {
        let symbols = ["USD": "$", "EUR": "€", "GBP": "£", "JPY": "¥"]
        let s = symbols[currency.uppercased()] ?? currency.uppercased() + " "
        // Whole amounts stay short ("$12"); cents always show two digits ("$12.50", never "$12.5").
        let cents = (v * 100).rounded() / 100
        return s + (abs(v) >= 1000 || cents.rounded() == cents ? String(format: "%.0f", v) : String(format: "%.2f", cents))
    }

    /// "hrv" → "HRV", "resting_hr" → "Resting heart rate" (see MetricNames).
    static func label(forMetric name: String) -> String {
        MetricNames.name(name)
    }

    static func relative(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        // Calendar days, so last night at 23:00 reads "yesterday" at 08:00.
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "today" }
        if days == 1 { return "yesterday" }
        return "\(days) days ago"
    }

    /// Late night is midnight to 5 AM: no "Good evening", and no training advice.
    static func isLateNight(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        (0..<5).contains(calendar.component(.hour, from: now))
    }

    /// 12-4:59 AM "Up late", 5-11:59 AM morning, 12-4:59 PM afternoon, 5-11:59 PM evening.
    static func greeting(now: Date = Date(), calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: now) {
        case 0..<5: return "Up late"
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    /// Late at night only: the first timed event after you wake ("First up: Dentist at 9 AM"),
    /// i.e. the rest of the current calendar day. nil outside late night or when calendar data isn't known.
    static func lateNightLine(events: [CalEvent]?, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard isLateNight(now: now, calendar: calendar), let events else { return nil }
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        guard let first = events.filter({ !$0.isAllDay && $0.start > now && $0.start < end }).min(by: { $0.start < $1.start }) else {
            return "Nothing on your calendar after you wake."
        }
        return "First up: \(first.title) at \(ReminderDates.clock(first.start, calendar: calendar))."
    }
}
