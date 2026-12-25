import Foundation
import CryptoKit

/// Pure helpers for Gmail: base64url, PKCE, the OAuth redirect for an iOS client id, and the RFC 2822 message
/// Gmail's API takes as `raw`. No network, no state, so all of it is unit tested.
enum GmailCoding {

    // MARK: base64url (RFC 4648 §5, no padding)

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64url(_ text: String) -> String { base64url(Data(text.utf8)) }

    /// Decodes base64url with or without padding (Gmail bodies come unpadded; some have padding).
    static func base64urlDecode(_ s: String) -> Data? {
        var b = s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        b = b.replacingOccurrences(of: "=", with: "")
        let rem = b.count % 4
        if rem == 1 { return nil }
        if rem > 0 { b += String(repeating: "=", count: 4 - rem) }
        return Data(base64Encoded: b)
    }

    // MARK: PKCE (RFC 7636)

    /// 43-128 characters from the unreserved set. 64 random bytes → 86 characters.
    static func makeVerifier(byteCount: Int = 64) -> String {
        var g = SystemRandomNumberGenerator()
        let bytes = (0..<max(32, min(96, byteCount))).map { _ in UInt8.random(in: 0...255, using: &g) }
        return base64url(Data(bytes))
    }

    /// S256: base64url(SHA256(ASCII(verifier))).
    static func challenge(for verifier: String) -> String {
        base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func isValidVerifier(_ v: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return (43...128).contains(v.count) && v.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    // MARK: OAuth client id

    /// "1234-abc.apps.googleusercontent.com" → "com.googleusercontent.apps.1234-abc". Nil if it isn't an iOS-style id.
    static func reversedClientId(_ clientId: String) -> String? {
        let id = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = ".apps.googleusercontent.com"
        guard id.lowercased().hasSuffix(suffix) else { return nil }
        let head = String(id.dropLast(suffix.count))
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        guard !head.isEmpty, head.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return "com.googleusercontent.apps." + head
    }

    static func redirectURI(clientId: String) -> String? {
        reversedClientId(clientId).map { $0 + ":/oauthredirect" }
    }

    static let scopes = [
        "https://www.googleapis.com/auth/gmail.readonly",
        "https://www.googleapis.com/auth/gmail.compose",
        "https://www.googleapis.com/auth/gmail.send",
    ]

    static func authorizationURL(clientId: String, challenge: String, state: String) -> URL? {
        guard let redirect = redirectURI(clientId: clientId) else { return nil }
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")
        c?.queryItems = [
            URLQueryItem(name: "client_id", value: clientId.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        return c?.url
    }

    /// The `code` from the redirect, after checking `state`. Throws Google's error text when sign-in was refused.
    static func code(fromRedirect url: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ n: String) -> String? { items.first { $0.name == n }?.value }
        if let err = value("error") { throw GmailError.google(err == "access_denied" ? "Google sign-in was cancelled." : "Google said: \(err)") }
        guard value("state") == expectedState else { throw GmailError.google("Sign-in didn't match. Try again.") }
        guard let code = value("code"), !code.isEmpty else { throw GmailError.google("Google didn't return a sign-in code.") }
        return code
    }

    /// application/x-www-form-urlencoded body.
    static func formBody(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let s = fields.map { k, v in
            "\(k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&")
        return Data(s.utf8)
    }

    // MARK: RFC 2822 message

    struct Outgoing: Equatable {
        var to: [String]
        var cc: [String] = []
        var subject: String
        var body: String
        /// The Message-ID header of the message being answered ("<abc@mail.gmail.com>").
        var inReplyTo: String? = nil
        /// The References header of the message being answered (its own chain).
        var references: String? = nil
    }

    /// Header values on one line: CR and LF would start a new header (header injection).
    static func headerSafe(_ s: String) -> String {
        s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// RFC 2047: ASCII stays as it is; anything else becomes `=?UTF-8?B?...?=` words, each at most 75 characters,
    /// split on character boundaries and folded with CRLF + space.
    static func encodeHeaderWord(_ s: String) -> String {
        let clean = headerSafe(s)
        if clean.unicodeScalars.allSatisfy({ $0.isASCII }) { return clean }
        var words: [String] = []
        var chunk = ""
        for ch in clean {
            if (chunk + String(ch)).utf8.count > 45, !chunk.isEmpty {
                words.append(chunk)
                chunk = ""
            }
            chunk.append(ch)
        }
        if !chunk.isEmpty { words.append(chunk) }
        return words.map { "=?UTF-8?B?\(Data($0.utf8).base64EncodedString())?=" }.joined(separator: "\r\n ")
    }

    /// Decodes RFC 2047 words (B and Q) in a header Gmail returned; other text is kept.
    static func decodeHeaderWords(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        let pattern = "=\\?([^?]+)\\?([bBqQ])\\?([^?]*)\\?="
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        var lastWasWord = false
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let between = ns.substring(with: NSRange(location: last, length: m.range.location - last))
            // Whitespace between two encoded words is dropped (RFC 2047 §6.2).
            if !(lastWasWord && between.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) { out += between }
            let mode = ns.substring(with: m.range(at: 2)).uppercased()
            let text = ns.substring(with: m.range(at: 3))
            var decoded: String?
            if mode == "B" {
                decoded = Data(base64Encoded: text).map { String(decoding: $0, as: UTF8.self) }
            } else {
                var bytes: [UInt8] = []
                var it = Array(text.utf8)[...]
                while let c = it.popFirst() {
                    if c == UInt8(ascii: "_") { bytes.append(0x20) }
                    else if c == UInt8(ascii: "="), it.count >= 2, let v = UInt8(String(decoding: it.prefix(2), as: UTF8.self), radix: 16) {
                        bytes.append(v); it = it.dropFirst(2)
                    } else { bytes.append(c) }
                }
                decoded = String(decoding: bytes, as: UTF8.self)
            }
            out += decoded ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
            lastWasWord = true
        }
        out += ns.substring(from: last)
        return out
    }

    /// "Re: " unless it already starts with Re:/RE:/re:.
    static func replySubject(_ original: String) -> String {
        let t = original.trimmingCharacters(in: .whitespaces)
        if t.lowercased().hasPrefix("re:") { return t }
        return t.isEmpty ? "Re:" : "Re: " + t
    }

    /// References for a reply: the original's References followed by its Message-ID (no duplicate).
    static func replyReferences(original references: String?, messageId: String) -> String {
        // isWhitespace also covers "\r\n", which Swift treats as ONE Character (so == "\r" never matches it).
        let prior = (references ?? "").split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let chain = prior.contains(messageId) ? prior : prior + [messageId]
        return chain.joined(separator: " ")
    }

    /// The whole message, CRLF line endings, UTF-8 body in base64 (76-character lines). From is left out:
    /// Gmail fills in the signed-in address.
    static func rfc2822(_ m: Outgoing, date: Date = Date()) -> String {
        var lines: [String] = []
        let to = m.to.map(headerSafe).filter { !$0.isEmpty }
        let cc = m.cc.map(headerSafe).filter { !$0.isEmpty }
        if !to.isEmpty { lines.append("To: " + to.joined(separator: ", ")) }
        if !cc.isEmpty { lines.append("Cc: " + cc.joined(separator: ", ")) }
        lines.append("Subject: " + encodeHeaderWord(m.subject))
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        lines.append("Date: " + df.string(from: date))
        if let r = m.inReplyTo.map(headerSafe), !r.isEmpty {
            lines.append("In-Reply-To: " + r)
            lines.append("References: " + headerSafe(replyReferences(original: m.references, messageId: r)))
        }
        lines.append("MIME-Version: 1.0")
        lines.append("Content-Type: text/plain; charset=\"UTF-8\"")
        lines.append("Content-Transfer-Encoding: base64")
        let normalized = m.body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        let b64 = Data(normalized.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        return lines.joined(separator: "\r\n") + "\r\n\r\n" + b64 + "\r\n"
    }

    /// Basic address check for a To/Cc entry ("a@b.co" or "Name <a@b.co>").
    static func isAddress(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        let addr: Substring
        if let lt = t.lastIndex(of: "<"), t.hasSuffix(">") { addr = t[t.index(after: lt)..<t.index(before: t.endIndex)] } else { addr = Substring(t) }
        let parts = addr.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !addr.contains(" ")
    }
}

enum GmailError: LocalizedError, Equatable {
    case notConnected
    case noClientId
    case badClientId
    case cancelled
    case google(String)
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .notConnected: return "Connect Gmail in Settings → Assistant → Gmail first."
        case .noClientId: return "Paste your Google OAuth client ID in Settings → Assistant → Gmail first."
        case .badClientId: return "That client ID doesn't look like an iOS client ID (it ends in .apps.googleusercontent.com)."
        case .cancelled: return "Sign-in was cancelled."
        case .google(let m): return m
        case .http(let code):
            if code == 401 { return "Gmail sign-in expired. Connect Gmail again in Settings." }
            if code == 403 { return "Gmail refused that. Check the Gmail API is on and the scopes are allowed." }
            if code == 404 { return "Gmail couldn't find that message or draft." }
            if code == 429 { return "Gmail is rate limiting. Try again in a minute." }
            return "Gmail request failed (\(code))."
        }
    }
}
