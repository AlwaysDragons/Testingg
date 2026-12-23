import SwiftUI

/// First-run checklist on Home: what's left to set up, each row one tap from its screen.
/// Hidden once cloud sync and the Claude key are done (Hevy and Health are optional extras).
struct SetupCard: View {
    @Environment(CloudSync.self) private var cloud
    @Environment(AppModel.self) private var model
    @State private var open: Step?

    enum Step: String, Identifiable { case cloud, claude, health, hevy; var id: String { rawValue } }

    static func isNeeded(cloud: CloudSync, model: AppModel) -> Bool { !cloud.isSignedIn || !model.hasClaude }

    var body: some View {
        DSCard {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Set up Forge").font(DS.Typo.bodyEmphasis)
                    Text("\(doneCount) of 4 done").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                row(.cloud, "Connect your dashboard", "Sign in so areas, tasks and reminders sync", done: cloud.isSignedIn)
                row(.claude, "Add your Claude key", "Powers the assistant and the daily briefing", done: model.hasClaude)
                row(.health, "Connect Apple Health", "Sleep, HRV, steps and weight", done: model.health.lastUpdated != nil)
                row(.hevy, "Add your Hevy key", "Optional: your workouts", done: model.hasHevy)
            }
        }
        .sheet(item: $open) { step in
            NavigationStack {
                switch step {
                case .cloud: CloudSettingsView()
                case .claude, .hevy: APIKeysSettingsView()
                case .health: TrainingSettingsView()
                }
            }
        }
    }

    private var doneCount: Int {
        [cloud.isSignedIn, model.hasClaude, model.health.lastUpdated != nil, model.hasHevy].filter { $0 }.count
    }

    private func row(_ step: Step, _ title: String, _ detail: String, done: Bool) -> some View {
        Button { open = step } label: {
            HStack(spacing: DS.Space.m) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(done ? DS.Palette.positive : DS.Palette.secondary)
                VStack(alignment: .leading, spacing: 2) {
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
