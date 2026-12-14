import Foundation

/// A connected inbox (`email_accounts`). Tokens never reach the app; they stay in the Edge Function.
struct EmailAccount: Decodable, Identifiable, Hashable, Sendable {
    var id: UUID
    var email: String
    var status: String
    var lastScannedAt: Date?
    var needsReconnect: Bool { status == "needs_reconnect" }
}

/// An email the server judged important (`email_highlights`).
struct EmailHighlight: Decodable, Identifiable, Hashable, Sendable {
    var id: UUID
    var accountId: UUID
    var threadId: String?
    var fromName: String?
    var fromEmail: String?
    var subject: String?
    var snippet: String?
    var receivedAt: Date
    var category: String
    var why: String?
    var action: String?
    var importance: Int

    var sender: String { fromName ?? fromEmail ?? "Unknown sender" }
    var symbol: String {
        switch category {
        case "business": return "leaf"
        case "people": return "person"
        case "bills": return "creditcard"
        default: return "envelope"
        }
    }
}

/// Email: connected Gmail accounts and the important emails the `email` Edge Function found.
@Observable
@MainActor
final class EmailStore {
    private(set) var accounts: [EmailAccount] = []
    private(set) var highlights: [EmailHighlight] = []
    private(set) var scanning = false
    var lastError: String?
    private var client: SupabaseClient?

    var isSignedIn: Bool { client != nil }

    func connect(_ client: SupabaseClient?, scan shouldScan: Bool) async {
        self.client = client
        await reload()
        if shouldScan { await scan() }
    }

    func reload() async {
        guard let client else { accounts = []; highlights = []; return }
        let repo = LifeRepository(client: client)
        accounts = (try? await repo.get("email_accounts", ["select": "id,email,status,last_scanned_at", "order": "created_at.asc"])) ?? []
        let since = LifeCoding.dayString(Date().addingTimeInterval(-14 * 86_400))
        highlights = (try? await repo.get("email_highlights", [
            "select": "id,account_id,thread_id,from_name,from_email,subject,snippet,received_at,category,why,action,importance",
            "dismissed": "is.false", "received_at": "gte.\(since)", "order": "importance.desc,received_at.desc", "limit": "50",
        ])) ?? []
    }

    /// Checks every inbox for new mail. The server skips accounts scanned in the last 10 minutes unless forced.
    func scan(force: Bool = false) async {
        guard let client, !accounts.isEmpty, !scanning else { return }
        scanning = true
        defer { scanning = false }
        do {
            _ = try await client.invoke("email", body: try JSONSerialization.data(withJSONObject: ["action": "scan", "force": force]), timeout: 120)
            lastError = nil
        } catch {
            lastError = "Couldn't check email. Try again later."
        }
        await reload()
    }

    /// The Google sign-in page for adding an inbox.
    func signInURL() async -> URL? {
        guard let client else { lastError = "Sign in (Settings → Cloud sync) to connect email."; return nil }
        do {
            let data = try await client.invoke("email", body: try JSONSerialization.data(withJSONObject: ["action": "start"]))
            guard let s = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["url"] as? String, let url = URL(string: s) else {
                lastError = "Email isn't set up on the server yet (see TESTING.md)."
                return nil
            }
            return url
        } catch {
            lastError = "Email isn't set up on the server yet (see TESTING.md)."
            return nil
        }
    }

    func dismiss(_ h: EmailHighlight) async {
        guard let client else { return }
        highlights.removeAll { $0.id == h.id }
        do { try await LifeRepository(client: client).patch("email_highlights", id: h.id, ["dismissed": .bool(true)]) }
        catch { lastError = "Couldn't hide that email."; await reload() }
    }

    /// Removes the inbox, its token and its highlights.
    func disconnect(_ a: EmailAccount) async {
        guard let client else { return }
        do { try await LifeRepository(client: client).delete("email_accounts", id: a.id) }
        catch { lastError = "Couldn't disconnect \(a.email)." }
        await reload()
    }

    /// Opens the thread in Gmail on the web (signed into the right account).
    func webURL(_ h: EmailHighlight) -> URL? {
        guard let account = accounts.first(where: { $0.id == h.accountId }) else { return nil }
        let thread = h.threadId.map { "#all/\($0)" } ?? ""
        return URL(string: "https://mail.google.com/mail/?authuser=\(account.email.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")\(thread)")
    }
}
