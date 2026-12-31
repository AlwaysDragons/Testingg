import Foundation

/// Asks the server for estimates of what you ate (ai-agent mode `food_estimate`: label values, USDA, Open Food
/// Facts, then a flagged model guess). Nothing is saved there; the app logs after you review.
enum FoodEstimator {
    struct Result: Equatable, Sendable {
        var items: [FoodEstimateItem]
        var questions: [String]
        var meal: MealSlot?
    }

    enum Failure: Error, Equatable { case notSignedIn, empty }

    @MainActor
    static func estimate(_ text: String, supabase: SupabaseClient?, claudeKey: String, model: String) async throws -> Result {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw Failure.empty }
        guard let supabase else { throw Failure.notSignedIn }
        do {
            let reply = try await AgentClient(supabase: supabase).task("food_estimate", params: ["text": .string(String(t.prefix(1000)))], as: JSONValue.self)
            let p = FoodEstimateItem.parse(reply.result)
            return Result(items: p.items, questions: p.questions, meal: p.meal)
        } catch APIError.http(let code, let body) where code == 400 && body.contains("unknown_mode") {
            // The server function hasn't been updated yet: with your own key, a plain model estimate (flagged low).
            let key = claudeKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { throw APIError.http(code, body) }
            return try await direct(t, apiKey: key, model: model)
        }
    }

    /// Last resort before the server update: the Messages API with the user's key. Every value is "AI estimate", low.
    static func direct(_ text: String, apiKey: String, model: String) async throws -> Result {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": model, "max_tokens": 700,
            "system": "You estimate nutrition from US label and USDA values for foods a person ate. Reply with ONE JSON object only.",
            "messages": [["role": "user", "content": """
            Foods eaten: \(text)
            Reply {"items":[{"name":"food","serving":"amount assumed","calories":0,"protein_g":0,"carbs_g":0,"fat_g":0}]} with one item per food, values for the amount eaten. No prose.
            """]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw APIError.http(code, String(decoding: data, as: UTF8.self)) }
        struct R: Decodable { struct B: Decodable { let text: String? }; let content: [B] }
        let reply = try JSONDecoder().decode(R.self, from: data).content.compactMap(\.text).joined()
        guard let json = FoodPhotoEstimate.jsonObject(in: reply), let d = json.data(using: .utf8),
              let v = try? JSONDecoder().decode(JSONValue.self, from: d) else { throw APIError.badResponse }
        let items = v["items"]?.array.compactMap { j -> FoodEstimateItem? in
            var o = j.object
            o["source"] = .string("ai_estimate")
            o["source_name"] = .string("AI estimate")
            o["confidence"] = .string("low")
            o["per_serving"] = j
            return FoodEstimateItem.from(.object(o))
        } ?? []
        return Result(items: items, questions: [], meal: nil)
    }

    @MainActor
    static func friendly(_ error: Error) -> String {
        if let f = error as? Failure {
            return f == .notSignedIn ? "Sign in (Settings → Cloud sync) to estimate and log food." : "Type or say what you ate."
        }
        if case APIError.http(let code, let body) = error, code == 400, body.contains("unknown_mode") {
            return "The assistant server needs its latest update to estimate food. Add your Claude key in Settings → API keys to use it now."
        }
        return ChatStore.friendly(error)
    }
}

extension LifeStore {
    /// Logs reviewed foods: per food its meal log (with its id), then its calories / protein metrics linked by
    /// meal_id. All or nothing per food: if a metric fails, that food's log is removed, so a retry can't count it
    /// twice. Foods in `skip` (already written by an earlier try) are left alone. Returns the ids written.
    func logFoods(_ plans: [FoodLogWrite.Plan], in area: Area, at date: Date = Date(), skip: Set<UUID> = []) async -> (written: [UUID], ok: Bool) {
        var written: [UUID] = []
        var ok = true
        for p in plans where !skip.contains(p.logId) {
            let done = await perform { repo in
                let _: LogEntry = try await repo.insert("logs", [
                    "id": .of(p.logId), "area_id": .of(area.id), "note": .string(p.note), "data": p.data, "logged_at": .of(date),
                ])
                do {
                    for m in p.metrics {
                        try await repo.addMetric(areaId: area.id, name: m.name, value: m.value, unit: m.unit, data: p.metricData, at: date)
                    }
                } catch {
                    try? await repo.delete("metrics", matching: ["data->>meal_id": "eq.\(p.logId.uuidString.lowercased())"])
                    try? await repo.deleteLog(p.logId)
                    throw error
                }
            }
            if done { written.append(p.logId) } else { ok = false; break }
        }
        await reload(["logs", "metrics"])
        if ok { lastError = nil }
        return (written, ok)
    }

    /// Removes one logged food and the metrics that hold its numbers (after the user confirmed, or Undo of a tap).
    func deleteFoodEntry(logId: UUID, metricIds: [UUID]) async -> Bool {
        let ok = await perform { repo in
            for id in metricIds { try await repo.delete("metrics", id: id) }
            // Metrics linked by meal_id that the view didn't know yet (realtime lag).
            try? await repo.delete("metrics", matching: ["data->>meal_id": "eq.\(logId.uuidString.lowercased())"])
            try await repo.deleteLog(logId)
        }
        await reload(["logs", "metrics"])
        return ok
    }

    /// Saves an edit: the log's note and data, then the metric changes (update / add / remove).
    func updateFoodEntry(_ entry: FoodDayEntry, in area: Area, note: String, data: JSONValue, changes: [FoodEntryEdit.MetricChange]) async -> Bool {
        let link = FoodLogWrite.metricData(entry.id, estimated: data["estimated"]?.bool ?? false)
        let ok = await perform { repo in
            try await repo.patch("logs", id: entry.id, ["note": .string(note), "data": data])
            for c in changes {
                switch c {
                case .update(let id, let v): try await repo.patch("metrics", id: id, ["value": .number(v)])
                case .insert(let name, let v, let unit):
                    try await repo.addMetric(areaId: area.id, name: name, value: v, unit: unit, data: link, at: entry.log.loggedAt)
                case .delete(let id): try await repo.delete("metrics", id: id)
                }
            }
        }
        await reload(["logs", "metrics"])
        return ok
    }
}

extension LifeRepository {
    /// DELETE with PostgREST filters (e.g. every metric linked to one meal log). RLS still limits it to the user's rows.
    func delete(_ table: String, matching filters: [String: String]) async throws {
        guard !filters.isEmpty else { return }
        _ = try await client.rest("DELETE", table, query: filters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }, prefer: "return=minimal")
    }
}
