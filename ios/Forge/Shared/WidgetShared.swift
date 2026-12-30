import Foundation
#if canImport(Security)
import Security
#endif
#if canImport(ActivityKit)
import ActivityKit
#endif

// Shared between the app and the ForgeWidgets extension (both targets compile this file).

/// App Group used to hand the widget a snapshot. Must match the App Group capability on both targets.
///
/// Sideloading re-signs the app, and the entitlements can't be read on device: AltStore/SideStore rename
/// the group (`group.com.raoulreinder.forge.ABCDE12345`), and PPQ-less certificate signers (Feather,
/// ESign, KSign, GBox, Scarlet) usually use a wildcard profile with no App Group at all. So the container
/// is found by trying, in order (the first one iOS hands a container for wins):
/// 1. `ForgeAppGroup` in Info.plist (`$(APP_GROUP_ID)` build setting; see project-sideload.yml),
/// 2. `ALTAppGroups` in Info.plist (AltStore/SideStore write the renamed ids there),
/// 3. the hardcoded `id`,
/// 4. each of those ids with `.<team id>` appended (team id read from this app's own keychain group).
/// No container: the snapshot goes through the shared keychain instead (`SharedKeychain`), and if that
/// isn't allowed either, the app keeps working and widgets show "Open Forge once" (never a crash).
enum AppGroup {
    static let id = "group.com.raoulreinder.forge"
    /// Info.plist key holding the group id, so a build can override it without code changes.
    static let infoKey = "ForgeAppGroup"
    /// Info.plist key AltStore/SideStore fill with the group ids they actually signed with.
    static let altStoreKey = "ALTAppGroups"

    static var container: URL? { resolved?.url }
    /// The group id in use, or nil when no App Group container is available.
    static var resolvedID: String? { resolved?.id }

    private static let resolved: (id: String, url: URL)? = {
        var tried = Set<String>()
        func attempt(_ ids: [String]) -> (id: String, url: URL)? {
            for g in ids where tried.insert(g).inserted {
                if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) { return (g, url) }
            }
            return nil
        }
        let direct = candidates(infos: infoDictionaries)
        if let hit = attempt(direct) { return hit }
        // Only now touch the keychain to try team-suffixed ids.
        guard let team = SharedKeychain.teamIdentifier else { return nil }
        return attempt(teamSuffixed(direct, team: team))
    }()

    /// Ids to try before the team-suffixed ones, in order, without duplicates, blanks or unexpanded `$(...)`.
    static func candidates(infos: [[String: Any]]) -> [String] {
        var out: [String] = []
        func add(_ g: String?) {
            guard let g = g?.trimmingCharacters(in: .whitespacesAndNewlines), !g.isEmpty,
                  !g.contains("$("), !out.contains(g) else { return }
            out.append(g)
        }
        for info in infos { add(info[infoKey] as? String) }
        for info in infos { ((info[altStoreKey] as? [String]) ?? []).forEach { add($0) } }
        add(id)
        return out
    }

    /// `group.x` -> `group.x.TEAMID` (skips ids that already end in the team id).
    static func teamSuffixed(_ ids: [String], team: String) -> [String] {
        ids.filter { !$0.hasSuffix("." + team) }.map { "\($0).\(team)" }
    }

    /// Info.plists to read: this bundle and, inside an extension (Forge.app/PlugIns/X.appex), the app's.
    private static var infoDictionaries: [[String: Any]] {
        var infos = [Bundle.main.infoDictionary ?? [:]]
        let url = Bundle.main.bundleURL
        if url.pathExtension == "appex",
           let app = Bundle(url: url.deletingLastPathComponent().deletingLastPathComponent()) {
            infos.append(app.infoDictionary ?? [:])
        }
        return infos
    }
}

/// Fallback hand-off when there's no App Group (typical with PPQ-less / wildcard-profile signing):
/// one keychain item in the access group `<TEAMID>.forge.shared`. Wildcard and free-account profiles
/// allow `TEAMID.*` keychain groups, so the app and the widget extension can both reach it. Every call
/// fails soft (nil / false) when the signature doesn't allow it.
enum SharedKeychain {
    static let service = "forge.widget-snapshot"

