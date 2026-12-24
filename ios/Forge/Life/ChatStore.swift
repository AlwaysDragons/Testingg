import Foundation
import Observation

/// One chat line, from `ai_messages` or added locally while a reply is pending.
struct ChatMessage: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var role: String          // user | assistant
    var content: String?
    var createdAt: Date
    var isError = false
    var actions: [String] = []   // short confirmations of what the agent changed

    enum CodingKeys: String, CodingKey { case id, role, content, createdAt }
}

/// One conversation (`chat_threads`). Messages saved before chat history existed have no thread and
/// together form the default chat ("Earlier chat").
struct ChatThread: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var title: String
    var updatedAt: Date
}

/// Chat with the `ai-agent` Edge Function. History comes from `ai_messages`; the agent saves both sides.
@Observable
@MainActor
final class ChatStore {
    private(set) var messages: [ChatMessage] = []
    private(set) var isSending = false
    /// Presentation state for the chat sheet (opened from the chat bar or "Ask about this").
    var isPresented = false
    var draft = ""

    /// Saved chats, newest first. Empty and `threadsAvailable == false` until the chat_threads
    /// migration is applied; the chat then works as one conversation, as before.
    private(set) var threads: [ChatThread] = []
    private(set) var threadsAvailable = false
    /// The open chat: nil is the default chat (messages without a thread).
    private(set) var threadId: UUID?
    /// A chat opened with "Ask about this" while another had messages: offered as "Continue last chat".
    private(set) var resumable: ThreadRef?
    struct ThreadRef: Equatable { let id: UUID? }
    /// A new chat isn't saved until its first message (so empty chats don't pile up in history).
    @ObservationIgnored private var unsavedThreadId: UUID?
    @ObservationIgnored private var sendTask: Task<Void, Never>?
    nonisolated static let threadKey = "chat.threadId"

    /// Title of the open chat for the sheet's header.
    var title: String {
        guard let threadId, let t = threads.first(where: { $0.id == threadId }) else { return "Assistant" }
        return t.title
    }

    private var client: SupabaseClient?
    /// Overlapping reloads (realtime + after a reply) can finish out of order; only the newest applies.
    @ObservationIgnored private var reloadGeneration = 0
    /// When the message behind each "Still working" note was sent (a reply saved after it replaces the note).
    @ObservationIgnored private var stillWorkingSince: [UUID: Date] = [:]
    /// Called with the reply's device actions (EventKit writes happen on-device, Phase 5.5).
    /// On-device facts for the assistant (today's calendar, gym day). Calendar data never leaves the phone otherwise.
    @ObservationIgnored var deviceContext: @MainActor () -> String? = { nil }
    var onDeviceActions: [@MainActor ([AgentClient.DeviceAction]) async -> Void] = []

    func connect(_ client: SupabaseClient?) async {
        self.client = client
        if client == nil {
            messages = []; threads = []; threadsAvailable = false; threadId = nil; unsavedThreadId = nil
            return
        }
        await loadThreads()
        // Reopen the chat you were in, if it still exists.
        if let saved = UserDefaults.standard.string(forKey: Self.threadKey).flatMap(UUID.init(uuidString:)),
           threads.contains(where: { $0.id == saved }) {
            threadId = saved
        }
        await reload()
    }

    /// Reads the chat list. A missing table (migration not applied yet) turns chat history off.
    func loadThreads() async {
        guard let client else { return }
        do {
            let rows: [ChatThread] = try await LifeRepository(client: client).get("chat_threads", [
                "select": "id,title,updated_at", "order": "updated_at.desc", "limit": "200",
            ])
            guard self.client === client else { return }
            threads = rows
            threadsAvailable = true
        } catch APIError.http(let code, _) where (400..<500).contains(code) && code != 401 {
            threadsAvailable = false
        } catch {
            // Offline: keep what we had.
        }
    }

