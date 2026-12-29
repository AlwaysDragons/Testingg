import AppIntents
import Foundation

// Siri, Shortcuts and the Action Button. These run in the app's process using the saved Supabase
// session, so they work without opening the app (except the ones that open a sheet).

/// "Ask Forge …": sends a message to the assistant and speaks/shows the reply.
struct AskAssistantIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Forge"
    static let description = IntentDescription("Ask or tell your dashboard assistant something.")

    @Parameter(title: "Message", requestValueDialog: "What should I do?")
    var message: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let client = CloudSync().supabase else {
            return .result(dialog: "Sign in to cloud sync in Forge first.")
        }
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .result(dialog: "What should I do?") }
        do {
            let reply = try await AgentClient(supabase: client).send(message)
            IntentEvents.post(.dashboardChanged)
            return .result(dialog: IntentDialog(stringLiteral: reply.reply))
        } catch {
            return .result(dialog: IntentDialog(stringLiteral: ChatStore.friendly(error)))
        }
    }
}

/// "Capture in Forge": save a thought and let the assistant sort it, without opening the app.
struct CaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture"
    static let description = IntentDescription("Save a thought; Forge sorts it into the right area.")

    @Parameter(title: "Text", requestValueDialog: "What do you want to capture?")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let client = CloudSync().supabase else { return .result(dialog: "Sign in to cloud sync in Forge first.") }
        // An empty dictation would otherwise read as a failed save.
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .result(dialog: "What do you want to capture?") }
        guard let saved = await CaptureStore.capture(text, source: "siri", client: client) else {
            return .result(dialog: "Couldn't save that. Check your connection and try again.")
        }
        let outcome = saved.1
        IntentEvents.post(.dashboardChanged)
        return .result(dialog: IntentDialog(stringLiteral: outcome.map { $0.sorted ? "Sorted: \($0.summary)" : "Saved to your inbox." } ?? "Saved to your inbox."))
    }
}

/// "Log a hangout in Forge": friend tracker from Siri. A new name adds the person.
struct LogHangoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Log time with a friend"
    static let description = IntentDescription("Record that you saw, called or texted someone, and what you did.")

    enum Kind: String, AppEnum {
        case hangout, call, text
        static let typeDisplayRepresentation: TypeDisplayRepresentation = "Kind"
        static let caseDisplayRepresentations: [Kind: DisplayRepresentation] = [.hangout: "Hung out", .call: "Call", .text: "Text"]
    }

    @Parameter(title: "Person", requestValueDialog: "Who was it?")
    var person: String

    @Parameter(title: "Kind", default: .hangout)
    var kind: Kind

    @Parameter(title: "What you did", requestValueDialog: "What did you do?")
    var note: String?

    /// Empty = now. Lets you log yesterday's hangout.
    @Parameter(title: "When")
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$kind) with \(\.$person)") {
            \.$note
            \.$date
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let client = CloudSync().supabase else { return .result(dialog: "Sign in to cloud sync in Forge first.") }
        let name = person.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .result(dialog: "Who was it?") }
        // Match the friend list loosely ("Jake" → "Jake Miller"); a name nobody matches adds a new person.
        var target = name
        var shown = SiriSpeech.titleCased(name)
        let people = await SiriData.people()
        switch SiriNameMatch.pick(name, in: people, name: { $0.name }) {
        case .use(let e):
            target = e.id; shown = e.name
        case .confirm(let e):
            try await requestConfirmation(result: .result(dialog: IntentDialog(stringLiteral: "Did you mean \(e.name)?")), confirmationActionName: .go)
            target = e.id; shown = e.name
        case .ask(let list):
            return .result(dialog: IntentDialog(stringLiteral: "Which one: \(SiriSpeech.list(list.prefix(4).map(\.name)))? Try again with the full name."))
        case .new:
            target = shown
        }
        var p: Row = ["person": .string(target), "kind": .string(kind.rawValue)]
        if let n = note?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty { p["note"] = .string(n) }
        if let date { p["happened_at"] = .of(min(date, Date())) }
        do {
            let result: JSONValue = try await LifeRepository(client: client).rpc("ai_log_interaction", ["p": .object(p)])
            IntentEvents.post(.dashboardChanged)
            let created = result.object["person_created"]?.bool ?? false
            return .result(dialog: IntentDialog(stringLiteral: created ? "Added \(shown) to People and logged it." : "Logged with \(shown)."))
        } catch {
            return .result(dialog: "Couldn't log that. Try again.")
        }
    }
}

/// "Remember … in Forge": saves one memory for the assistant, hands-free.
struct RememberIntent: AppIntent {
    static let title: LocalizedStringResource = "Remember something"
    static let description = IntentDescription("Save a fact for the Forge assistant to keep, like a client's details or an idea.")

