import Foundation
import AuthenticationServices
import Observation
import UIKit

/// Google sign-in for Gmail without a Google SDK: OAuth 2.0 for an iOS client with PKCE in
/// `ASWebAuthenticationSession`. The session catches the `com.googleusercontent.apps.<id>:/oauthredirect` redirect
/// itself, so the scheme doesn't need to be in Info.plist (the client ID is only known once you paste it).
///
/// The client ID isn't a secret (an iOS client has no secret) and lives in UserDefaults. The refresh and access
/// tokens live in the Keychain, on this phone only.
@MainActor
@Observable
final class GmailAuth {
    static let shared = GmailAuth()

    enum Keys {
        static let clientId = "gmail.clientId"
        static let email = "gmail.email"
        // Keychain accounts
        static let refresh = "gmail.refresh"
        static let access = "gmail.access"
        static let expiry = "gmail.accessExpiry"
    }

    var clientId: String {
        didSet { UserDefaults.standard.set(clientId.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.clientId) }
    }
    private(set) var email: String?
    private(set) var isConnected: Bool
    private(set) var isSigningIn = false

    @ObservationIgnored private var session: ASWebAuthenticationSession?
    @ObservationIgnored private var presenter: GmailAuthPresenter?
    @ObservationIgnored private var refreshTask: Task<String, Error>?

    private init() {
        clientId = UserDefaults.standard.string(forKey: Keys.clientId) ?? ""
        email = UserDefaults.standard.string(forKey: Keys.email)
        isConnected = !Keychain.get(Keys.refresh).isEmpty
    }

    /// One line for Settings rows.
    var statusLine: String {
        if isConnected { return email.map { "Connected · \($0)" } ?? "Connected" }
        return clientId.isEmpty ? "Not set up" : "Not connected"
    }

    // MARK: Sign in

    func signIn() async throws {
        let id = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw GmailError.noClientId }
        guard let scheme = GmailCoding.reversedClientId(id), let redirect = GmailCoding.redirectURI(clientId: id) else { throw GmailError.badClientId }
        let verifier = GmailCoding.makeVerifier()
        let state = UUID().uuidString
        guard let url = GmailCoding.authorizationURL(clientId: id, challenge: GmailCoding.challenge(for: verifier), state: state) else {
            throw GmailError.badClientId
        }
        isSigningIn = true
        defer { isSigningIn = false; session = nil; presenter = nil }

        let anchor = Self.keyWindow()
        let presenter = GmailAuthPresenter(anchor: anchor)
        self.presenter = presenter
        let callback: URL = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { url, error in
                if let url { cont.resume(returning: url); return }
                if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin { cont.resume(throwing: GmailError.cancelled); return }
                cont.resume(throwing: error ?? GmailError.cancelled)
            }
            s.presentationContextProvider = presenter
            s.prefersEphemeralWebBrowserSession = false
            self.session = s
            if !s.start() { cont.resume(throwing: GmailError.google("Couldn't open Google sign-in.")) }
        }
        let code = try GmailCoding.code(fromRedirect: callback, expectedState: state)
        let token = try await Self.tokenRequest([
            ("code", code), ("client_id", id), ("code_verifier", verifier),
            ("grant_type", "authorization_code"), ("redirect_uri", redirect),
        ])
        guard let refresh = token.refreshToken, !refresh.isEmpty else {
            throw GmailError.google("Google didn't return a refresh token. Remove Forge at myaccount.google.com/permissions and connect again.")
        }
        Keychain.set(refresh, for: Keys.refresh)
        store(token)
        isConnected = true
        if let address = try? await GmailClient(auth: self).profileEmail() {
            email = address
            UserDefaults.standard.set(address, forKey: Keys.email)
        }
    }

    /// Revokes the grant at Google (best effort) and clears the tokens and saved style here.
    func signOut() async {
        let token = Keychain.get(Keys.refresh).isEmpty ? Keychain.get(Keys.access) : Keychain.get(Keys.refresh)
        if !token.isEmpty, let url = URL(string: "https://oauth2.googleapis.com/revoke") {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 15
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = GmailCoding.formBody([("token", token)])
            _ = try? await URLSession.shared.data(for: req)
        }
        Keychain.set("", for: Keys.refresh)
        Keychain.set("", for: Keys.access)
        Keychain.set("", for: Keys.expiry)
        UserDefaults.standard.removeObject(forKey: Keys.email)
        email = nil
        isConnected = false
        GmailStyleStore.clear()
        GmailInbox.shared.clear()
    }

    // MARK: Access token

    /// A valid access token, refreshed when it expires within a minute. Concurrent callers share one refresh.
    func accessToken() async throws -> String {
        let access = Keychain.get(Keys.access)
        let expiry = Double(Keychain.get(Keys.expiry)) ?? 0
        if !access.isEmpty, Date().timeIntervalSince1970 < expiry - 60 { return access }
        if let refreshTask { return try await refreshTask.value }
        let task = Task<String, Error> { @MainActor in
            defer { self.refreshTask = nil }
            return try await self.refresh()
        }
        refreshTask = task
        return try await task.value
    }

    /// Forces a refresh (after a 401).
    func invalidateAccessToken() { Keychain.set("", for: Keys.expiry) }

    private func refresh() async throws -> String {
        let refresh = Keychain.get(Keys.refresh)
        let id = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !refresh.isEmpty else { isConnected = false; throw GmailError.notConnected }
        guard !id.isEmpty else { throw GmailError.noClientId }
        do {
            let token = try await Self.tokenRequest([("client_id", id), ("refresh_token", refresh), ("grant_type", "refresh_token")])
            store(token)
            return token.accessToken
        } catch GmailError.google(let m) where m.contains("invalid_grant") {
            // Revoked or expired (test-mode grants last 7 days): connect again.
            Keychain.set("", for: Keys.refresh)
            isConnected = false
            throw GmailError.google("Gmail access expired or was removed. Connect Gmail again in Settings.")
        }
    }

    private func store(_ t: TokenResponse) {
        Keychain.set(t.accessToken, for: Keys.access)
        Keychain.set(String(Int(Date().timeIntervalSince1970) + (t.expiresIn ?? 3600)), for: Keys.expiry)
    }

    struct TokenResponse: Decodable {
        let accessToken: String
        let expiresIn: Int?
        let refreshToken: String?
        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token", expiresIn = "expires_in", refreshToken = "refresh_token"
        }
    }

    nonisolated static func tokenRequest(_ fields: [(String, String)]) async throws -> TokenResponse {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = GmailCoding.formBody(fields)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            struct Err: Decodable { let error: String?; let error_description: String? }
            let e = try? JSONDecoder().decode(Err.self, from: data)
            throw GmailError.google("Google sign-in failed: \(e?.error ?? "\(code)")\(e?.error_description.map { " (\($0))" } ?? "")")
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    private static func keyWindow() -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
    }
}

/// Hands the sign-in sheet the window it was captured from (on the main actor, before the session starts).
final class GmailAuthPresenter: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let anchor: ASPresentationAnchor
    init(anchor: ASPresentationAnchor) { self.anchor = anchor }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor }
}
