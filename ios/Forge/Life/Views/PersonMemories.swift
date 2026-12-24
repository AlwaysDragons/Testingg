import SwiftUI

/// "Things to remember" on a person: saved memories that mention them (the same `memories` the assistant reads),
/// plus a field to add one, such as how you know each other. No new table: memories are plain text.
struct PersonMemoriesSection: View {
    @Environment(LifeStore.self) private var store
    let name: String
    @State private var rows: [PersonMemory] = []
    @State private var newText = ""
    @State private var error: String?
    @State private var saving = false

    struct PersonMemory: Decodable, Identifiable, Hashable {
        var id: UUID
        var text: String
    }

    /// Keeps memories that name this person: the full name, or the first name as a whole word.
    /// ("Jake" matches "Jake's birthday" but not "Jakes Pizza"; "Al" never matches "Also".)
    nonisolated static func mentions(_ text: String, name: String) -> Bool {
        let full = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !full.isEmpty else { return false }
        if full.contains(" "), text.range(of: full, options: [.caseInsensitive, .diacriticInsensitive]) != nil { return true }
        guard let first = full.split(separator: " ").first.map(String.init), first.count > 1 else { return false }
        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" })
            .map { $0.replacingOccurrences(of: "’s", with: "").replacingOccurrences(of: "'s", with: "") }
        return words.contains { $0.compare(first, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    var body: some View {
        Section {
            ForEach(rows) { m in
                Text(m.text).font(DS.Typo.body)
            }
            // Single line: a vertical field never calls onSubmit. Autocorrect off so Return keeps the typed text.
            TextField("Add something to remember", text: $newText,
                      prompt: Text.dsPrompt("How you know each other, likes, kids' names…"))
                .autocorrectionDisabled()
                .submitLabel(.done)
                .disabled(saving)
                .onSubmit { Task { await add() } }
            if let error { Text(error).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }
        } header: { SectionHeader(title: "Things to remember") } footer: {
            Text("Saved to Memory, so the assistant knows them too.")
        }
        .listRowBackground(DS.Palette.surface)
        .task(id: name) { await load() }
    }

    private func load() async {
        guard let repo = store.repo, !name.isEmpty else { return }
        do {
            let found: [PersonMemory] = try await repo.rpc("ai_recall", ["p_query": .string(name), "p_limit": .int(50)])
            rows = found.filter { Self.mentions($0.text, name: name) }
            error = nil
        } catch { self.error = "Couldn't load memories. Check your connection." }
    }

    private func add() async {
        let typed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !saving, let repo = store.repo else { return }
        // Name it in the text so it's found here again and reads clearly in the assistant's context.
        let text = String((Self.mentions(typed, name: name) ? typed : "\(name): \(typed)").prefix(500))
        saving = true
        defer { saving = false }
        do {
            let _: JSONValue = try await repo.rpc("ai_remember", ["p_text": .string(text), "p_category": .string("people")])
            newText = ""
            DS.Haptics.success()
            await load()
        } catch { self.error = "Couldn't save. Try again." }
    }
}
