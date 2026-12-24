import Foundation

/// Talks to the Lawn Bros Apps Script web app exactly like the web admin (app.js + admin-auth.js):
/// GET `?type=<name>&t=<token>`, POST a JSON body (with `"t"`) as `text/plain;charset=utf-8`,
/// and every reply is JSON with `ok`. The PIN is only ever sent in the `admin_auth` body.
struct LawnBrosClient: Sendable {
    /// The public web-app URL (same as `WEBHOOK` in app.js). Not a secret: access needs a session token.
    static let webhook = URL(string: "https://script.google.com/macros/s/AKfycby29cKg_swBPid5lL9snVUH9Y5uO-nYOUDII_sH3t-z6sYaDSmg4XAxVTYGQ1Bjk1JIyA/exec")!

    enum Failure: Error, Equatable {
        /// The session expired or was revoked: sign out to the PIN screen.
        case loginRequired
        /// Server answered `ok: false` (message from the server, if any).
        case server(String)
        /// No signal, timeout, or a reply that wasn't JSON.
        case offline
    }

    var token: String

    typealias Reply = [String: JSONValue]

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 25
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    func get(_ type: String) async throws -> Reply {
        var comps = URLComponents(url: Self.webhook, resolvingAgainstBaseURL: false)!
        var items = [URLQueryItem(name: "type", value: type)]
        if !token.isEmpty { items.append(URLQueryItem(name: "t", value: token)) }
        comps.queryItems = items
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "GET"
        return try await send(req)
    }

    /// POSTs `body` (`type` plus fields). The token is added as `t`, except for `admin_auth`.
    func post(_ type: String, _ fields: [String: JSONValue] = [:]) async throws -> Reply {
        var body = fields
        body["type"] = .string(type)
        if type != "admin_auth", !token.isEmpty { body["t"] = .string(token) }
        var req = URLRequest(url: Self.webhook)
        req.httpMethod = "POST"
        req.setValue("text/plain;charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(JSONValue.object(body))
        return try await send(req)
    }

    /// Apps Script answers a POST with a redirect; URLSession follows it with a GET, as browsers do.
    private func send(_ req: URLRequest) async throws -> Reply {
        let data: Data
        do { (data, _) = try await Self.session.data(for: req) } catch { throw Failure.offline }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw Failure.offline }
        return try Self.check(reply)
    }

    /// Every reply is checked: `login_required` signs out, `ok: false` is an error.
    static func check(_ r: Reply) throws -> Reply {
        if r["error"]?.string == "login_required" { throw Failure.loginRequired }
        guard r["ok"]?.bool == true else { throw Failure.server(r["error"]?.lbText ?? "") }
        return r
    }

    // MARK: Actions

    struct Session: Sendable { var token: String; var who: String }

    /// PIN sign-in. Errors: "locked" (too many tries) or "bad_pin".
    static func signIn(who: String, pin: String) async throws -> Session {
        let digits = pin.filter(\.isNumber)
        let client = LawnBrosClient(token: "")
        let r: Reply
        do {
            r = try await client.post("admin_auth", ["who": .string(who), "pin": .string(digits)])
        } catch Failure.server(let e) {
            throw Failure.server(e.isEmpty ? "bad_pin" : e)
        }
        guard let t = r["token"]?.string, !t.isEmpty else { throw Failure.server("bad_pin") }
        return Session(token: t, who: r["who"]?.string ?? who)
    }

    func signOut() async { _ = try? await post("admin_logout") }

    /// The admin state. A `public` reply means the token isn't accepted.
    func loadAdmin() async throws -> LBAdminData {
        let r = try await post("admin_load")
        if r["public"]?.bool == true { throw Failure.loginRequired }
        return LBAdminData(raw: r["data"]?.object ?? [:])
    }

    /// Read-modify-write (app.js `saveState`): loads the latest copy, changes one key, saves only that key.
    func save(_ key: String, user: String, mutate: (LBAdminData) -> JSONValue) async throws -> LBAdminData {
        let fresh = try await loadAdmin()
        let value = mutate(fresh)
        let r = try await post("admin_save", ["user": .string(user.isEmpty ? "admin" : user), "data": .object([key: value])])
        return LBAdminData(raw: r["data"]?.object ?? fresh.raw)
    }

    /// Read-modify-write for saves that need more than one key (availability plus its deletes).
    func saveData(user: String, mutate: (LBAdminData) -> [String: JSONValue]) async throws -> LBAdminData {
        let fresh = try await loadAdmin()
        let r = try await post("admin_save", ["user": .string(user.isEmpty ? "admin" : user), "data": .object(mutate(fresh))])
        return LBAdminData(raw: r["data"]?.object ?? fresh.raw)
    }

    func loadQuotes() async throws -> [LBQuote] {
        let r = try await get("quotes_load")
        return Array((r["quotes"]?.array ?? []).map { LBQuote(json: $0.object) }.reversed())   // newest first
    }

    func loadLeads() async throws -> (leads: [LBNextdoorLead], runs: [LBScraperRun]) {
        let r = try await get("leads_load")
        return ((r["leads"]?.array ?? []).map { LBNextdoorLead(json: $0.object) }, (r["runs"]?.array ?? []).map { LBScraperRun(json: $0.object) })
    }
}