    @Parameter(title: "What to remember", requestValueDialog: "What should I remember?")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let client = CloudSync().supabase else { return .result(dialog: "Sign in to cloud sync in Forge first.") }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .result(dialog: "What should I remember?") }
        do {
            let _: JSONValue = try await LifeRepository(client: client).rpc("ai_remember", ["p_text": .string(String(t.prefix(500)))])
            return .result(dialog: "Saved to memory.")
        } catch {
            return .result(dialog: "Couldn't save that. Try again.")
        }
    }
}

/// Opens the capture sheet (good for the Action Button).
struct OpenCaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "Open quick capture"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentEvents.pendingCapture = true   // picked up when the UI appears (cold launch)
        IntentEvents.post(.openCapture)
        return .result()
    }
}

/// Lets intents tell a running app to refresh (e.g. after Siri added something).
@MainActor
enum IntentEvents {
    static var pendingCapture = false
    enum Event: String { case dashboardChanged = "forge.dashboardChanged", openCapture = "forge.openCapture" }
    static func post(_ e: Event) {
        NotificationCenter.default.post(name: Notification.Name(e.rawValue), object: nil)
    }
}

/// "What's next in Forge": reads the same on-device summary the widgets show. No network, no made-up numbers.
struct WhatsNextIntent: AppIntent {
    static var title: LocalizedStringResource = "What's next"
    static var description = IntentDescription("Hear what's due, overdue and left today.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let s = WidgetSnapshot.load() else { return .result(dialog: "Open Forge once so it can load your day.") }
        var parts: [String] = []
        if s.overdue > 0 { parts.append("\(s.overdue) overdue") }
        if s.dueToday > 0 { parts.append("\(s.dueToday) due today") }
        if s.remindersDue > 0 { parts.append(SiriSpeech.count(s.remindersDue, "reminder") + " today") }
        if s.habitsLeft > 0 { parts.append(SiriSpeech.count(s.habitsLeft, "habit") + " left") }
        let counts = parts.isEmpty ? "Nothing due right now." : parts.joined(separator: ", ") + "."
        let age = Date().timeIntervalSince(s.updated) > 3 * 3600 ? " Last updated \(s.updated.formatted(.relative(presentation: .named)))." : ""
        return .result(dialog: "\(s.line) \(counts)\(age)")
    }
}

// Only one AppShortcutsProvider per app, at most 10 shortcuts. Every other intent (Remember, Open quick capture,
// Lawn Bros timer / done / income, to-dos, birthdays, "when did I last see", next workout, gym week, calendar)
// is still in the Shortcuts app and can be given a phrase there ("Add to Siri"). See Settings → Siri and Shortcuts.
struct ForgeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SiriAddLawnJobIntent(), phrases: [
            "Add a Lawn Bros job in \(.applicationName)",
            "Add a \(\.$service) job in \(.applicationName)",
            "Book a Lawn Bros job in \(.applicationName)",
            "Add a job in \(.applicationName)",
        ], shortTitle: "Add Lawn Bros job", systemImageName: "leaf")
        AppShortcut(intent: SiriLawnRouteIntent(), phrases: [
            "What's my Lawn Bros route in \(.applicationName)",
            "Lawn Bros route in \(.applicationName)",
            "What jobs do I have today in \(.applicationName)",
        ], shortTitle: "Lawn Bros route", systemImageName: "map")
        AppShortcut(intent: LogHangoutIntent(), phrases: ["Log a hangout in \(.applicationName)", "Log time with a friend in \(.applicationName)",
                                                       "I hung out with someone in \(.applicationName)"],
                    shortTitle: "Log hangout", systemImageName: "person.2")
        AppShortcut(intent: SiriAddReminderIntent(), phrases: ["Add a reminder in \(.applicationName)", "Remind me in \(.applicationName)"],
                    shortTitle: "Add reminder", systemImageName: "bell")
        AppShortcut(intent: CaptureIntent(), phrases: ["Capture in \(.applicationName)", "Add to \(.applicationName)"],
                    shortTitle: "Capture", systemImageName: "plus")
        AppShortcut(intent: WhatsNextIntent(), phrases: ["What's next in \(.applicationName)", "What's due in \(.applicationName)"],
                    shortTitle: "What's next", systemImageName: "list.bullet")
        AppShortcut(intent: AskAssistantIntent(), phrases: ["Ask \(.applicationName)", "Tell \(.applicationName)"],
                    shortTitle: "Ask Forge", systemImageName: "sparkle")
        AppShortcut(intent: SiriLogWeightIntent(), phrases: ["Log my weight in \(.applicationName)", "Log weight in \(.applicationName)"],
                    shortTitle: "Log weight", systemImageName: "scalemass")
        // Phase 3: quick logs that work without opening the app (queued, synced by WidgetActionSync).
        AppShortcut(intent: AddWaterIntent(), phrases: ["Log water in \(.applicationName)", "Add water in \(.applicationName)"],
                    shortTitle: "Log water", systemImageName: "drop")
        AppShortcut(intent: LogExpenseIntent(), phrases: ["Log an expense in \(.applicationName)", "Log spending in \(.applicationName)"],
                    shortTitle: "Log expense", systemImageName: "dollarsign.circle")
    }
}
