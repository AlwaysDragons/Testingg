import SwiftUI

/// Settings → API keys: one place to paste your own keys after a manual (sideloaded) install.
/// Writes the same Keychain entries the existing Training settings use (via AppModel), so both screens agree.
/// Keys never leave the phone except: Claude key → sent over HTTPS with each assistant request;
/// Hevy key → used by the existing Hevy sync.
struct APIKeysSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var claude = ""
    @State private var hevy = ""
    @State private var testResult: [String: String] = [:]
    @State private var testing: String?

    var body: some View {
        Form {
            keySection("Claude API key", id: "claude", saved: model.claudeKey, draft: $claude,
                       footer: "Powers the assistant chat. Get one at console.anthropic.com → API keys.") { model.claudeKey = $0 }
            keySection("Hevy API key", id: "hevy", saved: model.hevyKey, draft: $hevy,
                       footer: "Syncs your workouts. Get it at hevy.com/settings → Developer (needs Hevy Pro).") { model.hevyKey = $0 }
            Section {
                NavigationLink("Supabase project (Cloud sync)") { CloudSettingsView() }
            } footer: {
                Text("Keys are stored in the iOS Keychain on this phone only: never in the synced database or logs.")
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("API keys")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Empty field + Save when nothing is saved; a masked "…1234" row with swipe/long-press to remove otherwise.
    private func keySection(_ title: String, id: String, saved: String, draft: Binding<String>, footer: String, save: @escaping (String) -> Void) -> some View {
        Section {
            if saved.isEmpty {
                SecureField(title, text: draft, prompt: Text.dsPrompt(title))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { commit(draft, save) }
                Button("Save") { commit(draft, save) }
                    .disabled(draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                ListRow(title: title, subtitle: testResult[id] ?? "Saved ••••\(saved.suffix(4))", symbol: "key") {
                    if testing == id {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Test") {
                            testing = id
                            Task { testResult[id] = await KeyTester.test(id, key: saved); testing = nil }
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                    }
                }
                .swipeActions { Button("Remove", role: .destructive) { save(""); testResult[id] = nil } }
                .contextMenu { Button("Remove", systemImage: "trash", role: .destructive) { save(""); testResult[id] = nil } }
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

/// One cheap read-only request per provider to confirm a key works. The key goes only to that provider.
enum KeyTester {
    static func test(_ provider: String, key: String) async -> String {
        var req: URLRequest
        switch provider {
        case "claude":
            req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=1")!)
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case "hevy":
            req = URLRequest(url: URL(string: "https://api.hevyapp.com/v1/workouts/count")!)
            req.setValue(key, forHTTPHeaderField: "api-key")
        default:
            return "Unknown key"
        }
        req.timeoutInterval = 15
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch code {
            case 200..<300: return "Works · tested just now"
            case 401, 403: return "Rejected · check the key"
            case 429: return "Works, but rate limited right now"
            default: return "Couldn't check (HTTP \(code))"
            }
        } catch {
            return "Couldn't reach the service · check your connection"
        }
    }
}
