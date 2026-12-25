import Foundation
import UIKit
import WidgetKit

/// Sends queued widget / Control / Shortcut actions (`PendingActions`) to Supabase, oldest first.
/// Runs right after a tap (in the app's process), on launch (first snapshot write) and on every foreground.
/// Each write is idempotent, so an action sent twice (lost reply, retry) changes nothing the second time:
/// - to-dos: set done (a state, not a toggle);
/// - reminders: skipped if the row was changed after the tap (our earlier attempt, or an edit since);
/// - habits: `ai_log_habit` for the tap's day (one log per habit per day);
/// - water and expenses: upserted metrics keyed by the action id (`source` = widget, `external_id` = id).
@MainActor
final class WidgetActionSync {
    static let shared = WidgetActionSync()

    private var observer: NSObjectProtocol?
    private var draining = false

    /// Starts the foreground hook once and sends anything queued while the app was closed.
    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await WidgetActionSync.shared.drain() }
        }
        Task { await drain() }
    }

    enum Outcome { case done, gone, retry }

    func drain() async {
        guard !draining else { return }
        draining = true
        defer { draining = false }
        let queued = PendingActions.load().drainOrder()
        guard !queued.isEmpty, let client = CloudSync().supabase else { return }
        var changed = false
        for action in queued {
            let outcome = await apply(action, client: client)
            switch outcome {
            case .done: PendingActions.mutate { $0.markApplied(action.id) }; changed = true
            case .gone: PendingActions.mutate { $0.drop(action.id) }
            case .retry: PendingActions.mutate { $0.markFailed(action.id) }
            }
            if outcome == .retry { break }   // offline: keep the rest in order for next time
        }
        if changed {
            IntentEvents.post(.dashboardChanged)   // the running app reloads and rewrites the snapshot
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // MARK: One action

    private func apply(_ a: WidgetAction, client: SupabaseClient) async -> Outcome {
        let repo = LifeRepository(client: client)
        do {
            switch a.kind {
            case .completeTask:
                guard let id = a.target.flatMap(UUID.init(uuidString:)) else { return .gone }
                try await repo.setItemDone(id, done: true, now: a.createdAt)
            case .completeReminder, .snoozeReminder:
                guard let id = a.target.flatMap(UUID.init(uuidString:)) else { return .gone }
                let rows: [Reminder] = try await repo.get("reminders", ["select": "*", "id": "eq.\(id.uuidString.lowercased())"])
                guard let r = rows.first, r.syncStatus != "pending_delete" else { return .gone }
                // Changed after the tap (our own earlier attempt, or an edit since): leave it.
                if let modified = r.sourceModifiedAt, modified >= a.createdAt { return .done }
                var fields: Row
                if a.kind == .snoozeReminder {
                    guard let until = a.until else { return .gone }
                    ReminderRepeat.rememberBeforeSnooze(r)
                    fields = ["remind_at": .of(until), "completed_at": .null]
                } else if r.isDone {
                    return .done
                } else if let rule = SimpleRRule(r.repeatRule), let at = r.remindAt {
                    fields = ["remind_at": .of(ReminderRepeat.nextAfterDone(r, rule: rule, at: at)), "completed_at": .null]
                    ReminderRepeat.didComplete(r)
                } else {
                    fields = ["completed_at": .of(a.createdAt)]
                }
                // Same marking as LifeStore.updateReminder, so the on-device sync pushes it to Apple Reminders.
                fields["sync_status"] = .string("pending_push")
                fields["source_modified_at"] = .of(Date())
                try await repo.patch("reminders", id: id, fields)
            case .logHabit:
                guard let id = a.target.flatMap(UUID.init(uuidString:)) else { return .gone }
                let _: JSONValue = try await repo.rpc("ai_log_habit", ["p_item_id": .of(id), "p_date": .string(LifeCoding.dayString(a.createdAt))])
            case .addWater:
                guard let ml = a.amount, ml > 0, ml.isFinite else { return .gone }
                guard let area = try await nutritionAreaId(repo) else { return .retry }
                try await CloudRepository(client: client).upsertMetrics([[
                    "area_id": .of(area), "name": .string("water_ml"), "value": .number(ml), "unit": .string("ml"),
                    "recorded_at": .of(a.createdAt), "data": .emptyObject, "source": .string("widget"), "external_id": .string(a.id),
                ]])
            case .logExpense:
                guard let amount = a.amount, amount > 0, amount.isFinite else { return .gone }
                let areaId: UUID = try await repo.rpc("ai_finance_area")
                let areas = try await repo.areas()
                let currency = areas.first { $0.id == areaId }?.config["currency"]?.string ?? "USD"
                var data: [String: JSONValue] = ["category": .string(a.category ?? "other")]
                if let note = a.note { data["note"] = .string(note) }
                try await CloudRepository(client: client).upsertMetrics([[
                    "area_id": .of(areaId), "name": .string("expense"), "value": .number(amount), "unit": .string(currency.uppercased()),
                    "recorded_at": .of(a.createdAt), "data": .object(data), "source": .string("widget"), "external_id": .string(a.id),
                ]])
            }
            return .done
        } catch APIError.http(let code, _) where (400..<500).contains(code) && code != 401 && code != 408 && code != 429 {
            return .gone   // the server refused it for good (bad id, constraint): don't retry forever
        } catch {
            return .retry
        }
    }

    /// The Nutrition area (same choice as the Nutrition page), created with its default goals if missing.
    private func nutritionAreaId(_ repo: LifeRepository) async throws -> UUID? {
        let areas = try await repo.areas()
        if let a = areas.first(where: { $0.config["targets"] != nil })
            ?? areas.first(where: { $0.name.caseInsensitiveCompare("Nutrition") == .orderedSame }) { return a.id }
        let a = try await repo.createArea(name: "Nutrition", kind: "custom", icon: "drop", color: "#4FB3D9", sortOrder: areas.count)
        let targets = JSONValue.object(Dictionary(uniqueKeysWithValues: Nutrition.defaults.map { ($0.0, JSONValue.number($0.3)) }))
        try await repo.updateArea(a.id, ["config": a.config.setting("targets", targets).setting("supplements", .array([]))])
        return a.id
    }
}
