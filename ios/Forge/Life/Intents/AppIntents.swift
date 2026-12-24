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
        guard let saved = await CaptureStore.capture(text, source: "siri", client: client) else {
            return .result(dialog: "Couldn't save that. Try again.")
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

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let client = CloudSync().supabase else { return .result(dialog: "Sign in to cloud sync in Forge first.") }
        let name = person.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .result(dialog: "Who was it?") }
        var p: Row = ["person": .string(name), "kind": .string(kind.rawValue)]
        if let n = note?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty { p["note"] = .string(n) }
        do {
            let _: JSONValue = try await LifeRepository(client: client).rpc("ai_log_interaction", ["p": .object(p)])
            IntentEvents.post(.dashboardChanged)
            return .result(dialog: IntentDialog(stringLiteral: "Logged with \(name)."))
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
        if s.remindersDue > 0 { parts.append("\(s.remindersDue) reminders today") }
        if s.habitsLeft > 0 { parts.append("\(s.habitsLeft) habits left") }
        let counts = parts.isEmpty ? "Nothing due right now." : parts.joined(separator: ", ") + "."
        let age = Date().timeIntervalSince(s.updated) > 3 * 3600 ? " Last updated \(s.updated.formatted(.relative(presentation: .named)))." : ""
        return .result(dialog: "\(s.line) \(counts)\(age)")
    }
}

struct ForgeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CaptureIntent(), phrases: ["Capture in \(.applicationName)", "Add to \(.applicationName)"],
                    shortTitle: "Capture", systemImageName: "plus")
        AppShortcut(intent: OpenCaptureIntent(), phrases: ["Open \(.applicationName) capture"],
                    shortTitle: "Quick capture", systemImageName: "square.and.pencil")
        AppShortcut(intent: LogHangoutIntent(), phrases: ["Log a hangout in \(.applicationName)", "Log time with a friend in \(.applicationName)"],
                    shortTitle: "Log hangout", systemImageName: "person.2")
        AppShortcut(intent: RememberIntent(), phrases: ["Remember something in \(.applicationName)", "Save to \(.applicationName) memory"],
                    shortTitle: "Remember", systemImageName: "brain")
        AppShortcut(intent: WhatsNextIntent(), phrases: ["What's next in \(.applicationName)", "What's due in \(.applicationName)"],
                    shortTitle: "What's next", systemImageName: "list.bullet")
        AppShortcut(intent: AskAssistantIntent(), phrases: ["Ask \(.applicationName)", "Tell \(.applicationName)"],
                    shortTitle: "Ask Forge", systemImageName: "sparkle")
        // Phase 3: quick logs that work without opening the app (queued, synced by WidgetActionSync).
        AppShortcut(intent: AddWaterIntent(), phrases: ["Log water in \(.applicationName)", "Add water in \(.applicationName)"],
                    shortTitle: "Log water", systemImageName: "drop")
        AppShortcut(intent: LogExpenseIntent(), phrases: ["Log an expense in \(.applicationName)", "Log spending in \(.applicationName)"],
                    shortTitle: "Log expense", systemImageName: "dollarsign.circle")
    }
}
