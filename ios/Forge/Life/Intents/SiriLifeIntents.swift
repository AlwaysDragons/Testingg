import AppIntents
import Foundation

// People, to-dos, reminders, health, gym and calendar from Siri and Shortcuts. These run in the app's process
// with the saved Supabase session (like AskAssistantIntent), so they work without opening Forge. Reads come
// from the same data the app shows; nothing is made up.

private var signInFirst: IntentDialog { "Sign in to cloud sync in Forge first." }

// MARK: People

/// "When did I last see Jake?" Read-only.
struct SiriLastSeenIntent: AppIntent {
    static let title: LocalizedStringResource = "When did I last see someone"
    static let description = IntentDescription("Hear the last hangout, call or text you logged with someone.")

    @Parameter(title: "Person", requestValueDialog: "Who?")
    var person: SiriPersonEntity

    static var parameterSummary: some ParameterSummary { Summary("When did I last see \(\.$person)") }

    private struct History: Decodable {
        struct Who: Decodable { var name: String }
        var person: Who
        var interactions: [Interaction]
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let client = SiriData.client else { return .result(dialog: signInFirst) }
        do {
            let h: History = try await LifeRepository(client: client).rpc("ai_person_history", ["p_person": .string(person.id), "p_limit": .int(1)])
            return .result(dialog: IntentDialog(stringLiteral: SiriPeopleText.lastSeen(name: h.person.name, last: h.interactions.first)))
        } catch {
            return .result(dialog: "Couldn't look that up. Try again.")
        }
    }
}

/// "Add a birthday in Forge": a known person gets it, a new name is added. Forge's birthday reminder follows.
struct SiriAddBirthdayIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a birthday"
    static let description = IntentDescription("Save someone's birthday. Forge reminds you before it comes round.")

    @Parameter(title: "Person", requestValueDialog: "Whose birthday?")
    var person: String

    @Parameter(title: "Birthday", requestValueDialog: "When is it?")
    var birthday: Date

    static var parameterSummary: some ParameterSummary { Summary("\(\.$person)'s birthday is \(\.$birthday)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let client = SiriData.client else { return .result(dialog: signInFirst) }
        let said = person.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return .result(dialog: "Whose birthday?") }
        var p: Row = ["birthday": .string(LifeCoding.dayString(birthday))]
        var name = SiriSpeech.titleCased(said)
        let people = await SiriData.people()
        switch SiriNameMatch.pick(said, in: people, name: { $0.name }) {
        case .use(let e):
            p["id"] = .string(e.id); name = e.name
        case .confirm(let e):
            try await requestConfirmation(result: .result(dialog: IntentDialog(stringLiteral: "Did you mean \(e.name)?")), confirmationActionName: .go)
            p["id"] = .string(e.id); name = e.name
        case .ask(let list):
            return .result(dialog: IntentDialog(stringLiteral: "Which one: \(SiriSpeech.list(list.prefix(4).map(\.name)))? Try again with the full name."))
        case .new:
            break
        }
        p["name"] = .string(name)
        do {
            let _: JSONValue = try await LifeRepository(client: client).rpc("ai_add_person", ["p": .object(p)])
            IntentEvents.post(.dashboardChanged)
            let day = birthday.formatted(.dateTime.month(.wide).day())
            return .result(dialog: IntentDialog(stringLiteral: "Saved \(name)'s birthday, \(day)." + (p["id"] == nil ? " Added \(name) to People." : "")))
        } catch {
            return .result(dialog: "Couldn't save that. Try again.")
        }
    }
}

enum SiriPeopleText {
    /// "You last hung out with Jake 12 days ago: bowling." / "Nothing logged with Jake yet."
    static func lastSeen(name: String, last: Interaction?, now: Date = Date()) -> String {
        guard let last else { return "Nothing logged with \(name) yet." }
        let verb: String
        switch last.kind {
        case "call": verb = "called"
        case "text": verb = "texted"
        case "hangout": verb = "hung out with"
        default: verb = "talked to"
        }
        let when = last.happenedAt.formatted(.relative(presentation: .named, unitsStyle: .wide))
        let what = last.note.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }.map { ": " + $0 } ?? ""
        return "You last \(verb) \(name) \(when)\(what)."
    }
}

// MARK: To-dos and reminders

