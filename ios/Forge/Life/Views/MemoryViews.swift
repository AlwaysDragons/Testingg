import SwiftUI

/// One saved AI memory (`memories`).
struct Memory: Decodable, Identifiable, Hashable, Sendable {
    var id: UUID
    var text: String
    var category: String
    var importance: Int
    var updatedAt: Date
}

/// Settings → Memory: what the assistant remembers between chats. Swipe to forget, tap to edit.
struct MemorySettingsView: View {
    @Environment(LifeStore.self) private var store
    @State private var memories: [Memory] = []
    @State private var error: String?
    @State private var newText = ""
    @State private var editing: Memory?
    @State private var editText = ""

    private static let order = ["business", "people", "gym", "health", "ideas", "personal", "other"]
    private var groups: [(String, [Memory])] {
        Self.order.compactMap { c in
            let rows = memories.filter { $0.category == c }
            return rows.isEmpty ? nil : (c, rows)
        }
    }

    var body: some View {
        Form {
            SignInNotice()
            Section {
                TextField("Add something to remember", text: $newText, prompt: Text.dsPrompt("Add something to remember"))
                    .autocorrectionDisabled()   // Return must not swap the typed text for a suggestion
                    .submitLabel(.done)
                    .onSubmit { Task { await add() } }
            } footer: {
                Text("The assistant saves only what matters (clients, people to call, jobs, gym milestones, ideas) and reads this before every reply.")
            }
            .listRowBackground(DS.Palette.surface)

            if memories.isEmpty && error == nil {
                Section { EmptyState(symbol: "brain", title: "Nothing saved yet", message: "Tell the assistant something worth keeping.") }
                    .listRowBackground(DS.Palette.surface)
            }

            ForEach(groups, id: \.0) { category, rows in
                Section(category.capitalized) {
                    ForEach(rows) { m in
                        Button { editText = m.text; editing = m } label: {
                            ListRow(title: m.text, symbol: m.importance >= 3 ? "star.fill" : "circle.fill")
                        }
                        .swipeActions { Button("Forget", role: .destructive) { Task { await forget(m) } } }
                        .swipeActions(edge: .leading) {
                            Button(m.importance >= 3 ? "Unstar" : "Star") { Task { await toggleStar(m) } }.tint(DS.Palette.warning)
                        }
                        .contextMenu { Button("Forget", systemImage: "trash", role: .destructive) { Task { await forget(m) } } }
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }

            if let error {
                Section { Text(error).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }
                    .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Memory")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .alert("Edit memory", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { m in
            TextField("Memory", text: $editText, prompt: Text.dsPrompt("Memory"))
            Button("Save") { Task { await save(m) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func load() async {
        guard let repo = store.repo else { error = "Sign in (Settings → Cloud sync) to use memory."; return }
        do {
            memories = try await repo.get("memories", ["select": "id,text,category,importance,updated_at", "order": "importance.desc,updated_at.desc"])
            error = nil
        } catch { self.error = "Couldn't load memories. Check your connection." }
    }

    private func add() async {
        let text = String(newText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))  // DB caps memories at 500 chars
        guard !text.isEmpty, let repo = store.repo else { return }
        newText = ""
        do {
            let _: JSONValue = try await repo.rpc("ai_remember", ["p_text": .string(text)])
            DS.Haptics.success()
        } catch { newText = text; self.error = "Couldn't save. Try again." }
        await load()
    }

    private func save(_ m: Memory) async {
        let text = String(editText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        guard !text.isEmpty, text != m.text, let repo = store.repo else { return }
        do {
            let _: JSONValue = try await repo.rpc("ai_remember", ["p_text": .string(text), "p_id": .string(m.id.uuidString)])
        } catch { self.error = "Couldn't save. Try again." }
        await load()
    }

    /// Starred = importance 3, so it always makes the assistant's top-40 context.
    private func toggleStar(_ m: Memory) async {
        guard let repo = store.repo else { return }
        let next = m.importance >= 3 ? 2 : 3
        if let i = memories.firstIndex(where: { $0.id == m.id }) { memories[i].importance = next }
        DS.Haptics.tap()
        do { try await repo.patch("memories", id: m.id, ["importance": .int(next)]) } catch { self.error = "Couldn't update. Try again." }
        await load()
    }

    private func forget(_ m: Memory) async {
        guard let repo = store.repo else { return }
        memories.removeAll { $0.id == m.id }
        do { try await repo.delete("memories", id: m.id) } catch { self.error = "Couldn't forget that. Try again."; await load() }
    }
}
