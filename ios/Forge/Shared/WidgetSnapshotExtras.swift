import Foundation

// Phase 3 additions to `WidgetSnapshot` (Home Screen, Lock Screen, Live Activities, Controls).
// Foundation only: the app, the widget extension and the Watch app all compile this file.
// Every field is optional or defaulted so snapshots written by older builds still decode.

extension WidgetSnapshot {
    /// One open to-do or reminder for the Tasks widget.
    struct TodoItem: Codable, Equatable, Sendable, Identifiable {
        enum Kind: String, Codable, Sendable { case item, reminder }
        /// The row's UUID (lowercased string).
        var id: String
        var kind: Kind
        var title: String
        var due: Date?
        /// Counted in `overdue` (items) or as an overdue reminder; otherwise due today.
        var isOverdue: Bool
        var areaName: String? = nil
        var accentHex: String? = nil
        /// Repeating reminders: completing moves `remind_at` on, so the sync checks it hasn't moved already.
        var repeats: Bool = false
    }

    /// Today's nutrition totals from the Nutrition area. Amounts are what was logged; goals come from
    /// the area's config (the same numbers the Nutrition page shows).
    struct NutritionToday: Codable, Equatable, Sendable {
        /// Start of the day these totals are for; a widget showing it on a later day shows 0 logged.
        var day: Date
        var waterMl: Double
        var waterGoalMl: Double?
        var proteinG: Double? = nil
        var proteinGoalG: Double? = nil
        var calories: Double? = nil
        var caloriesGoal: Double? = nil
        /// Show fl oz instead of ml (the app's units setting).
        var imperial: Bool = false
    }

    /// Lawn Bros at a glance: open leads, new website quotes and today's jobs.
    struct LawnBrosGlance: Codable, Equatable, Sendable {
        struct Lead: Codable, Equatable, Sendable, Identifiable {
            /// Nextdoor lead key (opens that lead) or website quote id.
            var id: String
            var isQuote: Bool
            /// First name only.
            var name: String
            var detail: String
        }
        struct Job: Codable, Equatable, Sendable, Identifiable {
            var id: String
            /// "9:30 AM", or nil for "any time".
            var time: String?
            /// First name only.
            var customer: String
            var service: String
            var done: Bool
        }
        var openLeads: Int
        var newQuotes: Int
        var leads: [Lead]
        var jobsToday: [Job]
    }

    /// A YMCA shift window, for the pay widget and the shift Live Activity. Pay is the app's estimate
    /// (hours × the job's rate, minus the unpaid break), never a guess.
    struct ShiftWindow: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var jobName: String
        var start: Date
        var end: Date
        /// Estimated gross pay for the whole shift.
        var pay: Double
        var paidHours: Double
    }

    // MARK: Derived values (pure, shared by widgets, Live Activities and tests)

    /// The snapshot is this old or older: widgets add "Updated 2h ago".
    static let agingInterval: TimeInterval = 60 * 60

    func isAging(at date: Date) -> Bool { date.timeIntervalSince(updated) >= Self.agingInterval }

    /// Written on an earlier day (or a day old): "due today" and "overdue" counts are yesterday's, so
    /// task widgets ask for a refresh instead of showing them after midnight.
    func isDayStale(at date: Date, calendar: Calendar = .current) -> Bool {
        isStale(at: date) || !calendar.isDate(updated, inSameDayAs: date)
    }

    /// Open to-dos (due today + overdue) and reminders (ahead + overdue) left, for the Tasks widget filters.
    var todosLeft: Int { dueToday + max(0, overdue - (remindersOverdue ?? 0)) }
    var remindersLeft: Int { remindersDue + (remindersOverdue ?? 0) }

    /// Tasks still worth showing at `date` (reminders snoozed past today drop out once the app writes).
    var openTasks: [TodoItem] { tasks ?? [] }

    /// Water logged on `date`'s day (0 if the totals are from an earlier day).
    func waterToday(at date: Date, calendar: Calendar = .current) -> Double? {
        guard let n = nutrition else { return nil }
        return calendar.isDate(n.day, inSameDayAs: date) ? n.waterMl : 0
    }

    /// Workouts this week, only while the snapshot is from this week. Same week start as the count itself
    /// (the app's Hevy analysis uses the phone's calendar); a fixed Monday start showed last week's count on Sundays.
    func workoutsThisWeek(at date: Date, calendar: Calendar = .current) -> (done: Int, target: Int?)? {
        guard let g = gym else { return nil }
        guard calendar.isDate(updated, equalTo: date, toGranularity: .weekOfYear) else { return nil }
        return (done: g.thisWeek, target: g.target)
    }

    /// The shift in progress at `date`, else the next one that hasn't started.
    func currentShift(at date: Date) -> (shift: ShiftWindow, inProgress: Bool)? {
        let s = (shifts ?? []).filter { $0.end > date }.sorted { $0.start < $1.start }
        if let now = s.first(where: { $0.start <= date }) { return (shift: now, inProgress: true) }
        return s.first.map { (shift: $0, inProgress: false) }
    }
}

