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
    /// Result cards: one per row this turn created or changed (local only, like `actions`).
    var changes: [AgentClient.ChangeCard] = []
    /// Rows this turn created, for Undo. Emptied as they're removed.
    var created: [AgentClient.CreatedRow] = []
    /// Undo removed everything this turn created.
    var undone = false
    /// Ids Undo removed (their cards show "Undone").
    var removed: [String] = []
    /// Hevy and Calendar changes waiting for Confirm (local only; they run on this phone).
    var proposals: [ProposedAction] = []
    /// Web pages the reply cited (local only, like the cards; kept when the saved row replaces the line).
    var sources: [ChatSource] = []
    /// Charts the reply attached (local only, like the cards; Life/Chat/ChatCharts.swift).
    var charts: [ChatChartSpec] = []
    /// Tap-to-send follow-ups the assistant suggested (local only).
    var followUps: [String] = []
    /// Buttons that open a screen of the app (local only; Life/Chat/ChatLive.swift).
    var links: [ChatLink] = []
    /// Reminders this turn changed, with Undo (local only; AutoApply.swift).
    var edits: [ChatEdit] = []
    /// What the assistant did while answering ("Checking reminders"), shown as one collapsible line (local only).
    var steps: [String] = []
    /// Your message that never reached the assistant (offline, server error): kept on screen with "Not sent" and
    /// across reloads (local only; the server dropped or never had it).
    var notSent = false
    /// On an error line: the exact text Retry sends again (local only).
    var retryText: String?

    var hasExtras: Bool { !actions.isEmpty || !changes.isEmpty || !created.isEmpty || undone || !proposals.isEmpty || !sources.isEmpty || !charts.isEmpty || !followUps.isEmpty || !links.isEmpty || !edits.isEmpty || !steps.isEmpty }

    enum CodingKeys: String, CodingKey { case id, role, content, createdAt }
}

extension ChatMessage {
    /// Keeps a local line's labels, cards and undo state when the saved row replaces it.
    mutating func carryExtras(from old: ChatMessage) {
        actions = old.actions
        changes = old.changes
        created = old.created
        undone = old.undone
        removed = old.removed
        proposals = old.proposals
        sources = old.sources
        charts = old.charts
        followUps = old.followUps
        links = old.links
        edits = old.edits
        steps = old.steps
    }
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
    /// What the assistant is doing right now, as it reports it ("Checking reminders"); empty when the server
    /// doesn't stream (the typing line then guesses from your words, as before).
    private(set) var progress: [String] = []
    /// Presentation state for the chat sheet (opened from the chat bar or "Ask about this").
    var isPresented = false
    var draft = ""
    /// A photo (JPEG) to send with the next message. Cleared when sent; put back if sending fails.
    var attachment: Data?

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
    /// Typed text per chat and what a button pre-filled (see `ChatDrafts`); `draft` is the field itself.
    @ObservationIgnored private var drafts = ChatDrafts()
    nonisolated static let threadKey = "chat.threadId"

    /// Title of the open chat for the sheet's header.
    var title: String {
        guard let threadId, let t = threads.first(where: { $0.id == threadId }) else { return "Assistant" }
        return t.title
    }

    /// Long chats: only the newest messages load; "Show earlier messages" loads more, a page at a time.
    private(set) var hasEarlier = false
    private(set) var loadingEarlier = false
    @ObservationIgnored private var historyLimit = ChatStore.pageSize
    nonisolated static let pageSize = 60
    nonisolated static let maxHistory = 600

    private var client: SupabaseClient?
    /// Overlapping reloads (realtime + after a reply) can finish out of order; only the newest applies.
    @ObservationIgnored private var reloadGeneration = 0
    /// When the message behind each "Still working" note was sent (a reply saved after it replaces the note).
    @ObservationIgnored private var stillWorkingSince: [UUID: Date] = [:]
    /// Called with the reply's device actions (EventKit writes happen on-device, Phase 5.5).
    /// On-device facts for the assistant (today's calendar, gym day). Calendar data never leaves the phone otherwise.
    @ObservationIgnored var deviceContext: @MainActor () -> String? = { nil }
    /// Context for this message only (recent Gmail subjects when it's about email). Goes first so the 4,000 cap keeps it.
    @ObservationIgnored var messageContext: @MainActor (String) async -> String? = { _ in nil }
    var onDeviceActions: [@MainActor ([AgentClient.DeviceAction]) async -> Void] = []
    /// Runs Hevy and Calendar proposals after Confirm (set up with the calendar and Hevy key in LifeRootView).
    @ObservationIgnored var proposalRunner: ProposalRunner?

