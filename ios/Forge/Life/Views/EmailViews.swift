import AuthenticationServices
import SwiftUI

/// Important emails across every connected inbox. Tap to open in Gmail, swipe to hide, hold to make a reminder.
struct EmailInboxView: View {
    @Environment(EmailStore.self) private var email
    @Environment(LifeStore.self) private var store
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if email.highlights.isEmpty {
                EmptyState(symbol: "envelope", title: email.accounts.isEmpty ? "No inbox connected" : "Nothing important",
                           message: email.accounts.isEmpty ? "Connect Gmail in Settings → Email." : "New mail that matters shows up here.")
                    .listRowBackground(DS.Palette.surface)
            }
            ForEach(email.highlights) { h in
                Button { if let url = email.webURL(h) { openURL(url) } } label: {
                    ListRow(title: h.subject ?? "(no subject)", subtitle: [h.sender, h.action ?? h.why].compactMap { $0 }.joined(separator: " · "),
                            symbol: h.symbol, accent: h.importance >= 3 ? DS.Palette.critical : DS.Palette.secondary)
                }
                .swipeActions { Button("Done", systemImage: "checkmark") { Task { await email.dismiss(h) } } }
                .contextMenu {
                    Button("Remind me in an hour", systemImage: "bell") {
                        Task {
                            await store.createReminder(title: h.action ?? "Reply to \(h.sender)", at: Date().addingTimeInterval(3600),
                                                       notes: h.subject)
                        }
                    }
                    Button("Done", systemImage: "checkmark") { Task { await email.dismiss(h) } }
                }
                .listRowBackground(DS.Palette.surface)
            }
            if let error = email.lastError {
                Text(error).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical).listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Email")
        .refreshable { await email.scan(force: true) }
        .task { await email.reload() }
    }
}

/// Settings → Email: connect Gmail accounts (read-only) and disconnect them.
struct EmailSettingsView: View {
    @Environment(EmailStore.self) private var email
    @Environment(\.webAuthenticationSession) private var webAuth
    @State private var connecting = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                ForEach(email.accounts) { a in
                    ListRow(title: a.email,
                            subtitle: a.needsReconnect ? "Reconnect needed" : a.lastScannedAt.map { "Checked \($0.formatted(.relative(presentation: .named)))" } ?? "Not checked yet",
                            symbol: a.needsReconnect ? "exclamationmark.circle" : "envelope",
                            accent: a.needsReconnect ? DS.Palette.critical : DS.Palette.secondary)
                        .swipeActions { Button("Disconnect", role: .destructive) { Task { await email.disconnect(a) } } }
                        .contextMenu { Button("Disconnect", systemImage: "xmark.circle", role: .destructive) { Task { await email.disconnect(a) } } }
                }
                Button(connecting ? "Connecting…" : "Connect Gmail", systemImage: "plus") { Task { await connect() } }
                    .disabled(connecting)
            } footer: {
                Text("Read-only. New mail is checked when you open the app; only the important emails are kept (sender, subject, a short preview and why it matters). Swipe to disconnect.")
            }
            .listRowBackground(DS.Palette.surface)

            if let text = message ?? email.lastError {
                Section { Text(text).font(DS.Typo.caption).foregroundStyle(message != nil ? DS.Palette.secondary : DS.Palette.critical) }
                    .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Email")
        .navigationBarTitleDisplayMode(.inline)
        .task { await email.reload() }
    }

    private func connect() async {
        connecting = true
        defer { connecting = false }
        message = nil
        guard let url = await email.signInURL() else { return }
        do {
            let result = try await webAuth.authenticate(using: url, callbackURLScheme: "forge")
            let items = URLComponents(url: result, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let added = items.first(where: { $0.name == "email" })?.value {
                message = "Connected \(added)."
                await email.reload()
                await email.scan(force: true)
            } else {
                email.lastError = "Couldn't connect that account. Try again."
            }
        } catch {
            // Cancelled by the user: nothing to say.
        }
    }
}
