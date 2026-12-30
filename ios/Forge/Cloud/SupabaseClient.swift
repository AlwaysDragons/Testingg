import Foundation

/// Signed-in Supabase session (stored in the Keychain).
struct SupabaseSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userId: String
    var email: String?
}

/// Minimal Supabase client: email-code auth + PostgREST. No SDK dependency.
/// Uses only the public anon key; Row Level Security protects every row.
actor SupabaseClient {
    let baseURL: URL
    let anonKey: String
    private(set) var session: SupabaseSession?
    private let onSessionChange: @Sendable (SupabaseSession?) -> Void
    /// Reads the saved session. Siri, the Watch and background tasks use their own client; when one of them
    /// refreshes, the single-use refresh token this client holds is spent, so adopt the newer saved one.
    private let loadStored: @Sendable () -> SupabaseSession?

    init(baseURL: URL, anonKey: String, session: SupabaseSession?, loadStored: @escaping @Sendable () -> SupabaseSession? = { nil },
         onSessionChange: @escaping @Sendable (SupabaseSession?) -> Void) {
        self.baseURL = baseURL
        self.anonKey = anonKey
        self.session = session
        self.loadStored = loadStored
        self.onSessionChange = onSessionChange
    }

    /// Takes the saved session if another client refreshed it (same user, newer token).
    private func adoptNewerStoredSession() -> Bool {
        guard let current = session, let stored = loadStored(), stored.userId == current.userId,
              stored.refreshToken != current.refreshToken, stored.expiresAt > current.expiresAt else { return false }
        session = stored
        return true
    }

    private struct TokenResponse: Decodable {
        struct User: Decodable { let id: String; let email: String? }
        let accessToken: String
        let refreshToken: String
        let expiresIn: Double
        let user: User
    }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    // MARK: Auth

    /// Emails a 6-digit sign-in code.
    func sendCode(email: String) async throws {
        _ = try await send("POST", "auth/v1/otp", body: try JSONEncoder().encode(["email": JSONValue.string(email), "create_user": .bool(true)]), auth: false)
    }

    /// Exchanges the emailed code for a session.
    func verify(email: String, code: String) async throws {
        let body = try JSONEncoder().encode(["type": "email", "email": email, "token": code])
        let data = try await send("POST", "auth/v1/verify", body: body, auth: false)
        try setSession(from: data)
    }

    func signOut() async {
        if session != nil { _ = try? await send("POST", "auth/v1/logout", body: nil, auth: true) }
        updateSession(nil)
    }

    /// In-flight refresh, shared so parallel requests don't each spend the (single-use) refresh token.
    private var refreshTask: Task<Void, Error>?

    private func refreshIfNeeded() async throws {
        guard let current = session else { throw APIError.missingKey("Supabase sign-in") }
        if current.expiresAt.timeIntervalSinceNow < 60 { _ = adoptNewerStoredSession() }
        guard let s = session, s.expiresAt.timeIntervalSinceNow < 60 else { return }
        try await runRefresh(s.refreshToken)
    }

    /// The server rejected a token the device thought was still valid (clock skew, revoked on another
    /// device): refresh now, whatever `expiresAt` says. Shares an in-flight refresh like `refreshIfNeeded`.
    private func forceRefresh(rejected token: String) async throws {
        guard let s = session else { throw APIError.missingKey("Supabase sign-in") }
        // Someone already refreshed since the rejected request was sent: just use the new token.
        if s.accessToken != token { return }
        if adoptNewerStoredSession() { return }
        try await runRefresh(s.refreshToken)
    }

    private func runRefresh(_ token: String) async throws {
        if let refreshTask { return try await refreshTask.value }
        let task = Task { try await refresh(token) }
        refreshTask = task
        defer { refreshTask = nil }
        try await task.value
    }

    private func refresh(_ token: String) async throws {
        let body = try JSONEncoder().encode(["refresh_token": token])
        do {
            let data = try await send("POST", "auth/v1/token", query: [URLQueryItem(name: "grant_type", value: "refresh_token")], body: body, auth: false)
            // Signed out while the refresh was in flight: don't bring the session back (and save it to the Keychain).
            guard session != nil else { throw APIError.missingKey("Supabase sign-in") }
            try setSession(from: data)
        } catch APIError.http(let code, let msg) where code == 400 || code == 401 {
            if adoptNewerStoredSession() { return }   // another client already refreshed it
            if session?.refreshToken == token { updateSession(nil) }  // revoked/expired: sign in again
            throw APIError.http(code, msg)
        }
    }

    private func setSession(from data: Data) throws {
        let t = try Self.decoder.decode(TokenResponse.self, from: data)
        updateSession(SupabaseSession(accessToken: t.accessToken, refreshToken: t.refreshToken,
                                      expiresAt: Date().addingTimeInterval(t.expiresIn), userId: t.user.id, email: t.user.email))
    }

    private func updateSession(_ s: SupabaseSession?) {
        session = s
        onSessionChange(s)
    }

    // MARK: Session access (realtime, user-scoped writes)

    /// A fresh access token, refreshing it first if it is about to expire.
    func accessToken() async throws -> String {
        try await refreshIfNeeded()
        guard let s = session else { throw APIError.missingKey("Supabase sign-in") }
        return s.accessToken
    }

    var userId: String? { session?.userId }

    // MARK: PostgREST

    /// Calls `/rest/v1/<table>`. Returns the raw response body.
    @discardableResult
    func rest(_ method: String, _ table: String, query: [URLQueryItem] = [], body: Data? = nil, prefer: String? = nil) async throws -> Data {
        try await refreshIfNeeded()
        let sentToken = session?.accessToken
        do {
            return try await send(method, "rest/v1/\(table)", query: query, body: body, auth: true, prefer: prefer)
        } catch APIError.http(401, _) where sentToken != nil {
            // An expired JWT is refused before anything runs, so sending it again is safe for any method.
            try await forceRefresh(rejected: sentToken ?? "")
            return try await send(method, "rest/v1/\(table)", query: query, body: body, auth: true, prefer: prefer)
        }
    }

    /// Calls the Edge Function `/functions/v1/<name>` as the signed-in user.
    func invoke(_ name: String, body: Data, timeout: TimeInterval = 90, headers: [String: String] = [:]) async throws -> Data {
        try await refreshIfNeeded()
        return try await send("POST", "functions/v1/\(name)", body: body, auth: true, timeout: timeout, extraHeaders: headers)
    }

    /// The request `invoke` would send, for reading a streamed answer outside the actor (the chat's live progress).
    func functionRequest(_ name: String, body: Data, timeout: TimeInterval = 90, headers: [String: String] = [:]) async throws -> URLRequest {
        try await refreshIfNeeded()
        var req = URLRequest(url: baseURL.appendingPathComponent("functions/v1/\(name)"))
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue(anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(session?.accessToken ?? anonKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/x-ndjson, application/json", forHTTPHeaderField: "Accept")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = body
        return req
    }

    // MARK: Storage (private buckets; files under "<user_id>/...")

    /// Uploads (or replaces) a file in a private bucket.
    func upload(bucket: String, path: String, data: Data, contentType: String) async throws {
        try await refreshIfNeeded()
        _ = try await send("POST", "storage/v1/object/\(bucket)/\(path)", body: data, auth: true, prefer: nil, timeout: 60,
                           contentType: contentType, extraHeaders: ["x-upsert": "true"])
    }

    /// A time-limited URL for a private file (the only way the app reads stored photos).
    func signedURL(bucket: String, path: String, expiresIn: Int = 3600) async throws -> URL {
        try await refreshIfNeeded()
        struct Signed: Decodable { let signedURL: String }
        let body = try JSONEncoder().encode(["expiresIn": expiresIn])
        let data = try await send("POST", "storage/v1/object/sign/\(bucket)/\(path)", body: body, auth: true)
        let signed = try JSONDecoder().decode(Signed.self, from: data)
        guard let url = URL(string: baseURL.absoluteString + "/storage/v1" + signed.signedURL) else { throw APIError.badResponse }
        return url
    }

    func removeObject(bucket: String, path: String) async throws {
        try await refreshIfNeeded()
        _ = try await send("DELETE", "storage/v1/object/\(bucket)/\(path)", body: nil, auth: true)
    }

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try Self.decoder.decode(type, from: data)
    }

    // MARK: Transport

    /// Sends the request; reads (GET / HEAD) that fail for a passing reason (dropped connection, timeout,
    /// 502-504) are tried again up to twice with a short wait, so a flaky network doesn't show "Couldn't sync".
    /// Writes are never repeated (the first one may have landed).
    private func send(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data?, auth: Bool, prefer: String? = nil, timeout: TimeInterval = 30,
                      contentType: String = "application/json", extraHeaders: [String: String] = [:]) async throws -> Data {
        var attempt = 0
        while true {
            do {
                return try await sendOnce(method, path, query: query, body: body, auth: auth, prefer: prefer, timeout: timeout,
                                          contentType: contentType, extraHeaders: extraHeaders)
            } catch {
                guard let wait = Self.retryDelay(method: method, error: error, attempt: attempt), !Task.isCancelled else { throw error }
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    /// Seconds to wait before trying a failed request again, or nil to give up (pure, unit-tested).
    nonisolated static func retryDelay(method: String, error: Error, attempt: Int, maxRetries: Int = 2) -> TimeInterval? {
        guard attempt < maxRetries, ["GET", "HEAD"].contains(method.uppercased()), isTransient(error) else { return nil }
        return attempt == 0 ? 0.6 : 1.8
    }

    /// Failures worth one more try: the network blinked or the gateway was briefly unavailable.
    /// Not: offline (it won't fix itself in a second), cancelled, auth or client errors.
    nonisolated static func isTransient(_ error: Error) -> Bool {
        if case APIError.http(let code, _) = error { return [502, 503, 504].contains(code) }
        guard let url = error as? URLError else { return false }
        switch url.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed, .cannotFindHost, .secureConnectionFailed:
            return true
        default:
            return false
        }
    }

    private func sendOnce(_ method: String, _ path: String, query: [URLQueryItem], body: Data?, auth: Bool, prefer: String?, timeout: TimeInterval,
                          contentType: String, extraHeaders: [String: String]) async throws -> Data {
        guard var comps = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else { throw APIError.badResponse }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw APIError.badResponse }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue(anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth ? (session?.accessToken ?? anonKey) : anonKey)", forHTTPHeaderField: "Authorization")
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
        req.httpBody = body
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw APIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return data
    }
}