    /// The signing team id, from the access group of a keychain item this process owns
    /// ("TEAMID.bundle.id"). Nil if the keychain can't be used (e.g. unsigned simulator builds).
    static let teamIdentifier: String? = {
        #if canImport(Security)
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "forge.team-probe",
                                    kSecAttrAccount as String: "team",
                                    kSecReturnAttributes as String: true]
        var result: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(query as CFDictionary, &result)
        }
        guard status == errSecSuccess, let attrs = result as? [String: Any],
              let group = attrs[kSecAttrAccessGroup as String] as? String,
              let team = group.split(separator: ".").first, team.count >= 4 else { return nil }
        return String(team)
        #else
        return nil
        #endif
    }()

    static var accessGroup: String? { teamIdentifier.map { "\($0).forge.shared" } }

    #if canImport(Security)
    private static func baseQuery(_ group: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "snapshot", kSecAttrAccessGroup as String: group]
    }
    #endif

    static func read() -> Data? {
        #if canImport(Security)
        guard let group = accessGroup else { return nil }
        var q = baseQuery(group)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
        #else
        return nil
        #endif
    }

    @discardableResult
    static func write(_ data: Data) -> Bool {
        #if canImport(Security)
        guard let group = accessGroup else { return false }
        let q = baseQuery(group)
        let attrs: [String: Any] = [kSecValueData as String: data,
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        let status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        let add = q.merging(attrs, uniquingKeysWith: { _, new in new })
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        #else
        return false
        #endif
    }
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
        /// When a widget / Siri tap checked it off (optimistic, until the app rewrites the snapshot).
        /// Needed because `doneToday` only counts while the snapshot is from the same period: a tap on a
        /// snapshot written yesterday would otherwise not show as done. Nil from the app and older builds.
        var doneOn: Date? = nil

        /// Done for the day (week / month for weekly / monthly habits, Monday-start weeks) that holds `date`.
        /// `doneToday` only counts while the snapshot was written in that same period.
        func isDone(at date: Date, snapshotUpdated: Date, calendar: Calendar = .current) -> Bool {
            let unit: Calendar.Component = period == "month" ? .month : period == "week" ? .weekOfYear : .day
            var cal = calendar
            if unit == .weekOfYear { cal.firstWeekday = 2 }
            if let doneOn, cal.isDate(doneOn, equalTo: date, toGranularity: unit) { return true }
            return doneToday && cal.isDate(snapshotUpdated, equalTo: date, toGranularity: unit)
        }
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
    // Phase 3 widgets (types in WidgetSnapshotExtras.swift). Optional: older snapshots still decode.
    /// Open to-dos and reminders due today or overdue, overdue first (at most 8).
    var tasks: [TodoItem]? = nil
    /// Today's water / protein / calories. Nil without a Nutrition area or while it's Face ID-locked.
    var nutrition: NutritionToday? = nil
    /// Lawn Bros leads and today's jobs. Nil unless signed in, or while the area is locked.
    var lawnBros: LawnBrosGlance? = nil
    /// YMCA shifts in progress or starting in the next day (from the YMCA pay settings + Calendar).
    var shifts: [ShiftWindow]? = nil
    /// Overdue reminders (already counted in `overdue`), so a reminders-only or to-dos-only count can be
    /// split out. Nil from older builds.
    var remindersOverdue: Int? = nil
    /// This month's spending and budget (WidgetMoneyGlance.swift). Nil without a Money area, while it's
    /// Face ID-locked, or from an older build.
    var money: Money? = nil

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

    /// What widgets show when they can't read any snapshot: Forge hasn't been opened since install, or
    /// (sideloaded) the app and the widget share neither an App Group nor a keychain group. See ios/SIDELOADING.md.
    static let notShared = WidgetSnapshot(updated: Date(), line: "Open Forge once to show your day here.", dueToday: 0, overdue: 0,
                                          remindersDue: 0, habitsLeft: 0, areas: [], habits: [], readiness: nil)

    private static var url: URL? { AppGroup.container?.appendingPathComponent("widget-snapshot.json") }

    /// From the App Group file, or from the shared keychain when there's no App Group.
    static func load() -> WidgetSnapshot? {
        let stored: Data?
        if let url { stored = try? Data(contentsOf: url) } else { stored = SharedKeychain.read() }
        guard let data = stored else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(WidgetSnapshot.self, from: data)
    }

    /// Returns false when neither the App Group nor the shared keychain is available.
    @discardableResult
    func save() -> Bool {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        guard let data = try? e.encode(self) else { return false }
        guard let url = Self.url else { return SharedKeychain.write(data) }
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