    func reload() async {
        guard let client else { return }
        reloadGeneration += 1
        let generation = reloadGeneration
        let thread = threadId
        // A new chat has nothing saved yet.
        if let thread, thread == unsavedThreadId { return }
        do {
            var query: [URLQueryItem] = [
                .init(name: "select", value: "id,role,content,created_at"), .init(name: "role", value: "in.(user,assistant)"),
                .init(name: "order", value: "created_at.desc"), .init(name: "limit", value: "60"),
            ]
            if threadsAvailable {
                query.append(.init(name: "thread_id", value: thread.map { "eq.\($0.uuidString.lowercased())" } ?? "is.null"))
            }
            let data = try await client.rest("GET", "ai_messages", query: query)
            let rows = try LifeCoding.decoder.decode([ChatMessage].self, from: data)
            // A newer reload started, you switched chats, or you signed out, while this one was loading.
            guard generation == reloadGeneration, self.client === client, thread == threadId else { return }
            // Keep local-only lines (errors, pending) that the server doesn't have.
            // The "Still working" note goes once a reply newer than it has been saved.
            let local = messages.filter { m in
                m.isError && !((m.content == Self.stillWorking || m.content == Self.stopped) && rows.contains { $0.role == "assistant" && $0.createdAt > (stillWorkingSince[m.id] ?? m.createdAt).addingTimeInterval(-5) })
            }
            let actionsById = Dictionary(messages.map { ($0.id, $0.actions) }, uniquingKeysWith: { a, _ in a })
            // Lines added locally have their own ids; match their action labels to the saved row by text.
            let actionsByText = Dictionary(messages.filter { !$0.actions.isEmpty }.map { ($0.content ?? "", $0.actions) }, uniquingKeysWith: { _, b in b })
            var merged = rows.reversed().map { row -> ChatMessage in
                var r = row
                r.actions = actionsById[row.id] ?? (row.role == "assistant" ? actionsByText[row.content ?? ""] : nil) ?? []
                return r
            }
            merged.append(contentsOf: local)
            messages = merged.sorted { $0.createdAt < $1.createdAt }
        } catch {
            // History is optional; sending still works.
        }
    }

    /// Opens the chat, optionally pre-filled ("Ask about this", Search). With context, a chat that
    /// already has messages is set aside for a new one; "Continue last chat" brings it back.
    func open(prefill: String? = nil) {
        if let prefill {
            if threadsAvailable, !isSending, messages.contains(where: { !$0.isError }) {
                let previous = ThreadRef(id: threadId)
                newChat()
                resumable = previous
            }
            if draft.isEmpty { draft = prefill }
        }
        isPresented = true
    }

    /// Starts an empty chat (saved with its first message).
    func newChat() {
        guard threadsAvailable, !isSending else { return }
        let id = UUID()
        unsavedThreadId = id
        threadId = id
        messages = []
        resumable = nil
        UserDefaults.standard.removeObject(forKey: Self.threadKey)
    }

    /// Opens a saved chat (nil = the default chat).
    func select(_ id: UUID?) async {
        guard !isSending, id != threadId else { return }
        threadId = id
        unsavedThreadId = nil
        resumable = nil
        messages = []
        if let id { UserDefaults.standard.set(id.uuidString, forKey: Self.threadKey) } else { UserDefaults.standard.removeObject(forKey: Self.threadKey) }
        await reload()
    }

    /// "Continue last chat" after a context open.
    func resume() async {
        guard let r = resumable else { return }
        let keep = draft
        await select(r.id)
        draft = keep
    }

    /// Renames a saved chat. Returns false when it couldn't be saved.
    @discardableResult
    func rename(_ id: UUID, to title: String) async -> Bool {
        let t = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !t.isEmpty, let client else { return false }
        do {
            try await LifeRepository(client: client).patch("chat_threads", id: id, ["title": .string(t)])
            if let i = threads.firstIndex(where: { $0.id == id }) { threads[i].title = t }
            return true
        } catch { return false }
    }

    /// Deletes a saved chat and its messages, for good. Only after you confirm in the history list;
    /// the default chat (older messages) can't be deleted here.
    @discardableResult
    func delete(_ id: UUID) async -> Bool {
        guard let client, !(isSending && id == threadId) else { return false }
        let key = id.uuidString.lowercased()
        do {
            _ = try await client.rest("DELETE", "ai_messages", query: [.init(name: "thread_id", value: "eq.\(key)")], prefer: "return=minimal")
            _ = try await client.rest("DELETE", "chat_threads", query: [.init(name: "id", value: "eq.\(key)")], prefer: "return=minimal")
        } catch { return false }
        threads.removeAll { $0.id == id }
        if resumable?.id == id { resumable = nil }
        if threadId == id { newChat() }
        return true
    }

    /// Chats whose messages mention `text` (nil in the set = the default chat). Titles are matched by the caller.
    func search(_ text: String) async -> Set<UUID?> {
        let q = text.filter { !"*%_\\,()".contains($0) }.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2, let client, threadsAvailable else { return [] }
        struct Hit: Decodable { let threadId: UUID? }
        do {
            let data = try await client.rest("GET", "ai_messages", query: [
                .init(name: "select", value: "thread_id"), .init(name: "role", value: "in.(user,assistant)"),
                .init(name: "content", value: "ilike.*\(q)*"), .init(name: "limit", value: "300"),
            ])
            return Set(try LifeCoding.decoder.decode([Hit].self, from: data).map(\.threadId))
        } catch { return [] }
    }

