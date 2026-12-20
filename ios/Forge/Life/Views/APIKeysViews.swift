import SwiftUI

/// Settings → API keys: one place to paste your own keys after a manual (sideloaded) install.
/// Writes the same Keychain entries the existing Training settings use (via AppModel), so both screens agree.
/// Keys never leave the phone except: Claude key → sent over HTTPS with each assistant request;
/// Hevy key → used by the existing Hevy sync.
struct APIKeysSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var claude = ""
    @State private var hevy = ""

    var body: some View {
        Form {
            keySection("Claude API key", saved: model.claudeKey, draft: $claude,
                       footer: "Powers the assistant chat. Get one at console.anthropic.com → API keys.") { model.claudeKey = $0 }
            keySection("Hevy API key", saved: model.hevyKey, draft: $hevy,
                       footer: "Syncs your workouts. Get it at hevy.com/settings → Developer (needs Hevy Pro).") { model.hevyKey = $0 }
            Section {
                NavigationLink("Supabase project (Cloud sync)") { CloudSettingsView() }
            } footer: {
                Text("Keys are stored in the iOS Keychain on this phone only.")
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("API keys")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Empty field + Save when nothing is saved; a masked "…1234" row with swipe/long-press to remove otherwise.
    private func keySection(_ title: String, saved: String, draft: Binding<String>, footer: String, save: @escaping (String) -> Void) -> some View {
        Section {
            if saved.isEmpty {
                SecureField(title, text: draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { commit(draft, save) }
                Button("Save") { commit(draft, save) }
                    .disabled(draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                ListRow(title: title, subtitle: "Saved ••••\(saved.suffix(4))", symbol: "key")
                    .swipeActions { Button("Remove", role: .destructive) { save("") } }
                    .contextMenu { Button("Remove", systemImage: "trash", role: .destructive) { save("") } }
            }
        } footer: { Text(footer) }
        .listRowBackground(DS.Palette.surface)
    }

    private func commit(_ draft: Binding<String>, _ save: (String) -> Void) {
        let k = draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        save(k)
        draft.wrappedValue = ""
        DS.Haptics.success()
    }
}