/// Pay earned so far in a shift: the shift's estimated pay spread evenly over its length.
/// Before the start it's 0; after the end it's the whole estimate. Never more than the estimate.
enum ShiftEarnings {
    static func earned(pay: Double, start: Date, end: Date, at date: Date) -> Double {
        let length = end.timeIntervalSince(start)
        guard length > 0, pay.isFinite, pay > 0 else { return 0 }
        let fraction = min(1, max(0, date.timeIntervalSince(start) / length))
        return (pay * fraction * 100).rounded(.down) / 100
    }

    /// Times at which a widget should redraw so "earned so far" moves on: every 15 minutes in the shift.
    static func checkpoints(start: Date, end: Date, from now: Date, every step: TimeInterval = 15 * 60) -> [Date] {
        guard end > now, step > 0 else { return [] }
        var out: [Date] = [start, end].filter { $0 > now }
        var t = max(start, now)
        while t < end && out.count < 60 { t += step; if t < end { out.append(t) } }
        return out.sorted()
    }
}

// Older snapshots may lack the defaulted fields; synthesized Decodable would throw, so default them here.
extension WidgetSnapshot.TodoItem {
    private enum Keys: String, CodingKey { case id, kind, title, due, isOverdue, areaName, accentHex, repeats }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(id: try c.decode(String.self, forKey: .id), kind: try c.decode(Kind.self, forKey: .kind),
                  title: try c.decode(String.self, forKey: .title), due: try c.decodeIfPresent(Date.self, forKey: .due),
                  isOverdue: try c.decodeIfPresent(Bool.self, forKey: .isOverdue) ?? false,
                  areaName: try c.decodeIfPresent(String.self, forKey: .areaName),
                  accentHex: try c.decodeIfPresent(String.self, forKey: .accentHex),
                  repeats: try c.decodeIfPresent(Bool.self, forKey: .repeats) ?? false)
    }
}

extension WidgetSnapshot.NutritionToday {
    private enum Keys: String, CodingKey { case day, waterMl, waterGoalMl, proteinG, proteinGoalG, calories, caloriesGoal, imperial }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(day: try c.decode(Date.self, forKey: .day), waterMl: try c.decode(Double.self, forKey: .waterMl),
                  waterGoalMl: try c.decodeIfPresent(Double.self, forKey: .waterGoalMl),
                  proteinG: try c.decodeIfPresent(Double.self, forKey: .proteinG),
                  proteinGoalG: try c.decodeIfPresent(Double.self, forKey: .proteinGoalG),
                  calories: try c.decodeIfPresent(Double.self, forKey: .calories),
                  caloriesGoal: try c.decodeIfPresent(Double.self, forKey: .caloriesGoal),
                  imperial: try c.decodeIfPresent(Bool.self, forKey: .imperial) ?? false)
    }
}

/// "1 reminder" / "2 reminders" for widget and Live Activity text. The app's `SiriSpeech.count` isn't
/// in the widget extension or Watch targets, so this one lives with the snapshot.
enum WidgetPlural {
    static func count(_ n: Int, _ word: String, plural: String? = nil) -> String {
        "\(n) \(n == 1 ? word : (plural ?? word + "s"))"
    }

    /// Just the word for `n` ("job" / "jobs"), for lines where the number is drawn separately.
    static func word(_ n: Int, _ word: String, plural: String? = nil) -> String {
        n == 1 ? word : (plural ?? word + "s")
    }
}