    func connect(_ client: SupabaseClient?) async {
        self.client = client
        if client == nil {
            sendTask?.cancel()   // signed out mid-reply: don't add it to the next account's chat
            messages = []; threads = []; threadsAvailable = false; threadId = nil; unsavedThreadId = nil
            historyLimit = Self.pageSize; hasEarlier = false
            drafts.reset(); draft = ""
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
        if let thread, thread == unsavedThreadId { hasEarlier = false; return }
        let limit = historyLimit
        do {
            var query: [URLQueryItem] = [
                .init(name: "select", value: "id,role,content,created_at"), .init(name: "role", value: "in.(user,assistant)"),
                .init(name: "order", value: "created_at.desc"), .init(name: "limit", value: String(limit)),
            ]
            if threadsAvailable {
                query.append(.init(name: "thread_id", value: thread.map { "eq.\($0.uuidString.lowercased())" } ?? "is.null"))
            }
            let data = try await client.rest("GET", "ai_messages", query: query)
            let rows = try LifeCoding.decoder.decode([ChatMessage].self, from: data)
            // A newer reload started, you switched chats, or you signed out, while this one was loading.
            guard generation == reloadGeneration, self.client === client, thread == threadId else { return }
            hasEarlier = Self.mayHaveEarlier(loaded: rows.count, limit: limit)
            // Keep local-only lines (errors, pending) that the server doesn't have.
            // The "Still working" note goes once a reply newer than it has been saved.
            let local = messages.filter { m in
                (m.role == "user" && m.notSent) || m.isError && !((m.content == Self.stillWorking || m.content == Self.stopped) && rows.contains { $0.role == "assistant" && $0.createdAt > (stillWorkingSince[m.id] ?? m.createdAt).addingTimeInterval(-5) })
            }
            let byId = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            // Lines added locally have their own ids; match their labels and cards to the saved row by text.
            // Each local line goes to one saved row only (the closest in time), so two "Done." replies
            // never share one turn's Undo.
            let serverIds = Set(rows.map(\.id))
            var unmatched = messages.filter { $0.role == "assistant" && !$0.isError && $0.hasExtras && !serverIds.contains($0.id) }
            var merged = rows.reversed().map { row -> ChatMessage in
                var r = row
                if let old = byId[row.id] {
                    r.carryExtras(from: old)
                } else if row.role == "assistant",
                          let i = unmatched.indices.filter({ unmatched[$0].content == row.content && abs(unmatched[$0].createdAt.timeIntervalSince(row.createdAt)) < 300 })
                              .min(by: { abs(unmatched[$0].createdAt.timeIntervalSince(row.createdAt)) < abs(unmatched[$1].createdAt.timeIntervalSince(row.createdAt)) }) {
                    r.carryExtras(from: unmatched[i])
                    unmatched.remove(at: i)
                }
                return r
            }
            merged.append(contentsOf: local)
            messages = merged.sorted { $0.createdAt < $1.createdAt }
        } catch {
            // History is optional; sending still works.
        }
    }

    /// A full page came back, so older messages may exist (up to `maxHistory` on screen). Pure.
    nonisolated static func mayHaveEarlier(loaded: Int, limit: Int) -> Bool {
        loaded >= limit && limit < maxHistory
    }

    /// "Show earlier messages": the next page of this chat's history.
    func loadEarlier() async {
        guard hasEarlier, !loadingEarlier else { return }
        loadingEarlier = true
        defer { loadingEarlier = false }
        historyLimit = min(historyLimit + Self.pageSize, Self.maxHistory)
        await reload()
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
            // Fills the field only if it's empty or holds an earlier pre-fill; cleared again if the chat closes unsent.
            withDrafts { $0.prefill(prefill) }
        }
        isPresented = true
    }

    /// The chat sheet closed: an unsent pre-fill ("Ask the coach") is dropped; text you typed stays with its chat.
    func didClose() {
        withDrafts { $0.close() }
    }

    private func withDrafts(_ change: (inout ChatDrafts) -> Void) {
        drafts.current = draft
        change(&drafts)
        if draft != drafts.current { draft = drafts.current }
    }

    /// Starts an empty chat (saved with its first message).
    func newChat() {
        guard threadsAvailable, !isSending else { return }
        let id = UUID()
        let old = threadId
        unsavedThreadId = id
        threadId = id
        withDrafts { $0.switchThread(from: old, to: id) }
        messages = []
        historyLimit = Self.pageSize; hasEarlier = false
        resumable = nil
        UserDefaults.standard.removeObject(forKey: Self.threadKey)
    }

