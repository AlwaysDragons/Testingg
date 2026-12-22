import SwiftUI
import UIKit

/// A connector key row (`connector_keys`; the key itself is never stored, only its hash).
struct ConnectorKey: Decodable, Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var keyHint: String
    var lastUsedAt: Date?
    var revokedAt: Date?
    var createdAt: Date
}

/// Settings → Connect Claude: create a connector URL for Claude (claude.ai, desktop, mobile) and revoke it.
struct ConnectorSettingsView: View {
    @Environment(LifeStore.self) private var store
    @State private var keys: [ConnectorKey] = []
    @State private var newURL: String?
    @State private var error: String?
    @State private var working = false
    @State private var copied = false
    @State private var revoking: ConnectorKey?

    private var active: [ConnectorKey] { keys.filter { $0.revokedAt == nil } }

    var body: some View {
        Form {
            SignInNotice()
            if let newURL {
                Section {
                    Text(newURL)
                        .font(DS.Typo.caption).monospaced()
                        .textSelection(.enabled)
                    Button(copied ? "Copied" : "Copy URL", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.string = newURL
                        copied = true
                    }
                } header: { Text("Your connector URL") } footer: {
                    Text("Shown once. In Claude: Settings → Connectors → Add custom connector, name it Forge and paste this URL. Anyone with the URL can change your data, so keep it private.")
                }
                .listRowBackground(DS.Palette.surface)
            }

            Section {
                Button("Create connector URL", systemImage: "plus") { Task { await create() } }
                    .disabled(working || store.repo == nil)
            } footer: {
                Text(store.repo == nil
                     ? "Sign in under Cloud sync first."
                     : "Lets Claude read and change your dashboard: reminders, items, dates, habits, money and more. Reminder changes reach Apple Reminders next time you open the app.")
            }
            .listRowBackground(DS.Palette.surface)

            if !active.isEmpty {
                Section {
                    ForEach(active) { k in
                        ListRow(title: "\(k.name) ···\(k.keyHint)",
                                subtitle: k.lastUsedAt.map { "Used \($0.formatted(.relative(presentation: .named)))" } ?? "Not used yet",
                                symbol: "key")
                            .swipeActions { Button("Revoke", role: .destructive) { revoking = k } }
                            .contextMenu { Button("Revoke", systemImage: "xmark.circle", role: .destructive) { revoking = k } }
                    }
                } header: { Text("Active") } footer: { Text("Swipe to revoke. Claude stops working with that URL right away.") }
                .listRowBackground(DS.Palette.surface)
            }

            if let error {
                Section { Text(error).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }
                    .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Connect Claude")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog("Revoke this connector?", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            titleVisibility: .visible, presenting: revoking) { k in
            Button("Revoke", role: .destructive) { Task { await revoke(k) } }
        } message: { _ in Text("Claude can no longer use it. You can create a new one any time.") }
    }

    private func load() async {
        guard let repo = store.repo else { return }
        do {
            keys = try await repo.get("connector_keys", ["select": "id,name,key_hint,last_used_at,revoked_at,created_at", "order": "created_at.desc"])
        } catch { self.error = "Couldn't load connectors. Check your connection." }
    }

    private func create() async {
        guard let repo = store.repo else { return }
        working = true
        defer { working = false }
        struct Created: Decodable { var id: UUID; var key: String }
        do {
            let c: Created = try await repo.rpc("create_connector_key", ["p_name": .string("Claude")])
            newURL = repo.client.baseURL.absoluteString + "/functions/v1/forge-mcp/k/" + c.key
            copied = false
            error = nil
            await load()
        } catch {
            self.error = "Couldn't create a connector. Check your connection, or revoke an old one (10 max)."
        }
    }

    private func revoke(_ k: ConnectorKey) async {
        guard let repo = store.repo else { return }
        do {
            let _: JSONValue = try await repo.rpc("revoke_connector_key", ["p_id": .string(k.id.uuidString.lowercased())])
            if newURL?.hasSuffix(k.keyHint) == true { newURL = nil }
            error = nil
            await load()
        } catch { self.error = "Couldn't revoke it. Check your connection and try again." }
    }
}
