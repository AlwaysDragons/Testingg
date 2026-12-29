import Foundation
import WidgetKit

/// Habit logging that works without the UI (widget buttons, Siri): a log row with `item_id`.
@MainActor
enum HabitActions {
    @discardableResult
    static func log(itemId: String) async -> Bool {
        guard let id = UUID(uuidString: itemId), let client = CloudSync().supabase else { return false }
        // Same rule as the app: one completion per habit per day (ai_log_habit is idempotent).
        let logged: JSONValue? = try? await LifeRepository(client: client).rpc("ai_log_habit", ["p_item_id": .of(id)])
        guard logged != nil else { return false }   // don't tick the widget for a log that failed
        // Reflect it in the widget right away; the app refreshes the full snapshot next time it runs.
        // Only count it once: a second tap (widget, Watch, Siri) on a habit already done today must not lower "left" again.
        // Same optimistic patch as a queued widget tap (also right on a snapshot written yesterday).
        if let snap = WidgetSnapshot.load() {
            let patched = WidgetAction(id: "habit-direct", kind: .logHabit, target: itemId, createdAt: Date()).applied(to: snap)
            if patched != snap, patched.save() { WidgetCenter.shared.reloadAllTimelines() }
        }
        IntentEvents.post(.dashboardChanged)
        return true
    }
}
