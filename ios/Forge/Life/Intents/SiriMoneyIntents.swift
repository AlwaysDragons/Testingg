import AppIntents
import Foundation

// "How's my budget" and "When's my next paycheck": read the snapshot the app writes for widgets.
// No network, no made-up numbers (words in MoneyGlanceText / PaycheckSiriText, tested in MoneyGlanceTests).
// The app already has the 10 App Shortcuts iOS allows, so these are in the Shortcuts app ("Add to Siri").

struct SiriBudgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Budget left"
    static let description = IntentDescription("Hear what you've spent this month and what's left of your budget.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = WidgetSnapshot.load()
        return .result(dialog: IntentDialog(stringLiteral: MoneyGlanceText.siri(s?.money, at: Date())))
    }
}

struct SiriNextPaycheckIntent: AppIntent {
    static let title: LocalizedStringResource = "Next paycheck"
    static let description = IntentDescription("Hear your next YMCA paycheck estimate from your Calendar shifts.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = WidgetSnapshot.load()
        return .result(dialog: IntentDialog(stringLiteral: PaycheckSiriText.next(s?.paycheck, updated: s?.updated, at: Date())))
    }
}
