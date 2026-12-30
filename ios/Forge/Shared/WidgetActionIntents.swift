import AppIntents
import Foundation
import WidgetKit

// Intents behind the interactive widgets, Controls and Shortcuts. Both the app and the widget extension
// compile this file. They're LiveActivityIntents, so iOS normally runs perform() in the app's process;
// if it ever runs in the extension (e.g. from a Control), the action still lands in the shared queue
// and the app sends it on its next launch or foreground. Nothing here makes up a number.

/// Queues `action`, refreshes the widgets, and in the app sends it to Supabase straight away.
enum WidgetActionDispatch {
    static func run(_ action: WidgetAction) async {
        PendingActions.enqueue(action)
        WidgetCenter.shared.reloadAllTimelines()
        #if !WIDGET
        await WidgetActionSync.shared.drain()
        #endif
    }

    /// A fresh id for actions that aren't tied to one rendered widget (Shortcuts, Controls).
    static func newId(_ prefix: String) -> String { "\(prefix):\(UUID().uuidString.lowercased())" }
}

/// Check off a to-do from the Tasks widget.
struct CompleteTaskIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Complete to-do"
    static let isDiscoverable = false

    @Parameter(title: "Item") var itemId: String
    /// Ties the tap to the widget rendering it came from, so a double tap counts once.
    @Parameter(title: "Action") var actionId: String

    init() {}
    init(itemId: String, actionId: String) { self.itemId = itemId; self.actionId = actionId }

    func perform() async throws -> some IntentResult {
        await WidgetActionDispatch.run(WidgetAction(id: actionId, kind: .completeTask, target: itemId, createdAt: Date()))
        return .result()
    }
}

/// Mark a reminder done from the Tasks widget (a repeating one moves to its next date).
struct CompleteReminderIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Complete reminder"
    static let isDiscoverable = false

    @Parameter(title: "Reminder") var reminderId: String
    @Parameter(title: "Action") var actionId: String

    init() {}
    init(reminderId: String, actionId: String) { self.reminderId = reminderId; self.actionId = actionId }

    func perform() async throws -> some IntentResult {
        await WidgetActionDispatch.run(WidgetAction(id: actionId, kind: .completeReminder, target: reminderId, createdAt: Date()))
        return .result()
    }
}

/// Snooze a reminder from the Tasks widget: 1 hour, or 9 AM tomorrow when `minutes` is 0.
struct SnoozeReminderIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Snooze reminder"
    static let isDiscoverable = false

    @Parameter(title: "Reminder") var reminderId: String
    @Parameter(title: "Minutes", default: 60) var minutes: Int
    @Parameter(title: "Action") var actionId: String

    init() {}
    init(reminderId: String, minutes: Int, actionId: String) { self.reminderId = reminderId; self.minutes = minutes; self.actionId = actionId }

    static func until(minutes: Int, now: Date = Date(), calendar: Calendar = .current) -> Date {
        if minutes > 0 { return now.addingTimeInterval(Double(minutes) * 60) }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    func perform() async throws -> some IntentResult {
        await WidgetActionDispatch.run(WidgetAction(id: actionId, kind: .snoozeReminder, target: reminderId,
                                                    until: Self.until(minutes: minutes), createdAt: Date()))
        return .result()
    }
}

/// Check off a habit (queued, works offline). The older `LogHabitIntent` stays for existing widgets.
struct CompleteHabitIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Complete habit"
    static let isDiscoverable = false

    @Parameter(title: "Habit") var habitId: String
    @Parameter(title: "Action") var actionId: String

    init() {}
    init(habitId: String, actionId: String) { self.habitId = habitId; self.actionId = actionId }

    func perform() async throws -> some IntentResult {
        await WidgetActionDispatch.run(WidgetAction(id: actionId, kind: .logHabit, target: habitId, createdAt: Date()))
        return .result()
    }
}

/// Add water (Nutrition widget, Lock Screen, Control, Siri). Amount is stored in ml.
struct AddWaterIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log water"
    static let description = IntentDescription("Adds water to today's total in Forge.")

    @Parameter(title: "Amount (ml)", default: 250)
    var amountMl: Int
    /// Set by widget buttons; empty from Siri / Shortcuts / Controls (each run is a new glass).
    @Parameter(title: "Action", default: "")
    var actionId: String

    init() {}
    init(amountMl: Int, actionId: String = "") { self.amountMl = amountMl; self.actionId = actionId }

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$amountMl) ml of water") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard (1...3000).contains(amountMl) else { return .result(dialog: IntentDialog(stringLiteral: "Pick an amount from 1 to 3000 ml.")) }
        let id = actionId.isEmpty ? WidgetActionDispatch.newId("water") : actionId
        await WidgetActionDispatch.run(WidgetAction(id: id, kind: .addWater, amount: Double(amountMl), createdAt: Date()))
        return .result(dialog: IntentDialog(stringLiteral: "Logged \(amountMl) ml of water."))
    }
}

/// Log an expense by voice or Shortcut. Lands in the Money area like "spent 12 on lunch".
struct LogExpenseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log expense"
    static let description = IntentDescription("Records an expense in Forge's Money area.")

    @Parameter(title: "Amount", requestValueDialog: "How much was it?")
    var amount: Double
    @Parameter(title: "Category", default: "other", requestValueDialog: "What category?")
    var category: String
    @Parameter(title: "Note")
    var note: String?

    init() {}

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$amount) for \(\.$category)") { \.$note } }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard amount.isFinite, amount > 0 else { return .result(dialog: IntentDialog(stringLiteral: "The amount has to be more than zero.")) }
        let cat = category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let n = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        await WidgetActionDispatch.run(WidgetAction(id: WidgetActionDispatch.newId("expense"), kind: .logExpense, amount: amount,
                                                    category: cat.isEmpty ? "other" : cat, note: (n?.isEmpty ?? true) ? nil : n, createdAt: Date()))
        // The snapshot already counts this expense (optimistic), so "left" includes it.
        let said = ExpenseSiriText.logged(amount: amount, category: cat.isEmpty ? "other" : cat, money: WidgetSnapshot.load()?.money, at: Date())
        return .result(dialog: IntentDialog(stringLiteral: said))
    }
}

/// Opens Forge at a screen (`forge://<path>`). Used by Controls and Shortcuts for things that need typing.
struct OpenForgeScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Forge screen"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    /// capture, quickadd, expense, nutrition, lawnbros, pay, reminders, gym
    @Parameter(title: "Screen") var screen: String

    init() {}
    init(screen: String) { self.screen = screen }

    func perform() async throws -> some IntentResult {
        #if !WIDGET
        if let url = URL(string: "forge://\(screen)") { await WidgetDeepLinks.request(url) }
        #endif
        return .result()
    }
}

/// Stops the Lawn Bros job timer from its Live Activity.
struct StopLawnJobTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop job timer"
    static let isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET
        await LawnJobTimer.shared.stop()
        #endif
        return .result()
    }
}
