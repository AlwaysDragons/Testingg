import Foundation

/// Pure checks for the sign-in fields (tested in CloudSignInTests).
enum SignInInput {
    /// Something like name@host.tld, ignoring spaces around it.
    static func looksLikeEmail(_ raw: String) -> Bool {
        let e = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let at = e.firstIndex(of: "@"), e.filter({ $0 == "@" }).count == 1, !e.contains(" ") else { return false }
        let domain = e[e.index(after: at)...]
        return at > e.startIndex && domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".")
    }

    /// Only the digits of a typed or pasted code ("123 456", "123-456" → "123456").
    static func code(_ raw: String) -> String { String(raw.filter { $0.isASCII && $0.isNumber }) }
}
