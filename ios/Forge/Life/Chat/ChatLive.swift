import SwiftUI

// AI round 4 (chat): live progress from the ai-agent stream, buttons that open a screen of the app, and dashboard
// deletes that wait for Confirm. Everything runs through paths the app already has: forge:// links (WidgetDeepLinks)
// and the same Postgres functions the assistant would have called. Nothing new is stored.

// MARK: - Stream

/// One line of the ai-agent NDJSON stream (`stream: true`). Pure, tested in ChatRound4Tests.
enum AgentStreamEvent: Equatable {
    case ping
    /// Short user-facing steps of one tool round ("Checking reminders").
    case progress([String])
    /// The reply, as the same JSON the function returns without streaming.
    case done(Data)
    /// The turn failed: the status the function would have answered with and its error body (`{"error":"rate_limited"}`).
    case failure(status: Int, body: Data)
}

enum AgentStream {
    /// Nil for blank or unreadable lines (they're skipped).
    static func parse(_ line: String) -> AgentStreamEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = obj["type"] as? String else { return nil }
        switch type {
        case "ping":
            return .ping
        case "progress":
            let labels = (obj["labels"] as? [Any] ?? []).compactMap { $0 as? String }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0.count <= 60 }
            return labels.isEmpty ? nil : .progress(labels)
        case "done":
            guard let result = obj["result"], JSONSerialization.isValidJSONObject(result),
                  let body = try? JSONSerialization.data(withJSONObject: result) else { return nil }
            return .done(body)
        case "error":
            let status = (obj["status"] as? Int) ?? 502
            var rest = obj
            rest.removeValue(forKey: "type")
            rest.removeValue(forKey: "status")
            let body = (try? JSONSerialization.data(withJSONObject: rest)) ?? Data()
            return .failure(status: status, body: body)
        default:
            return nil
        }
    }

    static func isCancelled(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// Reads the stream: progress goes to `onProgress`, the reply's JSON is returned. An older function that ignores
    /// `stream` answers with plain JSON, which is returned as it is. Once the function has answered 200 the turn is
    /// running (your message is saved), so a dropped connection after that is `AgentStreamInterrupted`, never a resend.
    static func read(_ request: URLRequest, onProgress: @escaping @MainActor ([String]) -> Void) async throws -> Data {
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            var data = Data()
            for try await b in bytes { data.append(b) }
            throw APIError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        do {
            if !contentType.contains("ndjson") {
                var data = Data()
                for try await b in bytes { data.append(b) }
                return data
            }
            for try await line in bytes.lines {
                guard let event = parse(line) else { continue }
                switch event {
                case .progress(let labels): await onProgress(labels)
                case .done(let data): return data
                case .failure(let status, let body): throw APIError.http(status, String(decoding: body, as: UTF8.self))
                case .ping: continue
                }
            }
        } catch let e as APIError {
            throw e
        } catch {
            if isCancelled(error) { throw error }
            throw AgentStreamInterrupted()
        }
        throw AgentStreamInterrupted()
    }
}

/// The connection dropped after the assistant started: the reply may still be saved (ChatStore shows "Still working").
struct AgentStreamInterrupted: Error {}

// MARK: - Live steps next to the typing dots

extension ChatProgress {
    /// Most steps kept for one reply.
    static let maxSteps = 12

    /// Adds one round's steps, each once, in order.
    static func merge(_ steps: [String], _ labels: [String]) -> [String] {
        var out = steps
        for l in labels where !out.contains(l) && out.count < maxSteps { out.append(l) }
        return out
    }

    /// The line next to the dots: the real current step once the assistant reports one, else the guess from your words.
    static func line(hint: String?, steps: [String], seconds: Double) -> String? {
        guard let last = steps.last else { return line(hint: hint, seconds: seconds) }
        return seconds > 45 ? "Still working on it" : last
    }

    /// The finished steps shown as small chips under the dots (the newest few; the current one is the line).
    static func doneSteps(_ steps: [String], limit: Int = 3) -> [String] {
        Array(steps.dropLast().suffix(limit))
    }
}

// MARK: - Buttons that open a screen

/// A button under a reply that opens a screen of the app (`links` in the ai-agent reply, `open_screen`).
struct ChatLink: Codable, Hashable, Sendable {
    let label: String
    let url: String

    init(label: String, url: String) {
        self.label = label
        self.url = url
    }

    /// Only forge:// links the app knows how to open.
    var target: URL? {
        guard let u = URL(string: url), u.scheme == "forge", DeepLinkRoute(u) != nil else { return nil }
        return u
    }

