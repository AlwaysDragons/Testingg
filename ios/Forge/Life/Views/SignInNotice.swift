import SwiftUI

/// Shown on settings screens whose values live in your account: explains why the controls are
/// greyed out while signed out, and opens Cloud sync.
struct SignInNotice: View {
    @Environment(CloudSync.self) private var cloud
    var title = "Sign in to change these"
    var message = "These settings are saved to your account. Set up Cloud sync first."

    var body: some View {
        if !cloud.isSignedIn {
            Section {
                NavigationLink { CloudSettingsView() } label: {
                    Label {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            Text(title).font(DS.Typo.body)
                            Text(message)
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                    } icon: {
                        Image(systemName: "icloud.slash").foregroundStyle(DS.Palette.secondary)
                    }
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
    }
}