/// "Add a to-do in Forge": lands in your Tasks area, with an optional due date.
struct SiriAddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to-do"
    static let description = IntentDescription("Add a to-do to your Tasks area, with an optional due date.")

    @Parameter(title: "To-do", requestValueDialog: "What's the to-do?")
    var todo: String

    @Parameter(title: "Due")
    var due: Date?

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$todo) to Forge") { \.$due } }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let client = SiriData.client else { return .result(dialog: signInFirst) }
        let t = todo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .result(dialog: "What's the to-do?") }
        let repo = LifeRepository(client: client)
        do {
            // Same area Quick add uses for a to-do.
            let areas = try await repo.areas()
            guard let area = areas.first(where: { $0.kind == "tasks" && !$0.hidden }) ?? areas.first(where: { $0.kind == "tasks" }) ?? areas.first else {
                return .result(dialog: "Add an area in Forge first.")
            }
            _ = try await repo.createItem(areaId: area.id, title: t, dueDate: due)
            IntentEvents.post(.dashboardChanged)
            let when = due.map { ", due " + $0.formatted(.relative(presentation: .named)) } ?? ""
            return .result(dialog: IntentDialog(stringLiteral: "Added to \(area.name)\(when)."))
        } catch {
            return .result(dialog: "Couldn't add that. Try again.")
        }
    }
}

/// "Remind me in Forge": a reminder at a time, notified the way your Forge settings say.
struct SiriAddReminderIntent: AppIntent {
    static let title: LocalizedStringResource = "Add reminder"
    static let description = IntentDescription("Add a Forge reminder for a time.")

    @Parameter(title: "Reminder", requestValueDialog: "What should I remind you about?")
    var what: String

    @Parameter(title: "Time", requestValueDialog: "When should I remind you?")
    var time: Date

    static var parameterSummary: some ParameterSummary { Summary("Remind me to \(\.$what) at \(\.$time)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let client = SiriData.client else { return .result(dialog: signInFirst) }
        let t = what.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .result(dialog: "What should I remind you about?") }
        guard time > Date().addingTimeInterval(-60) else { return .result(dialog: "That time has already passed. Pick a later one.") }
        let repo = LifeRepository(client: client)
        do {
            let settings = try? await repo.settings()
            let mode = settings?.defaultNotifyMode ?? "app"
            // Same row LifeStore.createReminder writes; pending_push lets the on-device sync add it to Apple Reminders.
            let _: Reminder = try await repo.insert("reminders", [
                "title": .string(t), "remind_at": .of(time), "notify_mode": .string(mode),
                "sync_status": .string("pending_push"), "source_modified_at": .of(Date()),
            ])
            // Forge's own alerts: reschedule from the full list, as the app does after any change.
            if mode == "app", let all = try? await repo.reminders() {
                await NotificationScheduler.shared.reschedule(all, settings: settings)
            }
            IntentEvents.post(.dashboardChanged)
            let when = time.formatted(date: Calendar.current.isDateInToday(time) ? .omitted : .abbreviated, time: .shortened)
            let tail = mode == "reminders_app" ? " It goes into Apple Reminders next time Forge opens." : ""
            return .result(dialog: IntentDialog(stringLiteral: "Reminder set for \(when): \(t).\(tail)"))
        } catch {
            return .result(dialog: "Couldn't save the reminder. Try again.")
        }
    }
}

/// "Mark a to-do done in Forge". Queued like the Tasks widget's checkmark, so it also works offline.
struct SiriCompleteTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark to-do done"
    static let description = IntentDescription("Check off a Forge to-do or reminder by name.")

    @Parameter(title: "To-do", requestValueDialog: "Which one?")
    var task: SiriTaskEntity

    static var parameterSummary: some ParameterSummary { Summary("Mark \(\.$task) done") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard UUID(uuidString: task.rowId) != nil else { return .result(dialog: "Couldn't find that one. Try again.") }
        let kind: WidgetAction.Kind = task.isReminder ? .completeReminder : .completeTask
        await WidgetActionDispatch.run(WidgetAction(id: WidgetActionDispatch.newId("siri"), kind: kind, target: task.rowId, createdAt: Date()))
        return .result(dialog: IntentDialog(stringLiteral: "Done: \(task.title)."))
    }
}

// MARK: Health and gym

/// "Log my weight in Forge": a weight measurement, like typing "weight 182" in Quick add.
struct SiriLogWeightIntent: AppIntent {
    static let title: LocalizedStringResource = "Log weight"
    static let description = IntentDescription("Record your bodyweight in Forge.")

    @Parameter(title: "Weight", requestValueDialog: "What do you weigh?")
    var weight: Double

    /// Empty = the unit picked in Forge's settings.
    @Parameter(title: "Unit")
    var unit: SiriWeightUnit?

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$weight) \(\.$unit)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let client = SiriData.client else { return .result(dialog: signInFirst) }
        let u = unit ?? ((UserDefaults.standard.object(forKey: "useLbs") as? Bool ?? true) ? .lb : .kg)
        guard u.isPlausible(weight) else { return .result(dialog: "That weight doesn't look right. Try again.") }
        do {
            let _: JSONValue = try await LifeRepository(client: client).rpc("ai_log_measurement", [
                "p_type": .string("weight"), "p_value": .number(weight), "p_unit": .string(u.rawValue),
                "p_recorded_at": .of(Date()), "p_photo_path": .null,
            ])
            IntentEvents.post(.dashboardChanged)
            return .result(dialog: IntentDialog(stringLiteral: "Logged \(weight.formatted(.number.precision(.fractionLength(0...1)))) \(u.rawValue)."))
        } catch {
            return .result(dialog: "Couldn't log that. Try again.")
        }
    }
}

