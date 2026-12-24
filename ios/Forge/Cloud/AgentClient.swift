import Foundation

/// Sends a chat message to the `ai-agent` Edge Function. The chat UI arrives in Phase 5;
/// on-device reminder writes (EventKit) arrive in Phase 5.5.
struct AgentClient {
    let supabase: SupabaseClient

    struct Reply: Decodable {
        let reply: String
        let deviceActions: [DeviceAction]
        let toolCalls: [ToolCall]
        /// One card per row the turn created or changed (nil from an older server).
        var changes: [ChangeCard]? = nil
        /// Rows the turn added, for Undo. Changes to existing rows are not in it.
        var created: [CreatedRow]? = nil
    }

    /// A result card under a reply: what kind of row, what happened to it, its title and its own time.
    struct ChangeCard: Codable, Hashable, Sendable {
        let kind: String            // item | reminder | log | metric | person | interaction | memory | area
        let action: String          // created | updated | completed | logged | recorded | saved | deleted ...
        let id: String?
        let title: String
        let at: String?
        var personId: String? = nil
    }

    /// A row the turn created (`table` is one of items, reminders, logs, metrics, interactions, people, memories, areas).
    struct CreatedRow: Codable, Hashable, Sendable {
        let table: String
        let id: String
    }

    /// Something the app must do locally, e.g. mirror a reminder into Apple Reminders.
    struct DeviceAction: Decodable {
        let type: String            // "reminder.upsert" | "reminder.delete" | hevy.* | calendar.* (see ProposedAction)
        let reminder: Reminder?
        /// Hevy and Calendar proposals (nil for reminder actions and from an older server): run only after Confirm.
        var id: String? = nil
        var needsConfirmation: Bool? = nil
        var summary: String? = nil
        var payload: JSONValue? = nil
    }

    /// A `reminders` row as returned by the agent. Timestamps stay strings until Phase 5.5 parses them.
    struct Reminder: Decodable {
        let id: String
        let title: String
        let notes: String?
        let remindAt: String?
        let repeatRule: String?
        let notifyMode: String
        let appleReminderId: String?
        let areaId: String?
        let completedAt: String?
        let syncStatus: String
    }

    struct ToolCall: Decodable {
        let name: String
        let ok: Bool
        let error: String?
    }

    /// The result of a task mode (briefing, capture, weekly review, ...).
    struct TaskReply<Result: Decodable>: Decodable {
        let result: Result
        let reply: String?
        let deviceActions: [DeviceAction]
        let toolCalls: [ToolCall]
        let toolResults: [ToolResultLog]?
    }

    struct ToolResultLog: Decodable {
        let name: String
        let result: JSONValue
    }

    /// Runs a one-shot task mode on the agent (not saved to chat history).
    func task<Result: Decodable>(_ mode: String, params: [String: JSONValue] = [:], as: Result.Type = Result.self) async throws -> TaskReply<Result> {
        let body = try JSONEncoder().encode(["mode": JSONValue.string(mode), "params": .object(params)])
        let data = try await supabase.invoke("ai-agent", body: body, headers: Self.keyHeader)
        return try await supabase.decode(TaskReply<Result>.self, from: data)
    }

    /// The user's own Claude key (Settings → API keys, iOS Keychain) goes with each request over HTTPS,
    /// so the assistant works without a server secret. The function uses it for that request only.
    static var keyHeader: [String: String] {
        let k = Keychain.get("claude").trimmingCharacters(in: .whitespacesAndNewlines)
        return k.isEmpty ? [:] : ["x-anthropic-key": k]
    }

    /// `threadId`: the chat this message belongs to (nil = the default chat, and before chat history exists).
    /// `image`: an optional JPEG sent with the message (not stored on the server; only a "[Photo]" marker is).
    func send(_ message: String, deviceContext: String? = nil, threadId: UUID? = nil, image: Data? = nil) async throws -> Reply {
        var fields: [String: JSONValue] = ["message": .string(message)]
        if let threadId { fields["thread_id"] = .string(threadId.uuidString.lowercased()) }
        // Same cap as the function (MAX_DEVICE_CONTEXT_CHARS); the reminder counts come last and must fit.
        if let deviceContext, !deviceContext.isEmpty { fields["device_context"] = .string(String(deviceContext.prefix(4000))) }
        if let image { fields["image"] = .object(["media_type": .string("image/jpeg"), "data": .string(image.base64EncodedString())]) }
        let body = try JSONEncoder().encode(fields)
        // Edge Functions can run ~150 s; a long multi-tool turn shouldn't time out on the phone first.
        let data = try await supabase.invoke("ai-agent", body: body, timeout: 150, headers: Self.keyHeader)
        return try await supabase.decode(Reply.self, from: data)
    }
}