    /// Opens a saved chat (nil = the default chat).
    func select(_ id: UUID?) async {
        await switchTo(id, carry: false)
    }

    /// `carry`: keep the field's text (Continue last chat); otherwise each chat gets back what you typed in it.
    private func switchTo(_ id: UUID?, carry: Bool) async {
        guard !isSending, id != threadId else { return }
        let old = threadId
        withDrafts { $0.switchThread(from: old, to: id, carry: carry) }
        threadId = id
        unsavedThreadId = nil
        resumable = nil
        messages = []
        historyLimit = Self.pageSize; hasEarlier = false
        if let id { UserDefaults.standard.set(id.uuidString, forKey: Self.threadKey) } else { UserDefaults.standard.removeObject(forKey: Self.threadKey) }
        await reload()
    }

    /// "Continue last chat" after a context open.
    func resume() async {
        guard let r = resumable else { return }
        await switchTo(r.id, carry: true)   // the question carries over to the chat you continue
    }

    // MARK: Saved prompts (round 8)

    /// Messages you saved from a long-press, newest first (this phone only).
    private(set) var savedPrompts = ChatSavedPrompts.load()

    func savePrompt(_ text: String) {
        var p = savedPrompts
        guard p.add(text) else { return }
        savedPrompts = p
        p.save()
    }

