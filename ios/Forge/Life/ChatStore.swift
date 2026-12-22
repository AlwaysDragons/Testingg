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

/// Chat with the `ai-agent` Edge Function. History comes from `ai_messages`; the agent saves both sides.
@Observable
@MainActor
final class ChatStore {
    private(set) var messages: [ChatMessage] = []
    private(set) var isSending = false
    /// Presentation state for the chat sheet (opened from the chat bar or "Ask about this").
    var isPresented = false
    var draft = ""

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
        if client == nil { messages = [] } else { await reload() }
    }

    func reload() async {
        guard let client else { return }
        reloadGeneration += 1
        let generation = reloadGeneration
        do {
            let repo = LifeRepository(client: client)
            let rows: [ChatMessage] = try await repo.get("ai_messages", [
                "select": "id,role,content,created_at", "role": "in.(user,assistant)",
                "order": "created_at.desc", "limit": "60",
            ])
            // A newer reload started, or you signed out, while this one was loading.
            guard generation == reloadGeneration, self.client === client else { return }
            // Keep local-only lines (errors, pending) that the server doesn't have.
            // The "Still working" note goes once a reply newer than it has been saved.
            let local = messages.filter { m in
                m.isError && !(m.content == Self.stillWorking && rows.contains { $0.role == "assistant" && $0.createdAt > (stillWorkingSince[m.id] ?? m.createdAt).addingTimeInterval(-5) })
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

    /// Opens the chat, optionally pre-filled ("Ask about this").
    func open(prefill: String? = nil) {
        if let prefill, draft.isEmpty { draft = prefill }
        isPresented = true
    }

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
        messages.append(ChatMessage(id: UUID(), role: "user", content: message, createdAt: sentAt))
        isSending = true
        defer { isSending = false }
        do {
            let reply = try await AgentClient(supabase: client).send(message, deviceContext: deviceContext())
            var line = ChatMessage(id: UUID(), role: "assistant", content: reply.reply, createdAt: Date())
            line.actions = Self.describe(reply.toolCalls)
            messages.append(line)
            for handler in onDeviceActions { await handler(reply.deviceActions) }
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
            switch code {
            case 401: return "Your session expired. Sign in again in Settings."
            case 404: return "The assistant isn't deployed yet. See Phase 3 in SETUP.md."
            case 429: return "Too many requests. Try again in a minute."
            default: return "The assistant couldn't answer (\(code)). Try again."
            }
        }
        return "Couldn't reach the assistant. Check your connection."
    }
}