/// "What's my next workout in Forge": today's plan from the Hevy analysis the app last saved. Read-only.
struct SiriNextWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Next workout"
    static let description = IntentDescription("Hear today's planned workout from your Hevy history.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = WidgetSnapshot.load()
        return .result(dialog: IntentDialog(stringLiteral: SiriGymText.next(s?.gym, updated: s?.updated)))
    }
}

/// "How's my gym week in Forge": workouts this week against your target. Read-only.
struct SiriGymWeekIntent: AppIntent {
    static let title: LocalizedStringResource = "Gym week"
    static let description = IntentDescription("Hear how many workouts you've done this week.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = WidgetSnapshot.load()
        return .result(dialog: IntentDialog(stringLiteral: SiriGymText.week(s?.gym, updated: s?.updated)))
    }
}

/// What Siri says about the gym, from the snapshot the app writes for widgets (tested in SiriIntentsTests).
enum SiriGymText {
    static let stale = "Open Forge once today so it can plan your workout."

    static func next(_ gym: WidgetSnapshot.Gym?, updated: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let gym, let updated, calendar.isDate(updated, inSameDayAs: now) else { return stale }
        if gym.trainedToday {
            return "You've trained today" + (gym.doneTitle.map { ": \($0)." } ?? ".") + " Rest up for the next one."
        }
        guard gym.isTrainingDay else {
            return "Rest day today." + last(gym, now: now)
        }
        if let focus = gym.focus, !focus.isEmpty { return "\(focus) day today." + last(gym, now: now) }
        return "Today's a training day." + last(gym, now: now)
    }

    static func week(_ gym: WidgetSnapshot.Gym?, updated: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let gym, let updated, calendar.isDate(updated, equalTo: now, toGranularity: .weekOfYear) else {
            return "Open Forge once so it can count this week's workouts."
        }
        let done = SiriSpeech.count(gym.thisWeek, "workout")
        let head = gym.target.map { "\(gym.thisWeek) of " + SiriSpeech.count($0, "workout") + " this week." } ?? "\(done) this week."
        return head + last(gym, now: now)
    }

    private static func last(_ gym: WidgetSnapshot.Gym, now: Date) -> String {
        guard let date = gym.lastWorkout else { return "" }
        let when = date.formatted(.relative(presentation: .named, unitsStyle: .wide))
        return " Last workout" + (gym.lastTitle.map { ", \($0)," } ?? "") + " \(when)."
    }
}

// MARK: Calendar

/// "What's on today in Forge": today's calendar events (the calendars Forge shows). Read-only.
struct SiriTodayCalendarIntent: AppIntent {
    static let title: LocalizedStringResource = "What's on today"
    static let description = IntentDescription("Hear what's left on today's calendar.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let service = CalendarService()
        if service.authorized {
            return .result(dialog: IntentDialog(stringLiteral: SiriDayText.events(service.today)))
        }
        // No Calendar access here: the widget snapshot may still have today's events.
        if let s = WidgetSnapshot.load(), Calendar.current.isDateInToday(s.updated), let events = s.events {
            let mapped = events.enumerated().map { CalEvent(id: "\($0.offset)", title: $0.element.title, start: $0.element.start, end: $0.element.end,
                                                           isAllDay: $0.element.isAllDay, calendarTitle: "", colorHex: nil) }
            return .result(dialog: IntentDialog(stringLiteral: SiriDayText.events(mapped)))
        }
        return .result(dialog: "Forge needs Calendar access. Turn it on in Forge's settings.")
    }
}

enum SiriDayText {
    /// "2 more events today: 1 PM Shift at YMCA, 6 PM Dinner." Past events are left out; all-day ones lead.
    static func events(_ events: [CalEvent], now: Date = Date()) -> String {
        let left = events.filter { $0.isAllDay || $0.end > now }
        guard !left.isEmpty else { return events.isEmpty ? "Nothing on your calendar today." : "Nothing else on your calendar today." }
        let allDay = left.filter(\.isAllDay).map(\.title)
        let timed = left.filter { !$0.isAllDay }.sorted { $0.start < $1.start }
            .map { ($0.start <= now ? "now" : $0.start.formatted(date: .omitted, time: .shortened)) + " " + $0.title }
        let head = SiriSpeech.count(left.count, "event") + (left.count < events.count ? " left today" : " today")
        var parts: [String] = []
        if !allDay.isEmpty { parts.append("all day " + SiriSpeech.list(allDay)) }
        parts += timed
        return head + ": " + parts.joined(separator: ", ") + "."
    }
}