    /// Each link once, only ones the app can open, with a short label. At most `limit`.
    static func cleaned(_ links: [ChatLink]?, limit: Int = 2) -> [ChatLink] {
        var seen = Set<String>()
        var out: [ChatLink] = []
        for l in links ?? [] {
            let label = l.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, label.count <= 40, l.target != nil, seen.insert(l.url).inserted else { continue }
            out.append(ChatLink(label: label, url: l.url))
            if out.count == limit { break }
        }
        return out
    }

    var symbol: String {
        guard let t = target, let route = DeepLinkRoute(t) else { return "arrow.up.forward.app" }
        switch route {
        case .reminders: return "bell"
        case .gym, .workout: return "dumbbell"
        case .nutrition: return "fork.knife"
        case .expense, .pay: return "dollarsign.circle"
        case .packages: return "shippingbox"
        case .concerts: return "music.note"
        case .lawnBros, .lawnBrosLeads, .lawnBrosLead, .lawnBrosQuote, .lawnBrosJob: return "leaf"
        case .quickAdd: return "plus"
        case .task: return "checklist"
        case .area: return "square.grid.2x2"
        }
    }
}

/// The "Open …" buttons under a reply. A tap closes the chat, then opens the screen the way a widget would.
struct ChatLinksRow: View {
    let links: [ChatLink]
    @Environment(ChatStore.self) private var chat

    var body: some View {
        HStack(spacing: DS.Space.s) {
            ForEach(links, id: \.url) { link in
                Button {
                    DS.Haptics.selection()
                    Self.open(link, chat: chat)
                } label: {
                    Label(link.label, systemImage: link.symbol)
                        .font(DS.Typo.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .buttonStyle(.dsSecondary(size: .small))
                .accessibilityHint("Closes the chat and opens it")
            }
            Spacer(minLength: 0)
        }
    }

    @MainActor
    static func open(_ link: ChatLink, chat: ChatStore) {
        guard let url = link.target else { return }
        chat.isPresented = false
        // The chat sheet has to be gone before the screen's sheet can show.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(550))
            WidgetDeepLinks.request(url)
        }
    }
}

// MARK: - Dashboard deletes after Confirm

/// Runs a confirmed `dashboard.delete` card: the very Postgres function the assistant would have called, as you
/// (RLS applies). Only the delete functions below, with only their own arguments, are ever called from a card.
@MainActor
enum DashboardDeletes {
    /// Tool → database function and the argument names it takes.
    nonisolated static let functions: [String: (fn: String, keys: Set<String>)] = [
        "delete_item": ("ai_delete_item", ["p_id"]),
        "delete_reminder": ("ai_delete_reminder", ["p_id"]),
        "delete_subscription": ("ai_delete_subscription", ["p_id"]),
        "delete_log": ("ai_delete_log", ["p_id"]),
        "delete_interaction": ("ai_delete_interaction", ["p_id"]),
        "delete_person": ("ai_remove_person", ["p_person"]),
        "delete_metric": ("ai_delete_metric", ["p_name", "p_area", "p_date"]),
        "delete_document": ("ai_delete_document", ["p_id"]),
    ]

    /// The function and arguments a card may run, or nil when the card isn't one of these exact deletes. Pure.
    nonisolated static func request(_ p: ProposedAction) -> (fn: String, args: [String: JSONValue])? {
        guard p.kind == .dashboardDelete, let tool = p.string("tool"), let spec = functions[tool], p.string("fn") == spec.fn else { return nil }
        let args = p.payload["args"]?.object ?? [:]
        guard !args.isEmpty, Set(args.keys).isSubset(of: spec.keys) else { return nil }
        if spec.keys.contains("p_id") {
            guard let id = args["p_id"]?.string, UUID(uuidString: id) != nil else { return nil }
        }
        if spec.keys.contains("p_person") || spec.keys.contains("p_name") {
            guard (args["p_person"] ?? args["p_name"])?.string?.isEmpty == false else { return nil }
        }
        return (spec.fn, args)
    }

    /// The file path `ai_delete_document` returns (nil for every other delete, or a document without a file). Pure.
    nonisolated static func storedFile(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let path = obj["file_path"] as? String, !path.isEmpty, !path.contains("..") else { return nil }
        return path
    }

    /// Returns the card's done line.
    static func run(_ p: ProposedAction, client: SupabaseClient) async throws -> String {
        guard let r = request(p) else { throw CalendarService.ProposalError.other("This delete can't run here.") }
        let data: Data
        do {
            data = try await client.rest("POST", "rpc/\(r.fn)", body: try JSONEncoder().encode(r.args))
        } catch APIError.http(let code, _) where (400..<500).contains(code) && code != 401 {
            throw CalendarService.ProposalError.other("Couldn't delete it. It may already be gone.")
        }
        // A document's attached file goes too, the same as deleting it on the Documents screen.
        if let path = storedFile(from: data) { try? await client.removeObject(bucket: "documents", path: path) }
        return p.string("tool") == "delete_person" ? "Removed" : "Deleted"
    }
}
