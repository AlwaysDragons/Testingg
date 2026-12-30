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
        guard session != nil else { throw APIError.missingKey("Supabase sign-in") }
        if session!.expiresAt.timeIntervalSinceNow < 60 { _ = adoptNewerStoredSession() }
        guard let s = session, s.expiresAt.timeIntervalSinceNow < 60 else { return }
        if let refreshTask { return try await refreshTask.value }
        let task = Task { try await refresh(s.refreshToken) }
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
        return try await send(method, "rest/v1/\(table)", query: query, body: body, auth: true, prefer: prefer)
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

    private func send(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data?, auth: Bool, prefer: String? = nil, timeout: TimeInterval = 30,
                      contentType: String = "application/json", extraHeaders: [String: String] = [:]) async throws -> Data {
        var comps = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query }
        var req = URLRequest(url: comps.url!)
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
