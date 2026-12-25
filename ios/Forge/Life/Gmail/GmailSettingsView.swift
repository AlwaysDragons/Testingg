import SwiftUI

/// Settings → Assistant → Gmail: your Google OAuth client ID, Connect / Sign out, and "Learn my style".
/// The assistant can then read recent email (when you ask about it), save drafts in your voice, and send only
/// after you tap Confirm on the card.
struct GmailSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var auth = GmailAuth.shared
    @State private var draftId = ""
    @State private var busy = false
    @State private var learning = false
    @State private var message: String?
    @State private var profile: GmailStyleProfile? = GmailStyleStore.load()
    @State private var confirmSignOut = false

    private var statusSubtitle: String? {
        if auth.isConnected { return auth.email }
        return auth.clientId.isEmpty ? "Add your client ID below first" : "Tap Connect to sign in with Google"
    }

    private var bundleId: String { Bundle.main.bundleIdentifier ?? "com.raoulreinder.forge" }

    var body: some View {
        Form {
            Section {
                ListRow(title: auth.isConnected ? "Connected" : "Not connected",
                        subtitle: statusSubtitle,
                        symbol: auth.isConnected ? "checkmark.circle" : "envelope") { EmptyView() }
                if !auth.isConnected {
                    Button {
                        Task { await connect() }
                    } label: {
                        HStack { Text("Connect Gmail"); if busy || auth.isSigningIn { Spacer(); ProgressView().controlSize(.small) } }
                    }
                    .disabled(auth.clientId.isEmpty || busy)
                }
                if let message {
                    Text(message).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
            } header: { Text("Status") } footer: {
                Text("Forge reads your email only when you ask about it, saves drafts after you tap Confirm, and sends only after a separate Confirm. Tokens stay in this phone's Keychain.")
            }
            .listRowBackground(DS.Palette.surface)

            if auth.isConnected {
                Section {
                    Button {
                        Task { await learn() }
                    } label: {
                        HStack { Text(profile == nil ? "Learn my style" : "Learn my style again"); if learning { Spacer(); ProgressView().controlSize(.small) } }
                    }
                    .disabled(learning)
                    if let profile {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            Text(profile.summary).font(DS.Typo.body)
                            Text("From \(profile.sampleCount) sent emails · \(profile.source == "claude" ? "summarized by Claude" : "local rules") · \(profile.updatedAt.formatted(date: .abbreviated, time: .omitted))")
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                    }
                } header: { Text("Writing style") } footer: {
                    Text(model.hasClaude
                         ? "Reads your last 40 sent emails. Your Claude key summarizes them (sent to Anthropic directly). Only the one-line summary is kept, on this phone."
                         : "Reads your last 40 sent emails and builds a summary on this phone. Add a Claude key in API keys for a better summary.")
                }
                .listRowBackground(DS.Palette.surface)

                Section {
                    Button("Sign out of Gmail", role: .destructive) { confirmSignOut = true }
                } footer: { Text("Revokes Forge's access at Google and deletes the tokens and style summary from this phone.") }
                .listRowBackground(DS.Palette.surface)
            }

            Section {
                if auth.clientId.isEmpty || !auth.isConnected {
                    TextField("OAuth client ID", text: $draftId, prompt: Text.dsPrompt("1234-abc.apps.googleusercontent.com"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(saveId)
                    Button("Save client ID", action: saveId)
                        .disabled(draftId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if !auth.clientId.isEmpty {
                    ListRow(title: "Client ID", subtitle: String(auth.clientId.prefix(20)) + "…", symbol: "key") { EmptyView() }
                }
            } header: { Text("Google OAuth client ID") } footer: {
                Text("Not a secret: an iOS client has no secret. Saved on this phone.")
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                        Text("\(i + 1).").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        Text(step).font(DS.Typo.caption).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } header: { Text("One-time setup (about 5 minutes)") }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Gmail")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Sign out of Gmail?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                Task { await auth.signOut(); profile = nil; message = "Signed out." }
            }
        }
    }

    private var steps: [String] {
        [
            "On a computer, open console.cloud.google.com and create a new project (any name, e.g. Forge).",
            "APIs & Services → Library → search \"Gmail API\" → Enable.",
            "APIs & Services → OAuth consent screen: choose External, fill in the app name and your email, then add yourself under Test users.",
            "On the Data access (Scopes) step add: gmail.readonly, gmail.compose and gmail.send.",
            "APIs & Services → Credentials → Create credentials → OAuth client ID → Application type iOS.",
            "Bundle ID: \(bundleId) (exactly this). Leave the rest empty and create.",
            "Copy the Client ID (it ends in .apps.googleusercontent.com), paste it above, Save, then Connect Gmail.",
            "Google shows \"Google hasn't verified this app\": tap Continue (it's your own project). In testing mode Google asks you to connect again about once a week.",
        ]
    }

    private func saveId() {
        let id = draftId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        guard GmailCoding.reversedClientId(id) != nil else {
            message = GmailError.badClientId.errorDescription
            DS.Haptics.warning()
            return
        }
        auth.clientId = id
        draftId = ""
        message = nil
        DS.Haptics.success()
    }

    private func connect() async {
        busy = true
        defer { busy = false }
        do {
            try await auth.signIn()
            message = nil
            DS.Haptics.success()
        } catch GmailError.cancelled {
            message = nil
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            DS.Haptics.warning()
        }
    }

    private func learn() async {
        learning = true
        defer { learning = false }
        do {
            profile = try await GmailStyleStore.learn(auth: auth, claudeKey: model.claudeKey, model: model.aiModel)
            message = nil
            DS.Haptics.success()
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            DS.Haptics.warning()
        }
    }
}
