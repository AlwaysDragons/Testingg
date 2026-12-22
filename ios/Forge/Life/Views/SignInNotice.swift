import SwiftUI

/// Shown on settings screens whose values live in your account: explains why the controls are
/// greyed out while signed out, and opens Cloud sync.
struct SignInNotice: View {
    @Environment(CloudSync.self) private var cloud

    var body: some View {
        if !cloud.isSignedIn {
            Section {
                NavigationLink { CloudSettingsView() } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sign in to change these").font(DS.Typo.body)
                            Text("These settings are saved to your account. Set up Cloud sync first.")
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
