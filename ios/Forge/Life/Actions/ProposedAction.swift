import Foundation

/// A Hevy or Calendar change the assistant proposed (ai-agent `device_actions` with `needs_confirmation`).
/// Nothing runs until you tap Confirm on its card in the chat; the Hevy key and EventKit stay on this phone.
struct ProposedAction: Hashable, Sendable, Identifiable {
    enum Kind: String, Sendable, CaseIterable {
        case hevyWorkoutUpdate = "hevy.workout.update"
        case hevyWorkoutCreate = "hevy.workout.create"
        case hevyRoutineUpsert = "hevy.routine.upsert"
        case calendarUpsert = "calendar.event.upsert"
        case calendarDelete = "calendar.event.delete"

        var isHevy: Bool { rawValue.hasPrefix("hevy.") }
    }

    enum State: Hashable, Sendable {
        case pending
        case running
        /// Applied; the line says what happened ("Renamed in Hevy").
        case done(String)
        case failed(String)
        case cancelled
        case undoing
        case undone
    }

    let id: String
    let kind: Kind
    let summary: String
    /// The validated tool arguments, keys always snake_case (see `snakeKeys`).
    let payload: [String: JSONValue]
    var state: State = .pending
    /// How to reverse it once it ran; nil when that isn't cheap (a new Hevy workout, a deleted repeating event).
    var undo: UndoToken? = nil

    init(id: String, kind: Kind, summary: String, payload: [String: JSONValue]) {
        self.id = id
        self.kind = kind
        self.summary = summary
        self.payload = payload
    }

    /// Only actions that ask for confirmation and that this app knows how to run; reminder actions return nil.
    init?(_ a: AgentClient.DeviceAction) {
        guard a.needsConfirmation == true, let kind = Kind(rawValue: a.type), let id = a.id, !id.isEmpty else { return nil }
        let summary = a.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.init(id: id, kind: kind, summary: summary.isEmpty ? Self.fallbackSummary(kind) : summary,
                  payload: Self.snakeKeys(a.payload ?? .emptyObject).object)
    }

    static func from(_ actions: [AgentClient.DeviceAction]) -> [ProposedAction] {
        var seen = Set<String>()
        return actions.compactMap { ProposedAction($0) }.filter { seen.insert($0.id).inserted }
    }

    static func fallbackSummary(_ kind: Kind) -> String {
        switch kind {
        case .hevyWorkoutUpdate: return "Update a Hevy workout"
        case .hevyWorkoutCreate: return "Log a Hevy workout"
        case .hevyRoutineUpsert: return "Save a Hevy routine"
        case .calendarUpsert: return "Change your calendar"
        case .calendarDelete: return "Delete a calendar event"
        }
    }

    // MARK: Reading the payload

