import Foundation

/// A Hevy, Calendar or Lawn Bros change the assistant proposed (ai-agent `device_actions` with `needs_confirmation`).
/// Nothing runs until you tap Confirm on its card in the chat; the Hevy key, EventKit and the Lawn Bros session stay on this phone.
struct ProposedAction: Hashable, Sendable, Identifiable {
    enum Kind: String, Sendable, CaseIterable {
        case hevyWorkoutUpdate = "hevy.workout.update"
        case hevyWorkoutCreate = "hevy.workout.create"
        case hevyRoutineUpsert = "hevy.routine.upsert"
        case calendarUpsert = "calendar.event.upsert"
        case calendarDelete = "calendar.event.delete"
        // Lawn Bros (saved to the Lawn Bros sheet with the Lawn Bros screen's own saves; see LawnBrosActions).
        case lbJobUpsert = "lawnbros.job.upsert"
        case lbJobStatus = "lawnbros.job.status"
        case lbJobDelete = "lawnbros.job.delete"
        case lbJobRepeat = "lawnbros.job.repeat"
        case lbMarkPastDone = "lawnbros.jobs.mark_past_done"
        case lbQuoteAdd = "lawnbros.quote.add"
        case lbQuoteUpdate = "lawnbros.quote.update"
        case lbQuoteDelete = "lawnbros.quote.delete"
        case lbLeadStage = "lawnbros.lead.stage"
        case lbLeadDelete = "lawnbros.lead.delete"
        case lbLeadTest = "lawnbros.lead.test"
        case lbCustomerOneTime = "lawnbros.customer.one_time"
        case lbReviewUpsert = "lawnbros.review.upsert"
        case lbReviewDelete = "lawnbros.review.delete"
        case lbGoalSet = "lawnbros.goal.set"
        /// Opens Messages, Mail or the Nextdoor post with the words filled in. Never sends.
        case lbDraftMessage = "lawnbros.draft_message"
        // Gmail (Life/Gmail): a draft saved in your Gmail, or an email sent, only after Confirm.
        case gmailDraftCreate = "gmail.draft.create"
        case gmailSend = "gmail.send"
        // Concerts and packages (Life/Chat/AppActions.swift): the app's own stores, after Confirm.
        case concertDecide = "concert.decide"
        case ordersUpdate = "orders.update"
        case ordersAdd = "orders.add"
        // Dashboard deletes in chat (AI round 4, Life/Chat/ChatLive.swift): the assistant's delete, after Confirm.
        case dashboardDelete = "dashboard.delete"

        var isHevy: Bool { rawValue.hasPrefix("hevy.") }
        var isLawnBros: Bool { rawValue.hasPrefix("lawnbros.") }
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
    /// Ran without a Confirm tap ("Apply edits without asking", `AutoApply`): the chat shows a compact Done row.
    var autoApplied = false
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
        case .lbJobUpsert: return "Save a Lawn Bros job"
        case .lbJobStatus: return "Change a Lawn Bros job's status"
        case .lbJobDelete: return "Delete a Lawn Bros job"
        case .lbJobRepeat: return "Repeat a Lawn Bros job"
        case .lbMarkPastDone: return "Mark past Lawn Bros jobs as completed"
        case .lbQuoteAdd: return "Add a Lawn Bros lead"
        case .lbQuoteUpdate: return "Update a Lawn Bros website lead"
        case .lbQuoteDelete: return "Delete a Lawn Bros website lead"
        case .lbLeadStage: return "Update a Nextdoor lead"
        case .lbLeadDelete: return "Delete a Nextdoor lead"
        case .lbLeadTest: return "Flag a Lawn Bros test lead"
        case .lbCustomerOneTime: return "Update a Lawn Bros customer"
        case .lbReviewUpsert: return "Save a Lawn Bros review"
        case .lbReviewDelete: return "Delete a Lawn Bros review"
        case .lbGoalSet: return "Set the Lawn Bros goal"
        case .lbDraftMessage: return "Open a drafted message (you press send)"
        case .gmailDraftCreate: return "Save a Gmail draft"
        case .gmailSend: return "Send this email?"
        case .concertDecide: return "Answer a concert"
        case .ordersUpdate: return "Change a package"
        case .ordersAdd: return "Track a package"
        case .dashboardDelete: return "Delete this?"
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

    /// Deletes and sends: the card's Confirm button says so ("Delete", "Send") and is tinted as a warning.
    var isDestructive: Bool {
        switch kind {
        case .dashboardDelete, .calendarDelete, .lbJobDelete, .lbQuoteDelete, .lbLeadDelete, .lbReviewDelete: return true
        case .ordersUpdate: return string("action") == "delete"
        default: return false
        }
    }

    /// The Confirm button's word: "Delete" for deletes, "Send" for an email, else "Confirm".
    var confirmTitle: String {
        if kind == .gmailSend { return "Send" }
        return isDestructive ? "Delete" : "Confirm"
    }

