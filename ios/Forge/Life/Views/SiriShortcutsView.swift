import AppIntents
import SwiftUI

/// Settings → Siri and Shortcuts: what you can say, and what's in the Shortcuts app to give your own phrase.
struct SiriShortcutsView: View {
    @State private var showTip = true

    /// Built-in phrases (ForgeShortcuts). Siri asks for anything you leave out.
    private let spoken: [(String, String)] = [
        ("\u{201C}Add a Lawn Bros job in Forge\u{201D}", "Then say who, the service and the day, like Daniel, mowing, tomorrow"),
        ("\u{201C}Add a mowing job in Forge\u{201D}", "Any service works: edging, hedges, mulch, leaves, gutters"),
        ("\u{201C}What's my Lawn Bros route in Forge\u{201D}", "Today's jobs in order, with addresses"),
        ("\u{201C}Log a hangout in Forge\u{201D}", "Say who; a new name is added to People"),
        ("\u{201C}Remind me in Forge\u{201D}", "Say what and when"),
        ("\u{201C}Log my weight in Forge\u{201D}", "Uses your pounds or kilograms setting"),
        ("\u{201C}Capture in Forge\u{201D}", "Forge sorts it into the right area"),
        ("\u{201C}What's next in Forge\u{201D}", "What's due and left today"),
        ("\u{201C}Ask Forge\u{201D}", "Anything for the assistant"),
        ("\u{201C}Log water in Forge\u{201D} · \u{201C}Log an expense in Forge\u{201D}", "Quick logs that work offline"),
    ]

    /// In the Shortcuts app; add a phrase there or use them in automations and with Apple Intelligence.
    private let more: [(String, String)] = [
        ("Start or stop Lawn Bros job timer", "Today's next job unless you pick one"),
        ("Mark Lawn Bros job done", "Optionally with what they paid"),
        ("Lawn Bros income this month", "From completed jobs"),
        ("Add to-do · Mark to-do done", "To-dos and reminders by name"),
        ("Add a birthday", "Forge reminds you before it"),
        ("When did I last see someone", "From your friend tracker"),
        ("Next workout · Gym week", "From your Hevy history"),
        ("What's on today", "Today's calendar"),
        ("Budget left", "Spent this month, what's left and per day"),
        ("Next paycheck", "YMCA estimate from your Calendar shifts"),
        ("Remember something · Open quick capture", "Good for the Action Button"),
    ]

    var body: some View {
        Form {
            Section {
                SiriTipView(intent: SiriAddLawnJobIntent(), isVisible: $showTip)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }

            Section {
                ForEach(spoken, id: \.0) { row in
                    ListRow(title: row.0, subtitle: row.1, symbol: "mic")
                }
            } header: { Text("Say to Siri") } footer: {
                Text("Siri asks before saving anything to Lawn Bros, and asks which person you mean when a name is unclear.")
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                ForEach(more, id: \.0) { row in
                    ListRow(title: row.0, subtitle: row.1, symbol: "square.stack.3d.up")
                }
                ShortcutsLink()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            } header: { Text("In the Shortcuts app") } footer: {
                Text("Open one in Shortcuts and tap Add to Siri to give it your own phrase.")
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Siri and Shortcuts")
        .navigationBarTitleDisplayMode(.inline)
    }
}
