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
        /// Web pages the reply used (Claude web search). Nil from a server without web search.
        var sources: [ChatSource]? = nil
        /// Charts the reply attached (`show_chart`; Life/Chat/ChatCharts.swift). Nil from an older server.
        var charts: [ChatChartSpec]? = nil
        /// Up to 3 short tap-to-send follow-ups (cut off the reply's last line on the server). Nil from an older server.
        var followUps: [String]? = nil
        /// Up to 2 buttons that open a screen of the app (`open_screen`; Life/Chat/ChatLive.swift). Nil from an older server.
        var links: [ChatLink]? = nil
        /// Reminders the turn changed, with their values before, for the "Done" row's Undo (AutoApply.swift). Nil from an older server.
        var edits: [ChatEdit]? = nil
        /// Round 8: a short name for a brand-new chat, already saved to chat_threads by the server. Nil otherwise.
        var title: String? = nil

        enum CodingKeys: String, CodingKey { case reply, deviceActions, toolCalls, changes, created, sources, charts, followUps, links, edits, title }

        /// Tolerant (round 6): by the time a reply arrives the turn ran and was saved, so one odd entry (a reminder row
        /// with a missing column, a card of a kind this build doesn't know) drops only that entry. It used to fail the
        /// whole reply, which put your text back for a resend that repeated the changes.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            reply = (try? c.decodeIfPresent(String.self, forKey: .reply)) ?? ""
            deviceActions = Self.list(c, .deviceActions) ?? []
            toolCalls = Self.list(c, .toolCalls) ?? []
            changes = Self.list(c, .changes)
            created = Self.list(c, .created)
            sources = Self.list(c, .sources)
            charts = Self.list(c, .charts)
            followUps = Self.list(c, .followUps)
            links = Self.list(c, .links)
            edits = Self.list(c, .edits)
            title = (try? c.decodeIfPresent(String.self, forKey: .title)).flatMap(ChatTitles.cleaned)
        }

        /// The entries that decode; nil when the key is missing or isn't a list.
        private static func list<T: Decodable>(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> [T]? {
            (try? c.decodeIfPresent(LossyList<T>.self, forKey: key))?.items
        }
    }

    /// A JSON list that keeps the entries that decode and skips the rest.
    struct LossyList<T: Decodable>: Decodable {
        let items: [T]
        /// Reads any value (object, string, null) so the list moves past an entry that didn't decode.
        private struct Skip: Decodable { init(from decoder: Decoder) throws {} }
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            var out: [T] = []
            while !c.isAtEnd {
                if let v = try? c.decode(T.self) { out.append(v) } else if (try? c.decode(Skip.self)) == nil { break }
            }
            items = out
        }
    }

    /// The ai-agent function's MAX_DEVICE_CONTEXT_CHARS (12,000 since AI round 3; an older deployment cuts at 4,000).
    static let maxDeviceContext = 12_000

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
    /// `onProgress`: live steps while the turn runs (the function streams NDJSON; an older one answers plain JSON).
    /// `confirmDeletes`: dashboard deletes come back as Confirm cards this app runs (DashboardDeletes) instead of running.
    /// `nameThread`: the title just saved for a new chat; the reply's `title` replaces it (round 8).
    /// `autoApplyEdits`: Settings → Assistant → "Apply edits without asking" (Hevy and calendar edits run without the card).
    func send(_ message: String, deviceContext: String? = nil, threadId: UUID? = nil, image: Data? = nil,
              confirmDeletes: Bool = false, autoApplyEdits: Bool = false, nameThread: String? = nil,
              onProgress: (@MainActor ([String]) -> Void)? = nil) async throws -> Reply {
        var fields: [String: JSONValue] = ["message": .string(message)]
        if confirmDeletes { fields["confirm_deletes"] = .bool(true) }
        if autoApplyEdits { fields["auto_apply_edits"] = .bool(true) }
        // Round 8: the first message of a new chat asks the assistant to name it (only while it has this title).
        if let nameThread, !nameThread.isEmpty, threadId != nil { fields["name_thread"] = .string(nameThread) }
        if let threadId { fields["thread_id"] = .string(threadId.uuidString.lowercased()) }
        // Same cap as the function (MAX_DEVICE_CONTEXT_CHARS); the 3-week look-ahead comes last, so it is what a cut trims.
        if let deviceContext, !deviceContext.isEmpty { fields["device_context"] = .string(String(deviceContext.prefix(Self.maxDeviceContext))) }
        if let image { fields["image"] = .object(["media_type": .string("image/jpeg"), "data": .string(image.base64EncodedString())]) }
        if onProgress != nil { fields["stream"] = .bool(true) }
        let body = try JSONEncoder().encode(fields)
        // Edge Functions can run ~150 s; a long multi-tool turn shouldn't time out on the phone first.
        if let onProgress {
            // Streamed: pings every 10 s keep the connection from going idle while the turn runs.
            let request = try await supabase.functionRequest("ai-agent", body: body, timeout: 150, headers: Self.keyHeader)
            let data = try await AgentStream.read(request, onProgress: onProgress)
            return try await supabase.decode(Reply.self, from: data)
        }
        let data = try await supabase.invoke("ai-agent", body: body, timeout: 150, headers: Self.keyHeader)
        return try await supabase.decode(Reply.self, from: data)
    }
}

/// A web page an assistant reply cites (`sources` in the ai-agent response): shown as numbered chips
/// under the reply. A source without a title shows its address.
struct ChatSource: Codable, Hashable, Sendable {
    let title: String
    let url: String

    init(title: String, url: String) {
        self.title = title
        self.url = url
    }

    enum CodingKeys: String, CodingKey { case title, url }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        let t = (try? c.decodeIfPresent(String.self, forKey: .title))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        title = t.isEmpty ? url : t
    }

    /// Only web links open (http and https).
    var link: URL? {
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https", u.host != nil else { return nil }
        return u
    }

    /// "nytimes.com" from "https://www.nytimes.com/2026/…"; the raw text when it isn't a web link.
    var domain: String {
        guard let host = link?.host?.lowercased() else { return url }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Each page once, in the order given, keeping only web links. At most `limit`.
    static func cleaned(_ sources: [ChatSource], limit: Int = 8) -> [ChatSource] {
        var seen = Set<String>()
        var out: [ChatSource] = []
        for s in sources where s.link != nil && seen.insert(s.url).inserted {
            out.append(s)
            if out.count == limit { break }
        }
        return out
    }
}
