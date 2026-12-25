import Foundation

/// Writes to Hevy (API v1) for confirmed chat proposals: rename or edit a workout, log one, save a routine.
/// Uses the same Keychain key as the existing Hevy sync (`HevyClient`), sent only in the `api-key` header to
/// api.hevyapp.com and never logged. Hevy's PUT replaces the whole workout, so an edit always starts from the
/// workout as Hevy has it now and sends every exercise and set back.
struct HevyWriter {
    let apiKey: String
    var session: URLSession = .shared

    static let base = URL(string: "https://api.hevyapp.com/v1/")!

    enum WriteError: LocalizedError, Equatable {
        case missingKey
        case notFound(String)
        case unknownExercise(String)
        case http(Int, String)
        case badResponse
        /// Hevy's copy came back without readable exercises or sets: nothing is sent, so a PUT can't drop them.
        case incomplete(String)

        var errorDescription: String? {
            switch self {
            case .missingKey: return "Add your Hevy API key in Settings first."
            case .notFound(let what): return "Couldn't find \(what) in Hevy."
            case .unknownExercise(let title): return "Couldn't find the exercise \"\(title)\" in your Hevy library."
            case .http(let code, let message):
                if code == 401 || code == 403 { return "Hevy didn't accept the API key. Check it in Settings." }
                if code == 404 { return "Hevy couldn't find that. It may have been deleted." }
                if code == 429 { return "Hevy is busy. Try again in a minute." }
                return message.isEmpty ? "Hevy returned an error (\(code))." : "Hevy: \(message)"
            case .badResponse: return "Hevy sent an unexpected response."
            case .incomplete(let what): return "Hevy sent \(what) without all its exercises, so nothing was changed."
            }
        }
    }

    // MARK: Requests

    /// Every Hevy call: JSON in and out, key in the `api-key` header.
    static func request(_ method: String, _ path: String, apiKey: String, query: [String: String] = [:], body: Data? = nil) -> URLRequest {
        var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.setValue(apiKey, forHTTPHeaderField: "api-key")
        req.setValue("application/json", forHTTPHeaderField: "accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "content-type")
        }
        req.timeoutInterval = 30
        return req
    }

    private func send(_ method: String, _ path: String, query: [String: String] = [:], body: [String: Any]? = nil) async throws -> Any {
        guard !apiKey.isEmpty else { throw WriteError.missingKey }
        let data = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        let (out, resp) = try await session.data(for: Self.request(method, path, apiKey: apiKey, query: query, body: data))
        guard let http = resp as? HTTPURLResponse else { throw WriteError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw WriteError.http(http.statusCode, Self.redacting(apiKey, in: Self.errorText(out)))
        }
        if out.isEmpty { return [String: Any]() }
        return (try? JSONSerialization.jsonObject(with: out)) ?? [String: Any]()
    }

    /// Hevy's `{"error": "..."}` message, short; never the request (which holds nothing secret anyway).
    static func errorText(_ data: Data) -> String {
        if let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let e = o["error"] as? String { return String(e.prefix(200)) }
        return String(String(decoding: data, as: UTF8.self).prefix(200))
    }

    /// The key never shows in error text, even if a response echoes it back.
    static func redacting(_ key: String, in text: String) -> String {
        key.count >= 8 ? text.replacingOccurrences(of: key, with: "•••") : text
    }

    // MARK: Reading

    func workout(id: String) async throws -> [String: Any] {
        let json = try await send("GET", "workouts/\(id)")
        guard let w = Self.unwrap(json, key: "workout") else { throw WriteError.notFound("that workout") }
        return w
    }

    /// The newest workout by start time ("last").
    func latestWorkout() async throws -> [String: Any] {
        let page = try await send("GET", "workouts", query: ["page": "1", "pageSize": "5"])
        let list = ((page as? [String: Any])?["workouts"] as? [[String: Any]]) ?? []
        guard let newest = Self.newest(list) else { throw WriteError.notFound("a workout") }
        return newest
    }

    /// A routine by id, or else by exact title (case-insensitive) across your routines.
    func routine(_ ref: String) async throws -> [String: Any] {
        if Self.looksLikeId(ref), let json = try? await send("GET", "routines/\(ref)"), let r = Self.unwrap(json, key: "routine") { return r }
        for page in 1...20 {
            let json = try await send("GET", "routines", query: ["page": "\(page)", "pageSize": "10"])
            let p = json as? [String: Any]
            let list = (p?["routines"] as? [[String: Any]]) ?? []
            if let match = list.first(where: { ($0["title"] as? String)?.caseInsensitiveCompare(ref.trimmingCharacters(in: .whitespaces)) == .orderedSame }) {
                return match
            }
            let count = p?["page_count"] as? Int ?? page
            if list.isEmpty || page >= count { break }
        }
        throw WriteError.notFound("the routine \"\(ref)\"")
    }

    // MARK: Writing