    /// What Confirm does, for VoiceOver.
    var confirmHint: String {
        if kind.isGmail { return GmailCardText.confirmHint(kind) }
        if kind.isHevy { return "Applies this change in Hevy" }
        if kind.isLawnBros { return "Applies this change in Lawn Bros" }
        switch kind {
        case .dashboardDelete: return "Deletes it from your dashboard"
        case .concertDecide: return "Saves your answer in Concerts"
        case .ordersUpdate, .ordersAdd: return "Applies this change in Packages"
        default: return "Applies this change to your calendar"
        }
    }

    /// The line while it runs.
    var runningText: String {
        if kind.isGmail { return GmailCardText.running(kind) }
        if kind.isHevy { return "Applying in Hevy" }
        if kind.isLawnBros { return "Applying in Lawn Bros" }
        switch kind {
        case .dashboardDelete: return "Deleting"
        case .concertDecide: return "Saving in Concerts"
        case .ordersUpdate, .ordersAdd: return "Updating Packages"
        default: return "Applying to your calendar"
        }
    }

    var isFinished: Bool {
        switch state { case .done, .cancelled, .undone: return true; default: return false }
    }

    /// SF Symbol for the card.
    var symbol: String {
        switch kind {
        case .hevyWorkoutUpdate, .hevyWorkoutCreate, .hevyRoutineUpsert: return "dumbbell"
        case .calendarUpsert: return "calendar"
        case .calendarDelete: return "calendar.badge.minus"
        case .lbDraftMessage: return "square.and.pencil"
        case .gmailDraftCreate: return "envelope"
        case .gmailSend: return "paperplane"
        case .concertDecide: return "music.note"
        case .ordersUpdate: return string("action") == "delete" ? "trash" : "shippingbox"
        case .ordersAdd: return "shippingbox"
        case .dashboardDelete: return "trash"
        case .lbJobDelete, .lbQuoteDelete, .lbLeadDelete, .lbReviewDelete: return "trash"
        case .lbJobUpsert, .lbJobStatus, .lbJobRepeat, .lbMarkPastDone, .lbQuoteAdd, .lbQuoteUpdate, .lbLeadStage,
             .lbLeadTest, .lbCustomerOneTime, .lbReviewUpsert, .lbGoalSet:
            return "leaf"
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
            if bool("from_history") == true { return "Weights, reps and rest from your recent workouts. Same exercises and sets." }
            return exercises.isEmpty ? nil : "\(exercises.count) exercise\(exercises.count == 1 ? "" : "s")"
        case .lbDraftMessage:
            // The words you'll send, so you can read them before Messages opens.
            guard let body = string("body") else { return nil }
            return body.count > 140 ? String(body.prefix(139)) + "…" : body
        case .gmailDraftCreate, .gmailSend:
            return GmailCardText.detail(self)
        case .concertDecide, .ordersUpdate, .ordersAdd:
            return AppActions.detail(self)
        case .dashboardDelete:
            return string("tool") == "delete_person" ? "Removes their hangouts too. This can't be undone." : "This can't be undone."
        case .lbJobUpsert:
            var parts: [String] = []
            if let s = string("service") { parts.append(s) }
            if let a = string("address") { parts.append(LawnBrosLogic.shortAddress(a)) }
            if let n = string("notes") { parts.append(n.count > 60 ? String(n.prefix(59)) + "…" : n) }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        case .lbQuoteUpdate:
            guard let note = string("add_note") ?? string("admin_notes") else { return nil }
            return note.count > 100 ? String(note.prefix(99)) + "…" : note
        case .lbJobStatus, .lbJobDelete, .lbJobRepeat, .lbMarkPastDone, .lbQuoteAdd, .lbQuoteDelete, .lbLeadStage, .lbLeadDelete,
             .lbLeadTest, .lbCustomerOneTime, .lbReviewUpsert, .lbReviewDelete, .lbGoalSet:
            return nil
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
    /// A Hevy workout as it was before an edit (the full PUT body built from Hevy's own copy): send it back.
    case restoreWorkout(id: String, body: JSONValue)
    /// A Hevy routine as it was before an edit: send it back.
    case restoreRoutine(id: String, body: JSONValue)
    /// A Lawn Bros change: put it back with the Lawn Bros store's own saves.
    case lawnBros(LBUndo)
    /// A Gmail draft this app just saved: delete it.
    case gmailDraft(id: String)
    /// A concert or package change (Life/Chat/AppActions.swift).
    case app(AppUndo)
}

/// How to reverse a confirmed Lawn Bros proposal (only where the store makes it cheap).
enum LBUndo: Hashable, Sendable {
    /// Save these jobs back exactly as they were (an edit, a status change, a deleted job, Mark past done).
    case restoreJobs([LBJob])
    /// Jobs this proposal added (a new job, repeat visits).
    case deleteJobs([String])
    /// A website lead's status and admin notes before the change.
    case quote(id: String, status: String, adminNotes: String)
    /// A Nextdoor lead's stage before the change (`LBLeadStage` raw value).
    case leadStage(key: String, stage: String)
    /// The test flag before the change (`LBLeadLogic.id`).
    case testFlag(id: String, on: Bool)
    case oneTime(customerKey: String, value: Bool)
    case restoreReview(LBReview)
    case deleteReview(String)
    case goal(year: String, amount: Double)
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
