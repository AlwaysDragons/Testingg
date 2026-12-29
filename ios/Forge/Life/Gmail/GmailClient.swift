import Foundation

/// Gmail REST v1 (`https://gmail.googleapis.com/gmail/v1/users/me/...`) with the token from `GmailAuth`.
/// Reads messages and threads, creates drafts and sends a draft. Sending is only called from a confirmed card.
@MainActor
struct GmailClient {
    let auth: GmailAuth
    static let base = "https://gmail.googleapis.com/gmail/v1/users/me/"

    struct Header: Decodable, Hashable, Sendable { let name: String; let value: String }
    struct Body: Decodable, Hashable, Sendable { let data: String?; let size: Int? }
    struct Part: Decodable, Hashable, Sendable {
        let mimeType: String?
        let headers: [Header]?
        let body: Body?
        let parts: [Part]?
    }
    struct Message: Decodable, Hashable, Identifiable, Sendable {
        let id: String
        let threadId: String?
        let snippet: String?
        let internalDate: String?
        let labelIds: [String]?
        let payload: Part?

        func header(_ name: String) -> String? {
            payload?.headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
                .map { GmailCoding.decodeHeaderWords($0.value) }
        }
        var date: Date? { internalDate.flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) } }
        /// The text/plain body (first one found), or the HTML part with tags removed.
        var plainText: String? { payload.flatMap(GmailClient.text(in:)) }
    }
    struct MessageRef: Decodable, Sendable { let id: String; let threadId: String? }
    struct MessageList: Decodable { let messages: [MessageRef]?; let nextPageToken: String? }
    struct Thread: Decodable { let id: String; let messages: [Message]? }
    struct Draft: Decodable { let id: String; let message: MessageRef? }
    struct Profile: Decodable { let emailAddress: String }

    // MARK: Reads

    func profileEmail() async throws -> String {
        let p: Profile = try await get("profile")
        return p.emailAddress
    }

    func listMessages(query: String?, max: Int = 20) async throws -> [MessageRef] {
        var items = [URLQueryItem(name: "maxResults", value: String(Swift.max(1, Swift.min(100, max))))]
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        let list: MessageList = try await get("messages", query: items)
        return list.messages ?? []
    }

    /// One page of a search (ids only). Pass the previous page's `nextPageToken` to read on.
    func listMessagePage(query: String?, pageSize: Int = 100, pageToken: String? = nil) async throws -> MessageList {
        var items = [URLQueryItem(name: "maxResults", value: String(Swift.max(1, Swift.min(500, pageSize))))]
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if let pageToken, !pageToken.isEmpty { items.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        return try await get("messages", query: items)
    }

    /// Every match of a search, following `nextPageToken`, up to `maxPages` pages.
    /// `complete` is false when pages were left unread, so callers don't treat the result as the whole mailbox.
    func listAllMessages(query: String?, pageSize: Int = 100, maxPages: Int = 10) async throws -> (refs: [MessageRef], complete: Bool) {
        var refs: [MessageRef] = []
        var token: String?
        var pages = 0
        repeat {
            let page = try await listMessagePage(query: query, pageSize: pageSize, pageToken: token)
            refs += page.messages ?? []
            pages += 1
            token = page.nextPageToken.flatMap { $0.isEmpty ? nil : $0 }
        } while token != nil && pages < Swift.max(1, maxPages)
        return (refs, token == nil)
    }

    /// format "metadata" (headers only, with snippet) or "full" (bodies).
    func message(_ id: String, full: Bool = false) async throws -> Message {
        var items = [URLQueryItem(name: "format", value: full ? "full" : "metadata")]
        if !full {
            for h in ["From", "To", "Subject", "Date", "Message-ID", "References", "Reply-To"] {
                items.append(URLQueryItem(name: "metadataHeaders", value: h))
            }
        }
        return try await get("messages/\(Self.pathSafe(id))", query: items)
    }

    /// Several messages at once (metadata), newest-first order kept; failures are skipped.
    func messages(_ refs: [MessageRef], full: Bool = false) async -> [Message] {
        let client = self
        return await withTaskGroup(of: (Int, Message?).self) { group in
            for (i, r) in refs.enumerated() {
                group.addTask { @MainActor in (i, try? await client.message(r.id, full: full)) }
            }
            var out: [(Int, Message)] = []
            for await (i, m) in group { if let m { out.append((i, m)) } }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    func thread(_ id: String) async throws -> Thread {
        try await get("threads/\(Self.pathSafe(id))", query: [URLQueryItem(name: "format", value: "metadata")])
    }

    // MARK: Writes

    func createDraft(raw: String, threadId: String?) async throws -> Draft {
        var message: [String: Any] = ["raw": GmailCoding.base64url(raw)]
        if let threadId, !threadId.isEmpty { message["threadId"] = threadId }
        return try await send("drafts", method: "POST", json: ["message": message])
    }

    /// Only from a confirmed `gmail_send` card.
    func sendDraft(id: String) async throws -> MessageRef {
        try await send("drafts/send", method: "POST", json: ["id": id])
    }

    func deleteDraft(id: String) async throws {
        let _: Empty = try await send("drafts/\(Self.pathSafe(id))", method: "DELETE", json: nil)
    }

    // MARK: Plumbing

    private struct Empty: Decodable {}

    /// Pure: retry once for 429 / 500 / 502 / 503 / 504 on reads only.
    nonisolated static func shouldRetry(status: Int, method: String?, alreadyRetried: Bool) -> Bool {
        guard !alreadyRetried, (method ?? "GET").uppercased() == "GET" else { return false }
        return status == 429 || [500, 502, 503, 504].contains(status)
    }

    nonisolated static func pathSafe(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        var c = URLComponents(string: Self.base + path)
        if !query.isEmpty { c?.queryItems = query }
        guard let url = c?.url else { throw GmailError.google("Bad Gmail request.") }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        return try await perform(req)
    }

    private func send<T: Decodable>(_ path: String, method: String, json: [String: Any]?) async throws -> T {
        guard let url = URL(string: Self.base + path) else { throw GmailError.google("Bad Gmail request.") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 30
        if let json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return try await perform(req)
    }

    /// Adds the bearer token; on a 401 refreshes once and retries. A read that hits Gmail's rate limit or a
    /// passing server error is tried once more after a short pause (never a send or a draft: no doubles).
    private func perform<T: Decodable>(_ base: URLRequest, retried: Bool = false, backedOff: Bool = false) async throws -> T {
        var req = base
        req.setValue("Bearer " + (try await auth.accessToken()), forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401, !retried {
            auth.invalidateAccessToken()
            return try await perform(base, retried: true, backedOff: backedOff)
        }
        if Self.shouldRetry(status: code, method: base.httpMethod, alreadyRetried: backedOff) {
            try await Task.sleep(nanoseconds: 1_200_000_000)
            return try await perform(base, retried: retried, backedOff: true)
        }
        guard (200..<300).contains(code) else { throw GmailError.http(code) }
        if data.isEmpty || T.self == Empty.self { return try JSONDecoder().decode(T.self, from: Data("{}".utf8)) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: Body text

    nonisolated static func text(in part: Part) -> String? {
        if let plain = first(part, mime: "text/plain") { return plain }
        if let html = first(part, mime: "text/html") { return GmailText.stripHTML(html) }
        return nil
    }

    nonisolated private static func first(_ part: Part, mime: String) -> String? {
        if part.mimeType?.lowercased() == mime, let d = part.body?.data, let data = GmailCoding.base64urlDecode(d) {
            return String(decoding: data, as: UTF8.self)
        }
        for p in part.parts ?? [] { if let t = first(p, mime: mime) { return t } }
        return nil
    }
}