    func updateWorkout(id: String, body: [String: Any]) async throws {
        _ = try await send("PUT", "workouts/\(id)", body: body)
    }

    /// Returns the new workout's id when Hevy sends it back.
    func createWorkout(body: [String: Any]) async throws -> String? {
        let json = try await send("POST", "workouts", body: body)
        return Self.unwrap(json, key: "workout")?["id"] as? String
    }

    func createRoutine(body: [String: Any]) async throws -> String? {
        let json = try await send("POST", "routines", body: body)
        return Self.unwrap(json, key: "routine")?["id"] as? String
    }

    func updateRoutine(id: String, body: [String: Any]) async throws {
        _ = try await send("PUT", "routines/\(id)", body: body)
    }

    // MARK: Building bodies (pure, unit-tested)

    /// Hevy answers `{workout: {...}}`, `{workout: [{...}]}` or the object itself, depending on the endpoint.
    static func unwrap(_ json: Any, key: String) -> [String: Any]? {
        guard let o = json as? [String: Any] else { return (json as? [[String: Any]])?.first }
        if let inner = o[key] as? [String: Any] { return inner }
        if let inner = (o[key] as? [[String: Any]])?.first { return inner }
        return o["id"] != nil ? o : nil
    }

    static func newest(_ workouts: [[String: Any]]) -> [String: Any]? {
        workouts.max { a, b in
            let da = (a["start_time"] as? String).flatMap(LifeCoding.parse) ?? .distantPast
            let db = (b["start_time"] as? String).flatMap(LifeCoding.parse) ?? .distantPast
            return da < db
        }
    }

    static func looksLikeId(_ s: String) -> Bool {
        s.range(of: "^[A-Za-z0-9-]{8,64}$", options: .regularExpression) != nil && s.contains("-")
    }

    private static func value(_ v: Any?) -> Any { v.flatMap { $0 is NSNull ? nil : $0 } ?? NSNull() }

    /// A set as Hevy's write API takes it. Missing values are sent as null; unknown read-only fields (index) are dropped.
    static func setBody(_ s: [String: Any], routine: Bool) -> [String: Any] {
        var out: [String: Any] = [
            "type": (s["type"] as? String) ?? "normal",
            "weight_kg": value(s["weight_kg"]),
            "reps": value(s["reps"]),
            "distance_meters": value(s["distance_meters"]),
            "duration_seconds": value(s["duration_seconds"]),
        ]
        if let m = s["custom_metric"], !(m is NSNull) { out["custom_metric"] = m }
        if routine {
            if let r = s["rep_range"], !(r is NSNull) { out["rep_range"] = r }
        } else {
            out["rpe"] = value(s["rpe"])
        }
        return out
    }

    /// An exercise as Hevy's write API takes it: template id, superset, notes, sets (and rest for routines).
    static func exerciseBody(_ e: [String: Any], routine: Bool) -> [String: Any] {
        var out: [String: Any] = [
            "exercise_template_id": value(e["exercise_template_id"]),
            "superset_id": value(e["superset_id"] ?? e["supersets_id"]),
            "notes": value(e["notes"]),
            "sets": ((e["sets"] as? [[String: Any]]) ?? []).map { setBody($0, routine: routine) },
        ]
        if routine { out["rest_seconds"] = value(e["rest_seconds"]) }
        return out
    }

    /// Every exercise and set from Hevy's copy, ready to send back. Throws (so nothing is sent) when the copy has
    /// no exercises, one that isn't readable, one without a template id, or one whose sets aren't readable:
    /// Hevy's PUT replaces the whole list, so a partial copy would delete the rest.
    static func keptExercises(_ existing: [String: Any], routine: Bool) throws -> [[String: Any]] {
        let what = routine ? "the routine" : "the workout"
        guard let list = existing["exercises"] as? [[String: Any]], !list.isEmpty else { throw WriteError.incomplete(what) }
        return try list.map { e in
            guard let template = e["exercise_template_id"] as? String, !template.isEmpty,
                  e["sets"] is [[String: Any]] else { throw WriteError.incomplete(what) }
            return exerciseBody(e, routine: routine)
        }
    }

    /// The PUT body for a workout: everything from Hevy's copy, with only the changed fields replaced.
    /// `description`: nil leaves it, `.some(nil)` clears it. `exercises` nil keeps every exercise and set unchanged
    /// (and throws if Hevy's copy of them isn't complete).
    static func workoutUpdateBody(existing: [String: Any], title: String? = nil, description: String?? = nil,
                                  startTime: String? = nil, endTime: String? = nil, exercises: [[String: Any]]? = nil) throws -> [String: Any] {
        let current = try exercises ?? keptExercises(existing, routine: false)
        let workout: [String: Any] = [
            "title": title ?? (existing["title"] as? String) ?? "Workout",
            "description": description.map { value($0) } ?? value(existing["description"]),
            "start_time": startTime.map { $0 as Any } ?? value(existing["start_time"]),
            "end_time": endTime.map { $0 as Any } ?? value(existing["end_time"]),
            // Hevy's read API may not return it; a workout you made private stays private only if it does.
            "is_private": (existing["is_private"] as? Bool) ?? false,
            "exercises": current,
        ]
        return ["workout": workout]
    }