    /// A chat's title from its first message.
    nonisolated static func threadTitle(from message: String) -> String {
        let first = message.split(whereSeparator: \.isNewline).first.map(String.init) ?? message
        let t = first.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "New chat" }
        return t.count > 48 ? String(t.prefix(47)).trimmingCharacters(in: .whitespaces) + "…" : t
    }

    // MARK: Sending

    /// Sends in a task you can stop (the stop button while a reply is pending).
    func submit(_ text: String) {
        guard !isSending else { return }
        sendTask = Task { [weak self] in await self?.send(text) }
    }

    /// Stops waiting for the reply. The request is cancelled on the phone; if the assistant had already
    /// started, its reply can still arrive and is saved to this chat.
    func stop() {
        sendTask?.cancel()
        sendTask = nil
    }

    /// Asks again: sends the message before `m` once more (an error line is replaced).
    func retry(_ m: ChatMessage) {
        guard !isSending, let i = messages.firstIndex(where: { $0.id == m.id }),
              let u = messages[..<i].lastIndex(where: { $0.role == "user" }), let text = messages[u].content else { return }
        if m.isError {
            messages.remove(at: i)
            if u == i - 1 { messages.remove(at: u) }   // the failed line comes back when it's resent
        }
        submit(text)
    }

    /// Puts one of your messages back in the field to change and send again (history is kept).
    func edit(_ m: ChatMessage) {
        guard m.role == "user", let text = m.content else { return }
        draft = text
    }

    nonisolated static let stopped = "Stopped. If the assistant had already started, its reply may still show up here."

    nonisolated static let stillWorking = "Still working on that. The reply will show up here when it's done."

    /// Same limit as the ai-agent function (MAX_MESSAGE_CHARS).
    nonisolated static let maxChars = 4000

    func send(_ text: String) async {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !isSending else { return }
        guard let client else {
            messages.append(ChatMessage(id: UUID(), role: "assistant", content: "Set up Cloud sync in Settings first, then try again.", createdAt: Date(), isError: true))
            if draft.isEmpty { draft = message }  // don't lose what you typed
            return
        }
        guard message.count <= Self.maxChars else {   // the server rejects longer messages
            messages.append(ChatMessage(id: UUID(), role: "assistant", content: "That message is too long. Keep it under 4,000 characters.", createdAt: Date(), isError: true))
            if draft.isEmpty { draft = message }
            return
        }
        let sentAt = Date()
        let thread = threadId
        messages.append(ChatMessage(id: UUID(), role: "user", content: message, createdAt: sentAt))
        isSending = true
        defer { isSending = false; sendTask = nil }
        do {
            // A new chat is saved with its first message, titled after it.
            if let thread, thread == unsavedThreadId {
                do {
                    let saved: ChatThread = try await LifeRepository(client: client).insert("chat_threads", [
                        "id": .of(thread), "title": .string(Self.threadTitle(from: message)),
                    ])
                    threads.removeAll { $0.id == saved.id }
                    threads.insert(saved, at: 0)
                } catch APIError.http(409, _) {
                    await loadThreads()   // saved by an earlier attempt that was stopped
                }
                unsavedThreadId = nil
                UserDefaults.standard.set(thread.uuidString, forKey: Self.threadKey)
            }
            try Task.checkCancellation()
            let reply = try await AgentClient(supabase: client).send(message, deviceContext: deviceContext(),
                                                                     threadId: threadsAvailable ? thread : nil)
            for handler in onDeviceActions { await handler(reply.deviceActions) }
            // You switched chats while waiting: the reply is saved in its own chat.
            guard thread == threadId else { return }
            var line = ChatMessage(id: UUID(), role: "assistant", content: reply.reply, createdAt: Date())
            line.actions = Self.describe(reply.toolCalls)
            messages.append(line)
            if let thread, let i = threads.firstIndex(where: { $0.id == thread }) {
                var moved = threads.remove(at: i)
                moved.updatedAt = Date()
                threads.insert(moved, at: 0)
            }
        } catch where Self.isCancellation(error) {
            guard thread == threadId else { return }
            let note = ChatMessage(id: UUID(), role: "assistant", content: Self.stopped, createdAt: Date(), isError: true)
            stillWorkingSince[note.id] = sentAt
            messages.append(note)
        } catch where Self.mayStillBeRunning(error) {
            // The server may still finish (and save) this turn: don't hand the text back for a resend
            // that would repeat its changes. The saved reply shows up on the next reloads.
            let note = ChatMessage(id: UUID(), role: "assistant", content: Self.stillWorking, createdAt: Date(), isError: true)
            stillWorkingSince[note.id] = sentAt
            messages.append(note)
            Task { [weak self] in
                for delay in [20, 60] {
                    try? await Task.sleep(for: .seconds(delay))
                    await self?.reload()
                }
            }
        } catch {
            messages.append(ChatMessage(id: UUID(), role: "assistant", content: Self.friendly(error), createdAt: Date(), isError: true))
            if draft.isEmpty { draft = message }  // keep what you typed so you can resend it
        }
    }

    /// "Created 1 item", "Updated reminder" … from the tool calls that succeeded and wrote something.
    static func describe(_ calls: [AgentClient.ToolCall]) -> [String] {
        let labels: [String: String] = [
            "create_area": "Created area", "upsert_item": "Saved item", "complete_item": "Completed item", "delete_item": "Deleted item",
            "log_entry": "Logged", "record_metric": "Recorded", "create_reminder": "Created reminder", "update_reminder": "Updated reminder",
            "complete_reminder": "Completed reminder", "delete_reminder": "Deleted reminder",
            "capture": "Captured", "submit_checkin": "Saved check-in", "log_habit": "Habit done",
            "start_focus_session": "Focus started", "end_focus_session": "Focus ended", "log_measurement": "Recorded",
            "log_expense": "Logged expense", "upsert_subscription": "Saved subscription", "delete_subscription": "Deleted subscription",
            "dismiss_insight": "Dismissed insight", "add_person": "Saved person", "log_contact": "Logged contact",
            "save_document": "Saved document", "log_interaction": "Logged time together",
            "remember": "Saved to memory", "forget": "Forgot", "update_area": "Updated area", "update_interaction": "Updated hangout", "delete_interaction": "Deleted hangout", "delete_person": "Removed person", "correct_metric": "Corrected", "delete_metric": "Deleted entry", "update_log": "Updated log", "delete_log": "Deleted log",
        ]
        var counts: [(String, Int)] = []
        for call in calls where call.ok {
            guard let label = labels[call.name] else { continue }
            if let i = counts.firstIndex(where: { $0.0 == label }) { counts[i].1 += 1 } else { counts.append((label, 1)) }
        }
        return counts.map { $0.1 > 1 ? "\($0.0) ×\($0.1)" : $0.0 }
    }

    /// The stop button cancelled the request.
    nonisolated static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// No connection (vs. a slow or failing server).
    nonisolated static func isOffline(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff,
                .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed].contains(code)
    }

    /// Lines that offer Retry (not "Still working" or "Stopped": the reply may still come).
    func canRetry(_ m: ChatMessage) -> Bool {
        m.role == "assistant" && m.content != Self.stillWorking && m.content != Self.stopped
    }

    /// A timeout (on the phone or at the gateway) doesn't mean the agent stopped.
    nonisolated static func mayStillBeRunning(_ error: Error) -> Bool {
        if (error as? URLError)?.code == .timedOut { return true }
        if case APIError.http(let code, _) = error { return code == 504 || code == 546 }
        return false
    }

    static func friendly(_ error: Error) -> String {
        if case APIError.http(let code, let msg) = error {
            if msg.contains("no_api_key") { return "Add your Claude API key in Settings → API keys." }
            if msg.contains("bad_api_key") { return "Your Claude API key was rejected. Check it in Settings → API keys." }
            if msg.contains("message_too_long") || msg.contains("params_too_long") { return "That message is too long. Keep it under 4,000 characters." }
            if msg.contains("no_credit") { return "Your Anthropic account is out of credit. Add some at console.anthropic.com." }
            if msg.contains("rate_limited") { return "Claude is rate limiting your key right now. Wait a minute, then tap Retry." }
            if msg.contains("unknown_thread") || msg.contains("invalid_thread") { return "This chat was deleted. Start a new chat and send it again." }
            switch code {
            case 401: return "Your session expired. Sign in again in Settings."
            case 404: return "The assistant isn't deployed yet. See Phase 3 in SETUP.md."
            case 429: return "Too many requests. Wait a minute, then tap Retry."
            default: return "The assistant couldn't answer (\(code)). Try again."
            }
        }
        if case APIError.missingKey = error { return "Sign in under Settings → Cloud sync first, then try again." }
        if isOffline(error) { return "You're offline. Your message is back in the field; send it when you're connected." }
        return "Couldn't reach the assistant. Check your connection and tap Retry."
    }
}
