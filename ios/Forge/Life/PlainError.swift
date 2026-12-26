import Foundation

/// One short, plain sentence for a failed sync or save, instead of a raw error
/// ("Request failed (400): {"code":"PGRST…"}" or "The data couldn't be read because it is missing.").
/// Errors that are already written for people (EventKit, HealthKit, missing keys) pass through.
enum PlainError {
    static func message(_ error: Error) -> String {
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff,
                 .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "You're offline. Try again when you're connected."
            case .timedOut:
                return "That took too long. Try again."
            default:
                return "Couldn't reach the server. Try again."
            }
        }
        if let api = error as? APIError {
            switch api {
            case .missingKey:
                return api.errorDescription ?? "Add the missing key in Settings."
            case .http(let code, _):
                return http(code)
            case .badResponse:
                return "Got an unexpected reply from the server. Try again."
            }
        }
        if error is DecodingError { return "Got an unexpected reply from the server. Pull to refresh." }
        return error.localizedDescription
    }

    /// The sentence for an HTTP status code from Supabase.
    static func http(_ code: Int) -> String {
        switch code {
        case 401: return "Your session expired. Sign in again under Settings → Cloud sync."
        case 403: return "Not allowed. Sign in again under Settings → Cloud sync."
        case 404: return "That wasn't found. It may have been deleted on another device."
        case 409: return "That already exists."
        case 429: return "Too many requests. Wait a minute, then try again."
        case 500...599: return "The server had a problem. Try again in a minute."
        default: return "That didn't go through (\(code)). Try again."
        }
    }
}
