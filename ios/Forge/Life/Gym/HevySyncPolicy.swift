import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// How the Hevy read sync copes with a flaky network, and what it says when it can't.
/// Reads only (GETs): a write to Hevy is never retried here (`HevyWriter` and the workout upload
/// have their own exactly-once rules).
enum HevySyncPolicy {
    /// Retries after the first try, so at most 3 requests per page.
    static let maxRetries = 2
    /// Longest wait we honour from a `Retry-After` header; longer than this and we stop and say so.
    static let maxRetryAfter: TimeInterval = 10

    /// Seconds to wait before retry number `attempt` (1-based), or nil when this failure shouldn't be retried.
    /// Retried: 429 and 5xx answers, timeouts and a dropped connection. Not retried: a rejected key,
    /// other 4xx, no internet at all (it won't fix itself in a second), cancellation.
    static func retryDelay(attempt: Int, status: Int? = nil, urlErrorCode: URLError.Code? = nil, retryAfter: String? = nil) -> TimeInterval? {
        guard attempt >= 1, attempt <= maxRetries else { return nil }
        let backoff: TimeInterval = attempt == 1 ? 1 : 3
        if let status {
            if status == 429 {
                if let s = retryAfter.flatMap({ TimeInterval($0.trimmingCharacters(in: .whitespaces)) }), s.isFinite, s >= 0 {
                    return s <= maxRetryAfter ? max(s, backoff) : nil
                }
                return backoff
            }
            return (500...599).contains(status) ? backoff : nil
        }
        if let code = urlErrorCode {
            switch code {
            case .timedOut, .networkConnectionLost, .cannotConnectToHost: return backoff
            default: return nil
            }
        }
        return nil
    }

    /// One plain sentence for a failed sync, always starting with "Hevy" (Settings looks for that prefix).
    /// `cachedWorkouts` > 0 says the screen still shows the last synced workouts.
    static func message(_ error: Error, cachedWorkouts: Int) -> String {
        let keep = cachedWorkouts > 0 ? " Showing workouts from your last sync." : ""
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .cannotFindHost, .dnsLookupFailed:
                return "Hevy: you're offline." + keep
            case .timedOut:
                return "Hevy took too long to answer. Try again in a minute." + keep
            case .cancelled:
                return "Hevy: sync stopped before it finished." + keep
            default:
                return "Hevy: couldn't connect. Try again in a minute." + keep
            }
        }
        if let api = error as? APIError {
            switch api {
            case .missingKey: return "Hevy: add your API key in Settings."
            case .http(let code, _):
                switch code {
                case 401, 403: return "Hevy didn't accept your API key. Check it in Settings (it needs Hevy Pro)."
                case 429: return "Hevy: too many requests. Try again in a minute." + keep
                case 500...599: return "Hevy is having problems right now. Try again later." + keep
                default: return "Hevy: sync failed (\(code)). Try again." + keep
                }
            case .badResponse: return "Hevy sent an unexpected reply. Try again." + keep
            }
        }
        if error is DecodingError { return "Hevy sent data Forge couldn't read. Try again later." + keep }
        if error is CancellationError { return "Hevy: sync stopped before it finished." + keep }
        return "Hevy: " + PlainError.message(error)
    }

    /// "Last synced 3 days ago", only once the last good sync is more than 2 days old; nil otherwise.
    static func staleNote(lastSync: Date?, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let lastSync, now.timeIntervalSince(lastSync) > 2 * 86_400 else { return nil }
        return "Last synced " + Summaries.relative(lastSync, now: now, calendar: calendar)
    }
}

/// Hevy routines for the picker: a short line of what's in each, newest-done first, and search.
/// Works on the raw routine JSON `HevyRoutineList` returns.
enum RoutineCatalog {
    struct Entry: Identifiable, Equatable {
        let id: String
        let index: Int        // position in the fetched list
        let title: String
        let exercises: [String]
        let lastDone: Date?

        /// "Squat, Leg Press, Romanian Deadlift +2", or "No exercises".
        var summary: String {
            guard !exercises.isEmpty else { return "No exercises" }
            let shown = exercises.prefix(3).joined(separator: ", ")
            return exercises.count > 3 ? shown + " +\(exercises.count - 3)" : shown
        }
    }

    static func title(_ r: [String: Any]) -> String {
        let t = ((r["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "Routine" : t
    }

    static func exerciseTitles(_ r: [String: Any]) -> [String] {
        ((r["exercises"] as? [[String: Any]]) ?? []).compactMap { ($0["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Entries in a useful order: routines you did most recently first (a workout started from a routine
    /// keeps its title in Hevy), then the rest in Hevy's order.
    static func entries(_ routines: [[String: Any]], workouts: [HevyWorkout]) -> [Entry] {
        var last: [String: Date] = [:]
        for w in workouts {
            let key = w.title.lowercased()
            if let d = last[key], d >= w.startTime { continue }
            last[key] = w.startTime
        }
        let list = routines.enumerated().map { i, r -> Entry in
            let t = title(r)
            return Entry(id: (r["id"] as? String) ?? "routine-\(i)", index: i, title: t, exercises: exerciseTitles(r), lastDone: last[t.lowercased()])
        }
        return list.sorted { a, b in
            switch (a.lastDone, b.lastDone) {
            case let (x?, y?): return x != y ? x > y : a.index < b.index
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.index < b.index
            }
        }
    }

    /// Matches the routine's title or any of its exercises, ignoring case and accents.
    static func filter(_ entries: [Entry], query: String) -> [Entry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return entries }
        func has(_ s: String) -> Bool { s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return entries.filter { has($0.title) || $0.exercises.contains(where: has) }
    }
}

/// "3 of 5 done" for the habits header, and the VoiceOver sentence for it.
enum HabitDayProgress {
    static func line(done: Int, total: Int) -> String? {
        guard total > 1 else { return nil }
        let d = min(max(0, done), total)
        return d == total ? "All \(total) done" : "\(d) of \(total) done"
    }
}

/// Undo for a quick water tap: only the entry that tap just wrote, and only for a few seconds.
struct WaterUndo: Equatable {
    static let window: TimeInterval = 8
    let metricId: UUID
    let ml: Double
    let at: Date

    func isOpen(now: Date = Date()) -> Bool { now.timeIntervalSince(at) >= 0 && now.timeIntervalSince(at) < Self.window }
}