    func string(_ key: String) -> String? {
        payload[key]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
    func bool(_ key: String) -> Bool? { payload[key]?.bool }
    func date(_ key: String) -> Date? { string(key).flatMap(LifeCoding.parse) }
    /// An all-day event's day as written ("2026-12-26T00:00:00Z" → Dec 26 on this phone), not the instant,
    /// which falls on Dec 25 west of UTC. With `after`, a midnight end on a later day is exclusive, so it means the
    /// day before ("26th to 27th 00:00" is one day, the 26th).
    func allDay(_ key: String, after start: Date? = nil, calendar: Calendar = .current) -> Date? {
        guard let s = string(key) else { return nil }
        let ymd = s.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard ymd.count == 3, let day = calendar.date(from: DateComponents(year: ymd[0], month: ymd[1], day: ymd[2])) else { return nil }
        if let start, s.dropFirst(10).hasPrefix("T00:00"), day > calendar.startOfDay(for: start) {
            return calendar.date(byAdding: .day, value: -1, to: day) ?? day
        }
        return day
    }
    /// The key was sent (null included): an explicit null clears a field, a missing key leaves it alone.
    func has(_ key: String) -> Bool { payload[key] != nil }
    func isNull(_ key: String) -> Bool { payload[key] == .null }
    var exercises: [JSONValue] { payload["exercises"]?.array ?? [] }

    var isFinished: Bool {
        switch state { case .done, .cancelled, .undone: return true; default: return false }
    }

    /// SF Symbol for the card.
    var symbol: String {
        switch kind {
        case .hevyWorkoutUpdate, .hevyWorkoutCreate, .hevyRoutineUpsert: return "dumbbell"
        case .calendarUpsert: return "calendar"
        case .calendarDelete: return "calendar.badge.minus"
        }
    }

    /// One short detail line under the summary: when (calendar, new workouts), or what changes. Nil if nothing to add.
    func detail(timeZone: TimeZone = .current, now: Date = Date()) -> String? {
        switch kind {
        case .calendarUpsert:
            var parts: [String] = []
            let allDay = bool("all_day") == true
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = timeZone
            if let start = allDay ? self.allDay("start", calendar: cal) : date("start") {
                let end = date("end")
                parts.append(Self.when(start: start, end: end, allDay: allDay, timeZone: timeZone, now: now))
            }
            if let loc = string("location") { parts.append(loc) }
            if let cal = string("calendar") { parts.append(cal) }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        case .calendarDelete:
            return nil
        case .hevyWorkoutCreate:
            let sets = exercises.reduce(0) { $0 + ($1["sets"]?.array.count ?? 0) }
            var parts = ["\(exercises.count) exercise\(exercises.count == 1 ? "" : "s")", "\(sets) set\(sets == 1 ? "" : "s")"]
            if let start = date("start_time") { parts.insert(Self.when(start: start, end: date("end_time"), allDay: false, timeZone: timeZone, now: now), at: 0) }
            return parts.joined(separator: " · ")
        case .hevyWorkoutUpdate:
            if let start = date("start_time") { return Self.when(start: start, end: date("end_time"), allDay: false, timeZone: timeZone, now: now) }
            return exercises.isEmpty ? "Exercises and sets stay as they are" : nil
        case .hevyRoutineUpsert:
            return exercises.isEmpty ? nil : "\(exercises.count) exercise\(exercises.count == 1 ? "" : "s")"
        }
    }

    /// "Today, 9:00 AM – 10:00 AM", "Fri, Dec 26, 9:00 AM", "Fri, Dec 26 (all day)". 12-hour clock always.
    static func when(start: Date, end: Date?, allDay: Bool, timeZone: TimeZone, now: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = timeZone
        day.dateFormat = "EEE, MMM d"
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.timeZone = timeZone
        time.dateFormat = "h:mm a"
        let dayText: String
        if cal.isDate(start, inSameDayAs: now) { dayText = "Today" }
        else if let t = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(start, inSameDayAs: t) { dayText = "Tomorrow" }
        else { dayText = day.string(from: start) }
        if allDay { return "\(dayText) (all day)" }
        guard let end, end > start else { return "\(dayText), \(time.string(from: start))" }
        let endText = cal.isDate(start, inSameDayAs: end) ? time.string(from: end) : "\(day.string(from: end)), \(time.string(from: end))"
        return "\(dayText), \(time.string(from: start)) – \(endText)"
    }

    /// The decoder the app uses for agent replies converts snake_case keys to camelCase, and depending on the
    /// Foundation version that reaches dictionary keys too. Normalizing back makes the payload read the same either way.
    static func snakeKeys(_ v: JSONValue) -> JSONValue {
        switch v {
        case .object(let o):
            return .object(Dictionary(o.map { (snake($0.key), snakeKeys($0.value)) }, uniquingKeysWith: { a, _ in a }))
        case .array(let a):
            return .array(a.map(snakeKeys))
        default:
            return v
        }
    }

    /// "exerciseTemplateId" → "exercise_template_id"; snake_case stays as it is.
    static func snake(_ key: String) -> String {
        var out = ""
        for ch in key {
            if ch.isUppercase { out += "_" + ch.lowercased() } else { out.append(ch) }
        }
        return out
    }
}

/// How to reverse an applied proposal.
enum UndoToken: Hashable, Sendable {
    /// A calendar event this app just created.
    case deleteEvent(identifier: String)
    /// Put a changed or deleted event back the way it was (a deleted one is created again).
    case restoreEvent(EventSnapshot)
    /// A Hevy workout that was only renamed: rename it back.
    case renameWorkout(id: String, title: String)
    /// A Hevy routine that was only renamed: rename it back.
    case renameRoutine(id: String, title: String)
}

/// The fields of a calendar event this app can restore.
struct EventSnapshot: Hashable, Sendable {
    var identifier: String?
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var location: String?
    var notes: String?
    var calendarId: String?
}

/// Short, stable ids for calendar events in the assistant's context ("ev-3fa9c1"), so it can name an event to change
/// without the full EventKit identifier. Hash of `CalEvent.id` ("<eventIdentifier>@<start epoch seconds>").
enum CalendarShortId {
    static func make(_ calEventId: String) -> String {
        var h: UInt32 = 2_166_136_261   // FNV-1a
        for b in calEventId.utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        let hex = String(h & 0xFF_FFFF, radix: 16)
        return "ev-" + String(repeating: "0", count: max(0, 6 - hex.count)) + hex
    }

    /// Same format as `CalendarService`'s `CalEvent.id`.
    static func make(identifier: String, start: Date) -> String {
        make(identifier + "@\(Int(start.timeIntervalSince1970))")
    }
}