    static func workoutCreateBody(title: String, description: String?, startTime: String, endTime: String, isPrivate: Bool,
                                  exercises: [[String: Any]]) -> [String: Any] {
        ["workout": ["title": title, "description": value(description), "start_time": startTime, "end_time": endTime,
                     "is_private": isPrivate, "exercises": exercises] as [String: Any]]
    }

    /// The PUT body for a routine (Hevy doesn't take folder_id on update).
    static func routineUpdateBody(existing: [String: Any], title: String? = nil, notes: String?? = nil, exercises: [[String: Any]]? = nil) throws -> [String: Any] {
        let current = try exercises ?? keptExercises(existing, routine: true)
        return ["routine": [
            "title": title ?? (existing["title"] as? String) ?? "Routine",
            "notes": notes.map { value($0) } ?? value(existing["notes"]),
            "exercises": current,
        ] as [String: Any]]
    }

    static func routineCreateBody(title: String, notes: String?, folderId: Int?, exercises: [[String: Any]]) -> [String: Any] {
        ["routine": ["title": title, "folder_id": value(folderId), "notes": value(notes), "exercises": exercises] as [String: Any]]
    }

    /// Lowercased words only: dashes, parentheses and extra spaces don't stop a match
    /// ("Seated Cable Row – V Grip (Cable) " == "seated cable row - v grip (cable)").
    static func normalizedTitle(_ s: String) -> String {
        let mapped = s.lowercased().map { c -> Character in c.isLetter || c.isNumber ? c : " " }
        return String(mapped).split(separator: " ").joined(separator: " ")
    }

    /// The exercise library entry for a title. `history` adds title → template id pairs from your own workouts
    /// (custom exercises the library list may lack). Order: same words, then the only entry containing all the
    /// words, then a clear best match. Two equally good entries → nil (never guess).
    static func resolveTemplate(title: String, in templates: [HevyExerciseTemplate], history: [String: String] = [:]) -> String? {
        let q = normalizedTitle(title)
        guard !q.isEmpty else { return nil }
        let pairs = templates.map { ($0.id, normalizedTitle($0.title)) } + history.map { ($0.value, normalizedTitle($0.key)) }
        func unique(_ ids: [String]) -> String? { let set = Set(ids); return set.count == 1 ? set.first : nil }
        if let id = unique(pairs.filter { $0.1 == q }.map(\.0)) { return id }
        let words = Set(q.split(separator: " "))
        if let id = unique(pairs.filter { words.isSubset(of: Set($0.1.split(separator: " "))) }.map(\.0)) { return id }
        // Clear best overlap (e.g. "Triceps Pushdown (Cable - Straight Bar)" vs "Triceps Pushdown (Cable)").
        let scored = pairs.map { pair -> (String, Double) in
            let w = Set(pair.1.split(separator: " "))
            let inter = Double(words.intersection(w).count), union = Double(words.union(w).count)
            return (pair.0, union == 0 ? 0 : inter / union)
        }.sorted { $0.1 > $1.1 }
        guard let best = scored.first, best.1 >= 0.6 else { return nil }
        let runnerUp = scored.first { $0.0 != best.0 }?.1 ?? 0
        return best.1 - runnerUp >= 0.15 ? best.0 : nil
    }

    /// Exercises from the assistant's payload, with titles turned into template ids. Throws on a title it can't match.
    static func exercises(from payload: [JSONValue], templates: [HevyExerciseTemplate], history: [String: String] = [:], routine: Bool) throws -> [[String: Any]] {
        try payload.map { e in
            var raw = e.anyValue as? [String: Any] ?? [:]
            if (raw["exercise_template_id"] as? String)?.isEmpty ?? true {
                let title = (raw["title"] as? String) ?? ""
                guard let id = resolveTemplate(title: title, in: templates, history: history) else { throw WriteError.unknownExercise(title) }
                raw["exercise_template_id"] = id
            }
            return exerciseBody(raw, routine: routine)
        }
    }

    /// An ISO 8601 time with any offset → Hevy's UTC form ("2026-12-23T23:00:00Z").
    static func hevyTime(_ s: String?) -> String? {
        guard let s, let d = LifeCoding.parse(s) else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }
}

extension JSONValue {
    /// Plain Foundation value for JSONSerialization (null → NSNull).
    var anyValue: Any {
        switch self {
        case .string(let v): return v
        case .number(let v): return v
        case .int(let v): return v
        case .bool(let v): return v
        case .array(let a): return a.map(\.anyValue)
        case .object(let o): return o.mapValues(\.anyValue)
        case .null: return NSNull()
        }
    }
}
