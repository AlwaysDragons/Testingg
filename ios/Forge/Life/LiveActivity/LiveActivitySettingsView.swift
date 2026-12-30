import SwiftUI

/// Settings → Live Activities: one switch per kind (saved on this phone). Turning one off ends it now.
struct LiveActivitySettingsView: View {
    /// Bumped after a change so the switches re-read UserDefaults.
    @State private var revision = 0

    var body: some View {
        Form {
            if !LiveActivityHub.systemEnabled {
                Section {
                    ListRow(title: "Live Activities are off for Forge",
                            subtitle: "Turn them on in the iOS Settings app → Forge → Live Activities.",
                            symbol: "exclamationmark.triangle", accent: DS.Palette.warning)
                }
                .listRowBackground(DS.Palette.surface)
            }
            Section {
                ForEach(LiveActivityKind.allCases) { kind in
                    Toggle(isOn: binding(kind)) {
                        HStack(spacing: DS.Space.sm) {
                            DSIconBadge(symbol: kind.symbol)
                            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                Text(kind.title).font(DS.Typo.body).foregroundStyle(DS.Palette.primary)
                                Text(kind.detail).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                            }
                        }
                    }
                    if kind == .lawnJob, lawnJobOn {
                        Toggle(isOn: autoStartBinding) {
                            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                Text("Start when marked In progress").font(DS.Typo.body).foregroundStyle(DS.Palette.primary)
                                Text("Times the job as soon as you set it to In progress. Marking it done always ends it.")
                                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                            }
                        }
                        .padding(.leading, DS.Space.xl)
                    }
                }
            } footer: {
                Text("Live Activities appear on the Lock Screen and in the Dynamic Island. Forge starts and updates them when it's open or refreshing in the background, so a change can take until you next open the app to show. iOS ends any Live Activity after 8 hours.")
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Live Activities")
    }

    /// Reads `revision` so the sub-switch appears / hides right after the main one changes.
    private var lawnJobOn: Bool { _ = revision; return LiveActivityPrefs.isOn(.lawnJob) }

    private var autoStartBinding: Binding<Bool> {
        Binding(get: { _ = revision; return LiveActivityPrefs.lawnJobAutoStart() },
                set: { on in LiveActivityPrefs.setLawnJobAutoStart(on); revision += 1 })
    }

    private func binding(_ kind: LiveActivityKind) -> Binding<Bool> {
        Binding(get: { _ = revision; return LiveActivityPrefs.isOn(kind) },
                set: { on in LiveActivityHub.setEnabled(kind, on); revision += 1 })
    }
}