    func removeSavedPrompt(_ text: String) {
        var p = savedPrompts
        p.remove(text)
        savedPrompts = p
        p.save()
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
    /// A second tap before the first send has started is ignored (it used to start a second send and
    /// take over `sendTask`, so Stop no longer stopped the first). Refused text goes back in the field.
    func submit(_ text: String) {
        guard !isSending, sendTask == nil else {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if draft.isEmpty, !t.isEmpty { draft = t }
            return
        }
        sendTask = Task { [weak self] in
            await self?.send(text)
            self?.sendTask = nil   // also when send returned early (empty text), so the next submit isn't blocked
        }
    }

    /// Stops waiting for the reply. The request is cancelled on the phone; if the assistant had already
    /// started, its reply can still arrive and is saved to this chat.
    func stop() {
        sendTask?.cancel()   // the task clears `sendTask` when it ends
    }

    /// Asks again: sends the message before `m` once more (an error line is replaced).
    func retry(_ m: ChatMessage) {
        guard !isSending, let i = messages.firstIndex(where: { $0.id == m.id }) else { return }
        let text: String
        if m.isError, let failed = m.retryText {
            // The failed send's own text (a reload drops the server's copy of a failed turn, so the user line just
            // before this one may be an older message that already ran: never resend that).
            text = failed
            messages.remove(at: i)
            if let u = messages[..<i].lastIndex(where: { $0.role == "user" && $0.notSent }) { messages.remove(at: u) }
        } else {
            guard let u = messages[..<i].lastIndex(where: { $0.role == "user" }), let saved = messages[u].content else { return }
            text = Self.withoutPhotoMarker(saved)   // the photo isn't kept, so a retry sends the text
            if m.isError {
                messages.remove(at: i)
                if u == i - 1 { messages.remove(at: u) }   // the failed line comes back when it's resent
            }
        }
        // It was put back in the field when it failed: sending it from Retry empties the field, so it isn't sent twice.
        if draft.trimmingCharacters(in: .whitespacesAndNewlines) == text { draft = "" }
        submit(text)
    }

    /// Sending the text of a failed attempt again (from the field) replaces that attempt's "Not sent" line and its
    /// error, so the chat doesn't show the same message twice. Only the latest attempt, only with the same text. Pure.
    nonisolated static func droppingFailedAttempt(_ list: [ChatMessage], resending text: String) -> [ChatMessage] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = list.lastIndex(where: { $0.role == "user" }), list[u].notSent,
              withoutPhotoMarker(list[u].content ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == t else { return list }
        var out = list
        let after = out[(u + 1)...].filter { !($0.isError && $0.retryText != nil) }
        out.removeSubrange(u...)
        out.append(contentsOf: after)
        return out
    }

    /// "[Photo] What is this?" → "What is this?" (the marker a message sent with a photo is saved with).
    nonisolated static func withoutPhotoMarker(_ text: String) -> String {
        text.hasPrefix("[Photo] ") ? String(text.dropFirst(8)) : text
    }

    /// Puts one of your messages back in the field to change and send again (history is kept).
    func edit(_ m: ChatMessage) {
        guard m.role == "user", let text = m.content else { return }
        draft = Self.withoutPhotoMarker(text)
    }

    /// Calendar and Hevy changes run on this phone from the reply itself, so a reply picked up later can't run them:
    /// both notes say so, so "Moved your gym event" in that reply isn't taken at its word.
    nonisolated static let stopped = "Stopped. If the assistant had already started, its reply may still show up here, but calendar and Hevy changes in it won't run."

    nonisolated static let stillWorking = "Still working on that. The reply will show up here when it's done; ask again for any calendar or Hevy change in it."

    /// Same limit as the ai-agent function (MAX_MESSAGE_CHARS).
    nonisolated static let maxChars = 4000

    func send(_ text: String) async {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let photo = attachment
        guard !typed.isEmpty || photo != nil, !isSending else { return }
        // Same default as the server when a photo is sent alone.
        let message = typed.isEmpty ? "What's in this photo?" : typed
        attachment = nil
        drafts.sent(thread: threadId)
        var sentPhoto = false
        defer { if photo != nil, attachment == nil, !sentPhoto { attachment = photo } }   // a failed send keeps the photo
        guard let client else {
            messages.append(ChatMessage(id: UUID(), role: "assistant", content: "Set up Cloud sync in Settings first, then try again.", createdAt: Date(), isError: true))
            if draft.isEmpty, !typed.isEmpty { draft = typed }  // don't lose what you typed
            return
        }
        guard message.count <= Self.maxChars else {   // the server rejects longer messages
            messages.append(ChatMessage(id: UUID(), role: "assistant", content: "That message is too long. Keep it under 4,000 characters.", createdAt: Date(), isError: true))
            if draft.isEmpty, !typed.isEmpty { draft = typed }
            return
        }
        let sentAt = Date()
        let thread = threadId
        messages = Self.droppingFailedAttempt(messages, resending: message)
        let userLine = ChatMessage(id: UUID(), role: "user", content: photo == nil ? message : "[Photo] \(message)", createdAt: sentAt)
        messages.append(userLine)
        isSending = true
        progress = []
        defer { isSending = false; progress = [] }   // `sendTask` is cleared by the task itself (see `submit`)
        // Round 8: the title a new chat was saved with; the assistant's short name replaces it (ChatRound8.swift).
        var nameThread: String?
        do {
            // A new chat is saved with its first message, titled after it.
            if let thread, thread == unsavedThreadId {
                do {
                    let saved: ChatThread = try await LifeRepository(client: client).insert("chat_threads", [
                        "id": .of(thread), "title": .string(Self.threadTitle(from: message)),
                    ])
                    threads.removeAll { $0.id == saved.id }
                    threads.insert(saved, at: 0)
                    nameThread = saved.title
                } catch APIError.http(409, _) {
                    await loadThreads()   // saved by an earlier attempt that was stopped
                }
                unsavedThreadId = nil
                UserDefaults.standard.set(thread.uuidString, forKey: Self.threadKey)
            }
            try Task.checkCancellation()
            let extra = await messageContext(message)
            // Compact (AI round 5): same facts in fewer characters, so more fits under the cap and each turn costs less.
            let context = ChatContextCompactor.compact([extra, deviceContext()].compactMap { $0 }.joined(separator: ". "))
            let autoEdits = AutoApply.isOn()
            let reply = try await AgentClient(supabase: client).send(message, deviceContext: context.isEmpty ? nil : context,
                                                                     threadId: threadsAvailable ? thread : nil, image: photo,
                                                                     confirmDeletes: true, autoApplyEdits: autoEdits,
                                                                     nameThread: threadsAvailable ? nameThread : nil,
                                                                     onProgress: { [weak self] labels in self?.addProgress(labels, thread: thread) })
            sentPhoto = true
            for handler in onDeviceActions { await handler(reply.deviceActions) }
            // The server already saved the new name; show it unless you renamed the chat meanwhile.
            if let thread, let saved = nameThread, let title = reply.title,
               let i = threads.firstIndex(where: { $0.id == thread }),
               ChatTitles.shouldApply(current: threads[i].title, saved: saved, new: title) {
                threads[i].title = title
            }
            // You switched chats while waiting: the reply is saved in its own chat.
            guard thread == threadId else { return }
            let replyText = reply.reply.trimmingCharacters(in: .whitespacesAndNewlines)
            var line = ChatMessage(id: UUID(), role: "assistant", content: replyText.isEmpty ? "Done." : reply.reply, createdAt: Date())
            line.changes = reply.changes ?? []
            line.created = reply.created ?? []
            line.proposals = ProposedAction.from(reply.deviceActions)
            line.sources = ChatSource.cleaned(reply.sources ?? [])
            line.charts = ChatChartSpec.cleaned(reply.charts)
            line.followUps = ChatFollowUps.cleaned(reply.followUps)
            line.links = ChatLink.cleaned(reply.links)
            line.edits = ChatEdit.merged(reply.edits ?? [])
            // A reminder with a "Done — … Undo" row doesn't also need its result card.
            let edited = Set(line.edits.map { $0.id.lowercased() })
            line.changes.removeAll { $0.kind == "reminder" && $0.id.map { edited.contains($0.lowercased()) } == true }
            line.steps = progress
            // Cards say what changed; the caption keeps only what has no card (a check-in, a focus timer ...).
            line.actions = Self.describe(reply.toolCalls, excluding: (reply.changes ?? []).isEmpty ? [] : Self.cardTools)
            messages.append(line)
            ChatSpeech.shared.replyArrived(line, to: message)   // read aloud when you asked by holding the mic
            // Settings → Assistant → "Apply edits without asking" (edits of existing Hevy workouts / routines and calendar
            // events; on by default) and the older "Apply Hevy changes right away" (every Hevy change): run without Confirm.
            // Deletes, sends, money and new items never pass `AutoApply.shouldRun`.
            let hevyAll = UserDefaults.standard.bool(forKey: Self.hevyAutoApplyKey)
            for p in line.proposals where AutoApply.shouldRun(p, editsOn: autoEdits, hevyAll: hevyAll) {
                if AutoApply.allows(p) { updateProposal(line.id, p.id) { $0.autoApplied = true } }
                await confirm(line.id, p.id)
            }
            if let thread, let i = threads.firstIndex(where: { $0.id == thread }) {
                var moved = threads.remove(at: i)
                moved.updatedAt = Date()
                threads.insert(moved, at: 0)
            }
        } catch where Self.isCancellation(error) {
            sentPhoto = true   // the turn may already be running; don't offer the photo again
            guard thread == threadId else { return }
            let note = ChatMessage(id: UUID(), role: "assistant", content: Self.stopped, createdAt: Date(), isError: true)
            stillWorkingSince[note.id] = sentAt
            messages.append(note)
            // A turn that had already started still finishes on the server: pick its reply up even when realtime is down.
            scheduleCatchUp()
        } catch where Self.mayStillBeRunning(error) {
            sentPhoto = true
            // The server may still finish (and save) this turn: don't hand the text back for a resend
            // that would repeat its changes. The saved reply shows up on the next reloads.
            let note = ChatMessage(id: UUID(), role: "assistant", content: Self.stillWorking, createdAt: Date(), isError: true)
            stillWorkingSince[note.id] = sentAt
            messages.append(note)
            scheduleCatchUp()
        } catch {
            // Nothing ran (the server drops its copy of a failed turn): your line stays as "Not sent", Retry resends it.
            if let u = messages.firstIndex(where: { $0.id == userLine.id }) { messages[u].notSent = true }
            var note = ChatMessage(id: UUID(), role: "assistant", content: Self.friendly(error), createdAt: Date(), isError: true)
            note.retryText = message
            messages.append(note)
            if draft.isEmpty, !typed.isEmpty { draft = typed }  // keep what you typed so you can resend it
        }
    }

    /// Reloads the chat a little later (20 s, then 60 s) so a reply the server saved after the phone stopped waiting
    /// replaces the "Stopped" / "Still working" note. One at a time: a newer one replaces the older.
    @ObservationIgnored private var catchUpTask: Task<Void, Never>?
    private func scheduleCatchUp() {
        catchUpTask?.cancel()
        catchUpTask = Task { [weak self] in
            for delay in [20, 60] {
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { return }
                await self?.reload()
            }
        }
    }

    /// A round of live steps, only while that chat is still open.
    private func addProgress(_ labels: [String], thread: UUID?) {
        guard isSending, thread == threadId else { return }
        let merged = ChatProgress.merge(progress, labels)
        if merged != progress { progress = merged }
    }

    /// "Created 1 item", "Updated reminder" … from the tool calls that succeeded and wrote something.
    static func describe(_ calls: [AgentClient.ToolCall], excluding: Set<String> = []) -> [String] {
        let labels: [String: String] = [
            "create_area": "Created area", "upsert_item": "Saved item", "complete_item": "Completed item", "delete_item": "Deleted item",
            "log_entry": "Logged", "record_metric": "Recorded", "create_reminder": "Created reminder", "update_reminder": "Updated reminder",
            "complete_reminder": "Completed reminder", "delete_reminder": "Deleted reminder",
            "capture": "Captured", "submit_checkin": "Saved check-in", "log_habit": "Habit done",
            "start_focus_session": "Focus started", "end_focus_session": "Focus ended", "log_measurement": "Recorded",
            "log_expense": "Logged expense", "upsert_subscription": "Saved subscription", "delete_subscription": "Deleted subscription",
            "dismiss_insight": "Dismissed insight", "add_person": "Saved person", "log_contact": "Logged contact",
            "save_document": "Saved document", "log_interaction": "Logged time together",
            "remember": "Saved to memory", "forget": "Forgot", "update_area": "Updated area", "update_interaction": "Updated hangout", "delete_interaction": "Deleted hangout", "delete_person": "Removed person", "correct_metric": "Corrected", "delete_metric": "Deleted entry", "update_log": "Updated log", "delete_log": "Deleted log", "save_journal": "Saved journal",
        ]
        var counts: [(String, Int)] = []
        for call in calls where call.ok && !excluding.contains(call.name) {
            guard let label = labels[call.name] else { continue }
            if let i = counts.firstIndex(where: { $0.0 == label }) { counts[i].1 += 1 } else { counts.append((label, 1)) }
        }
        return counts.map { $0.1 > 1 ? "\($0.0) ×\($0.1)" : $0.0 }
    }

    /// Tools whose results come back as cards (ai-agent results.ts), so the caption doesn't repeat them.
    nonisolated static let cardTools: Set<String> = [
        "create_area", "update_area", "upsert_item", "complete_item", "delete_item", "log_entry", "record_metric",
        "create_reminder", "update_reminder", "complete_reminder", "delete_reminder", "log_habit",
        "start_focus_session", "end_focus_session", "log_expense", "add_person", "log_contact", "log_interaction",
        "update_interaction", "delete_person", "remember", "correct_metric", "delete_metric", "update_log",
    ]

    // MARK: Hevy and Calendar proposals

    /// Found by the proposal's own id (unique per proposal): a reload can swap the local line for the saved row,
    /// with a new message id, while a change is still running.
    private func messageIndex(_ messageId: UUID, _ proposalId: String) -> Int? {
        messages.firstIndex { $0.id == messageId && $0.proposals.contains { $0.id == proposalId } }
            ?? messages.firstIndex { $0.proposals.contains { $0.id == proposalId } }
    }

    private func updateProposal(_ messageId: UUID, _ proposalId: String, _ change: (inout ProposedAction) -> Void) {
        guard let i = messageIndex(messageId, proposalId),
              let j = messages[i].proposals.firstIndex(where: { $0.id == proposalId }) else { return }
        change(&messages[i].proposals[j])
    }

    private func proposal(_ messageId: UUID, _ proposalId: String) -> ProposedAction? {
        messageIndex(messageId, proposalId).flatMap { i in messages[i].proposals.first { $0.id == proposalId } }
    }

    /// True while the card can still run (waiting or failed): a second tap during a run is ignored.
    nonisolated static let hevyAutoApplyKey = "chat.hevyAutoApply"

    func canConfirm(_ messageId: UUID, _ proposalId: String) -> Bool {
        guard let p = proposal(messageId, proposalId) else { return false }
        switch p.state { case .pending, .failed: return true; default: return false }
    }

    /// You tapped Confirm: run the change on this phone and show how it went on the card. Returns true on success.
    @discardableResult
    func confirm(_ messageId: UUID, _ proposalId: String) async -> Bool {
        guard let p = proposal(messageId, proposalId) else { return false }
        switch p.state { case .pending, .failed: break; default: return false }   // no double runs
        // Dashboard deletes (AI round 4): the same database function the assistant would have called, then a refresh.
        if p.kind == .dashboardDelete {
            guard let client else {
                updateProposal(messageId, proposalId) { $0.state = .failed("Sign in under Settings → Cloud sync first.") }
                return false
            }
            updateProposal(messageId, proposalId) { $0.state = .running }
            do {
                let done = try await DashboardDeletes.run(p, client: client)
                updateProposal(messageId, proposalId) { $0.state = .done(done) }
                // Refresh the app; a reminder that was in Apple Reminders is removed there by the sync.
                let actions = [AgentClient.DeviceAction(type: "reminder.delete", reminder: nil)]
                for handler in onDeviceActions { await handler(actions) }
                return true
            } catch {
                updateProposal(messageId, proposalId) { $0.state = .failed(Self.proposalError(error)) }
                return false
            }
        }
        guard let runner = proposalRunner else {
            updateProposal(messageId, proposalId) { $0.state = .failed("This change can't run here yet. Try again in a moment.") }
            return false
        }
        updateProposal(messageId, proposalId) { $0.state = .running }
        do {
            let out = try await runner.run(p)
            updateProposal(messageId, proposalId) { $0.state = .done(out.message); $0.undo = out.undo }
            return true
        } catch {
            updateProposal(messageId, proposalId) { $0.state = .failed(Self.proposalError(error, for: p)) }
            return false
        }
    }

    /// Like `proposalError`, but a new Hevy workout or routine whose request timed out or lost its connection
    /// may already be saved (Hevy can't delete through its API), so "Try again" would make a duplicate.
    nonisolated static func proposalError(_ error: Error, for p: ProposedAction) -> String {
        let creates = p.kind == .hevyWorkoutCreate || (p.kind == .hevyRoutineUpsert && p.string("routine") == nil)
        let code = (error as? URLError)?.code
        let uncertain = code == .timedOut || code == .networkConnectionLost || mayStillBeRunning(error)
        if creates && uncertain { return "Hevy may have saved it before the connection dropped. Check Hevy before trying again." }
        if p.kind == .gmailSend && uncertain { return "Gmail may have sent it before the connection dropped. Check your Sent folder before trying again." }
        return proposalError(error)
    }

    func cancel(_ messageId: UUID, _ proposalId: String) {
        updateProposal(messageId, proposalId) { p in
            switch p.state { case .pending, .failed: p.state = .cancelled; default: break }
        }
    }

    /// Reverses an applied proposal where that's cheap (a new event, a moved event, a renamed workout).
    @discardableResult
    func undoProposal(_ messageId: UUID, _ proposalId: String) async -> Bool {
        guard let p = proposal(messageId, proposalId), case .done(let message) = p.state, let token = p.undo,
              let runner = proposalRunner else { return false }
        updateProposal(messageId, proposalId) { $0.state = .undoing }
        do {
            try await runner.undo(token)
            updateProposal(messageId, proposalId) { $0.state = .undone; $0.undo = nil }
            return true
        } catch {
            updateProposal(messageId, proposalId) { $0.state = .done(Self.undoFailedText(message, error: Self.proposalError(error))) }
            return false
        }
    }

    /// "Moved it. Couldn't undo: You're offline." A second failed Undo replaces the reason instead of adding another.
    nonisolated static func undoFailedText(_ message: String, error: String) -> String {
        let base = message.range(of: ". Couldn't undo: ").map { String(message[..<$0.lowerBound]) } ?? message
        return base + ". Couldn't undo: " + error
    }

    /// A short, safe message: Hevy and Calendar errors are written for people; anything else stays generic.
    nonisolated static func proposalError(_ error: Error) -> String {
        if let e = error as? LocalizedError, let d = e.errorDescription, error is HevyWriter.WriteError || error is CalendarService.ProposalError { return d }
        if (error as? URLError)?.code == .notConnectedToInternet { return "You're offline. Try again when you're connected." }
        // Loading the exercise library goes through the existing HevyClient.
        if let api = error as? APIError {
            switch api {
            case .missingKey: return HevyWriter.WriteError.missingKey.errorDescription ?? ""
            case .http(let code, _): return HevyWriter.WriteError.http(code, "").errorDescription ?? ""
            default: break
            }
        }
        return "That didn't work. Try again."
    }

    // MARK: Reminder edits (AI round 5)

    /// Puts a reminder the assistant changed back the way it was, then lets the Reminders sync follow. Returns true on success.
    @discardableResult
    func undoEdit(_ messageId: UUID, _ editId: String) async -> Bool {
        guard let client, let i = editMessageIndex(messageId, editId),
              let j = messages[i].edits.firstIndex(where: { $0.id == editId }) else { return false }
        let edit = messages[i].edits[j]
        guard edit.isUndoable, edit.state == .done || edit.state == .failed, let rowId = UUID(uuidString: edit.id) else { return false }
        setEdit(messageId, editId, .undoing)
        do {
            try await LifeRepository(client: client).patch("reminders", id: rowId, edit.restoreFields())
            setEdit(messageId, editId, .undone)
            let actions = [AgentClient.DeviceAction(type: "reminder.upsert", reminder: nil)]
            for handler in onDeviceActions { await handler(actions) }
            return true
        } catch {
            setEdit(messageId, editId, .failed)
            return false
        }
    }

    /// The saved row can replace the local line mid-undo (new message id): find the edit by its own id too.
    private func editMessageIndex(_ messageId: UUID, _ editId: String) -> Int? {
        messages.firstIndex { m in m.id == messageId && m.edits.contains { $0.id == editId } }
            ?? messages.firstIndex { m in m.edits.contains { $0.id == editId } }
    }

    private func setEdit(_ messageId: UUID, _ editId: String, _ state: ChatEdit.State) {
        guard let i = editMessageIndex(messageId, editId),
              let j = messages[i].edits.firstIndex(where: { $0.id == editId }) else { return }
        messages[i].edits[j].state = state
    }

    // MARK: Undo

    /// The reply whose Undo is running.
    private(set) var undoingId: UUID?

    /// Removes the rows one reply created (and only those), after you confirm in the chat.
    /// Same rules as quick capture's undo: a reminder in Apple Reminders is marked for the sync to remove
    /// from both, a person stays if they have other hangouts, an area stays if anything else is in it.
    /// Changes the reply made to existing things are not reversed. Returns false if something couldn't be removed.
    @discardableResult
    func undo(_ messageId: UUID) async -> Bool {
        guard let client, undoingId == nil, let m = messages.first(where: { $0.id == messageId }), !m.created.isEmpty else { return false }
        undoingId = messageId
        defer { undoingId = nil }
        let repo = LifeRepository(client: client)
        var remaining = m.created
        var touchedReminders = false
        var failed = false
        var removedIds: [String] = []
        for table in Self.undoOrder {
            for row in m.created where row.table == table {
                guard let id = UUID(uuidString: row.id) else { remaining.removeAll { $0 == row }; continue }
                do {
                    if try await Self.remove(table, id, repo: repo, client: client) { removedIds.append(row.id) }
                    remaining.removeAll { $0 == row }
                    if table == "reminders" { touchedReminders = true }
                } catch {
                    failed = true
                }
            }
        }
        // Rows of other kinds aren't removed here; drop them so Undo doesn't stay offered for nothing.
        remaining.removeAll { !Self.undoOrder.contains($0.table) }
        if let i = messages.firstIndex(where: { $0.id == messageId }) {
            messages[i].removed += removedIds
            messages[i].created = remaining
            messages[i].undone = remaining.isEmpty
        }
        // Refresh the app and let the Reminders sync remove what was in Apple Reminders.
        let actions = touchedReminders ? [AgentClient.DeviceAction(type: "reminder.delete", reminder: nil)] : []
        for handler in onDeviceActions { await handler(actions) }
        return !failed && remaining.isEmpty
    }

    /// Links first (a hangout before its person, a reminder before its item), areas last.
    nonisolated static let undoOrder = ["interactions", "people", "reminders", "items", "logs", "metrics", "memories", "areas"]

    /// True when the row was removed; false when it was kept (a person with other hangouts, an area in use).
    private static func remove(_ table: String, _ id: UUID, repo: LifeRepository, client: SupabaseClient) async throws -> Bool {
        let key = id.uuidString.lowercased()
        switch table {
        case "items": try await repo.deleteItem(id)
        case "logs": try await repo.deleteLog(id)
        case "metrics", "memories", "interactions": try await repo.delete(table, id: id)
        case "reminders":
            // Same as LifeStore.deleteReminder: in Apple Reminders → pending_delete (the sync removes both).
            let body = try JSONEncoder().encode(["sync_status": JSONValue.string("pending_delete"), "source_modified_at": .of(Date())])
            _ = try await client.rest("PATCH", "reminders", query: [.init(name: "id", value: "eq.\(key)"), .init(name: "apple_reminder_id", value: "not.is.null")],
                                      body: body, prefer: "return=minimal")
            _ = try await client.rest("DELETE", "reminders", query: [.init(name: "id", value: "eq.\(key)"), .init(name: "apple_reminder_id", value: "is.null")],
                                      prefer: "return=minimal")
        case "people":
            // Only a person this reply added, and only if they have no other hangouts.
            let hasOthers = try await hasRows("interactions", "person_id", key, client)
            if hasOthers { return false }
            try await repo.delete("people", id: id)
        case "areas":
            // Only an area this reply added, and only while nothing else is in it.
            for t in ["items", "logs", "metrics", "reminders"] {
                let used = try await hasRows(t, "area_id", key, client)
                if used { return false }
            }
            try await repo.deleteArea(id)
        default: return false
        }
        return true
    }

    private static func hasRows(_ table: String, _ column: String, _ key: String, _ client: SupabaseClient) async throws -> Bool {
        struct IdOnly: Decodable { let id: UUID }
        let data = try await client.rest("GET", table, query: [
            .init(name: "select", value: "id"), .init(name: column, value: "eq.\(key)"), .init(name: "limit", value: "1"),
        ])
        return !(try LifeCoding.decoder.decode([IdOnly].self, from: data)).isEmpty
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
        if error is AgentStreamInterrupted { return true }   // the stream dropped after the turn started
        if error is DecodingError { return true }   // it answered (the turn ran and was saved), just not in a shape we read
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
            if msg.contains("overloaded") { return "Claude is busy right now. Tap Retry in a moment." }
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
