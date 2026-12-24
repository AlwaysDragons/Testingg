import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

// Shared between the app and the ForgeWidgets extension (both targets compile this file).

/// App Group used to hand the widget a snapshot. Must match the App Group capability on both targets.
enum AppGroup {
    static let id = "group.com.raoulreinder.forge"
    static var container: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) }
}

/// What the widgets show. The app writes it after every reload; widgets only read it.
struct WidgetSnapshot: Codable, Equatable, Sendable {
    struct AreaTile: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        var symbol: String
        var accentHex: String
        var value: String
        var label: String
        var progress: Double?
    }

    struct Habit: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var title: String
        var doneToday: Bool
        /// "week"/"month" for weekly/monthly habits (done lasts the whole period); nil = daily.
        var period: String? = nil
    }

    /// A calendar event (on-device EventKit, shown calendars only). Times are absolute, so a widget can
    /// drop one once it ends without the app running.
    struct Event: Codable, Equatable, Sendable {
        var title: String
        var start: Date
        var end: Date
        var isAllDay: Bool
    }

    /// Today's gym plan from the existing Hevy analysis. Only valid for the day of `updated`.
    struct Gym: Codable, Equatable, Sendable {
        /// Planned split for today ("Push"), nil if unknown.
        var focus: String?
        var isTrainingDay: Bool
        var trainedToday: Bool
        /// Title of today's logged workout, if any.
        var doneTitle: String?
        var lastWorkout: Date?
        var lastTitle: String?
        var thisWeek: Int
        var target: Int?
    }

    /// The next YMCA paycheck estimate (gross pay from Calendar shifts; see Life/Paycheck).
    struct Paycheck: Codable, Equatable, Sendable {
        /// Payday (start of day).
        var date: Date
        /// Estimated gross pay in dollars. Never includes guessed taxes.
        var gross: Double
        var hours: Double
        var shifts: Int
        /// Only when the user entered a take-home %.
        var takeHome: Double? = nil
        /// Set when the payday is on a weekend and the "may arrive Friday" note is on.
        var earlyDate: Date? = nil
        /// Added later (nil from older builds): each shift's end and pay, so the widget can tell
        /// earned (ended) from in progress and scheduled at the time it draws.
        var shiftList: [ShiftPay]? = nil

        struct ShiftPay: Codable, Equatable, Sendable {
            var start: Date
            var end: Date
            var pay: Double
        }

        /// Pay from shifts that have ended by `date`; nil when the snapshot has no shift list.
        func earned(at date: Date) -> Double? {
            shiftList.map { $0.filter { $0.end <= date }.reduce(0) { $0 + $1.pay } }
        }

        /// Shifts not finished by `date` (in progress or scheduled); nil without a shift list.
        func remaining(at date: Date) -> Int? {
            shiftList.map { $0.filter { $0.end > date }.count }
        }
    }

    var updated: Date
    var line: String
    var dueToday: Int
    var overdue: Int
    var remindersDue: Int
    var habitsLeft: Int
    var areas: [AreaTile]
    var habits: [Habit]
    var readiness: Int?
    // Added later: optional so snapshots written by older builds still decode.
    /// Upcoming events (now through tomorrow), soonest first, at most a few.
    var events: [Event]? = nil
    var gym: Gym? = nil
    /// Nil without Calendar access (or from an older build).
    var paycheck: Paycheck? = nil

    /// Older than a day: widgets mark it instead of showing it as current.
    func isStale(at date: Date) -> Bool { date.timeIntervalSince(updated) > 24 * 60 * 60 }

    /// The next event that hasn't ended at `date`: timed events today, then all-day today, then tomorrow's.
    func nextEvent(at date: Date, calendar: Calendar = .current) -> Event? {
        let upcoming = (events ?? []).filter { $0.end > date }.sorted { $0.start < $1.start }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
        return upcoming.first { !$0.isAllDay && $0.start < tomorrow }
            ?? upcoming.first { $0.isAllDay && $0.start < tomorrow }
            ?? upcoming.first { !$0.isAllDay }
            ?? upcoming.first
    }

    /// Today's gym plan, only if the snapshot was written today (yesterday's "done" isn't today's).
    func gymToday(at date: Date, calendar: Calendar = .current) -> Gym? {
        guard let gym, calendar.isDate(updated, inSameDayAs: date) else { return nil }
        return gym
    }

    static let placeholder = WidgetSnapshot(
        updated: Date(), line: "2 due today, 1 reminder.", dueToday: 2, overdue: 0, remindersDue: 1, habitsLeft: 1,
        areas: [AreaTile(id: "gym", name: "Gym", symbol: "dumbbell", accentHex: "#E86A5C", value: "3/4", label: "workouts", progress: 0.75),
                AreaTile(id: "sleep", name: "Sleep", symbol: "bed.double", accentHex: "#4FB3D9", value: "7.4h", label: "last night", progress: nil)],
        habits: [Habit(id: "h1", title: "Stretch", doneToday: true), Habit(id: "h2", title: "Read 20 min", doneToday: false)],
        readiness: 78,
        events: [Event(title: "Team sync", start: Date().addingTimeInterval(45 * 60), end: Date().addingTimeInterval(75 * 60), isAllDay: false)],
        gym: Gym(focus: "Push", isTrainingDay: true, trainedToday: false, doneTitle: nil,
                 lastWorkout: Date().addingTimeInterval(-2 * 86_400), lastTitle: "Pull", thisWeek: 2, target: 4),
        paycheck: Paycheck(date: Date().addingTimeInterval(5 * 86_400), gross: 412.50, hours: 30, shifts: 7))

    /// Nothing to show (signed out, or the app hasn't written a snapshot yet): no made-up numbers.
    static let empty = WidgetSnapshot(updated: Date(), line: "Open Forge to get started.", dueToday: 0, overdue: 0,
                                      remindersDue: 0, habitsLeft: 0, areas: [], habits: [], readiness: nil)

    private static var url: URL? { AppGroup.container?.appendingPathComponent("widget-snapshot.json") }

    static func load() -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(WidgetSnapshot.self, from: data)
    }

    /// Returns false when the App Group isn't available (e.g. free signing without the capability).
    @discardableResult
    func save() -> Bool {
        guard let url = Self.url else { return false }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        guard let data = try? e.encode(self) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}

#if canImport(ActivityKit) && os(iOS)
/// Live Activity for the focus timer (Phase 11 starts it; the widget extension renders it).
struct FocusActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var endsAt: Date
        var paused: Bool
    }
    var areaName: String
    var accentHex: String
    var minutes: Int
}
#endif
