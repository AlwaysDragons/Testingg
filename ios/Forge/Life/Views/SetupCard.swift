import SwiftUI

/// When the first-run checklist shows. Pure, so the rules are tested.
enum SetupProgress {
    /// Set once the assistant has answered (chat reply or AI briefing) on this phone.
    static let assistantWorkedKey = "setup.assistantWorked"

    /// The assistant step is done with your own Claude key, or once the assistant has answered at least once
    /// (the server has its own key, so a key on the phone is optional).
    static func assistantReady(hasClaudeKey: Bool, assistantWorked: Bool) -> Bool { hasClaudeKey || assistantWorked }

    /// Shown until cloud sync and the assistant are set up (Hevy and Health are optional extras).
    static func isNeeded(signedIn: Bool, assistantReady: Bool) -> Bool { !signedIn || !assistantReady }

    static func assistantWorked(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: assistantWorkedKey) }

    static func markAssistantWorked(_ defaults: UserDefaults = .standard) {
        if !defaults.bool(forKey: assistantWorkedKey) { defaults.set(true, forKey: assistantWorkedKey) }
    }
}

/// First-run checklist on Home: what's left to set up, each row one tap from its screen.
/// Hidden once cloud sync and the assistant work (Hevy and Health are optional extras).
struct SetupCard: View {
    @Environment(CloudSync.self) private var cloud
    @Environment(AppModel.self) private var model
    @State private var open: Step?
    /// The assistant already answered here (server key), so the Claude key row reads done.
    var assistantWorked = false

    enum Step: String, Identifiable { case cloud, claude, health, hevy; var id: String { rawValue } }

    static func isNeeded(cloud: CloudSync, model: AppModel, assistantWorked: Bool = false) -> Bool {
        SetupProgress.isNeeded(signedIn: cloud.isSignedIn,
                               assistantReady: SetupProgress.assistantReady(hasClaudeKey: model.hasClaude, assistantWorked: assistantWorked))
    }

    private var assistantReady: Bool { SetupProgress.assistantReady(hasClaudeKey: model.hasClaude, assistantWorked: assistantWorked) }

    var body: some View {
        DSCard {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text("Set up Forge").font(DS.Typo.bodyEmphasis)
                    Text("\(doneCount) of 4 done").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                row(.cloud, "Connect your dashboard", "Sign in so areas, tasks and reminders sync", done: cloud.isSignedIn)
                row(.claude, "Add your Claude key", "Powers the assistant and the daily briefing", done: assistantReady)
                row(.health, "Connect Apple Health", "Sleep, HRV, steps and weight", done: model.health.lastUpdated != nil)
                row(.hevy, "Add your Hevy key", "Optional: your workouts", done: model.hasHevy)
            }
        }
        .sheet(item: $open) { step in
            NavigationStack {
                Group {
                    switch step {
                    case .cloud: CloudSettingsView()
                    case .claude, .hevy: APIKeysSettingsView()
                    case .health: TrainingSettingsView()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { open = nil } }
                }
            }
        }
        // Signed in from the sheet: back to Home, where the dashboard is loading, instead of a sheet to swipe away.
        .onChange(of: cloud.isSignedIn) { _, signedIn in
            if signedIn, open == .cloud { open = nil }
        }
    }

    private var doneCount: Int {
        [cloud.isSignedIn, assistantReady, model.health.lastUpdated != nil, model.hasHevy].filter { $0 }.count
    }

    private func row(_ step: Step, _ title: String, _ detail: String, done: Bool) -> some View {
        Button { open = step } label: {
            HStack(spacing: DS.Space.m) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title3.weight(DS.symbolWeight))
                    .foregroundStyle(done ? DS.Palette.positive : DS.Palette.secondary)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(title).font(DS.Typo.body).foregroundStyle(done ? DS.Palette.secondary : DS.Palette.primary)
                        .strikethrough(done, color: DS.Palette.secondary)
                    if !done { Text(detail).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
                }
                Spacer()
                if !done { Image(systemName: "chevron.right").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(done ? "Done" : "Not done")
    }
}
