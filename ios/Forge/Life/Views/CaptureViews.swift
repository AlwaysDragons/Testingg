import AVFoundation
import Speech
import SwiftUI

/// One-tap capture, now the quick add for everything: type or dictate, see a preview of what it will
/// create (kind, area, date), save, and undo. Unclear text still goes to the assistant's capture flow.
struct CaptureSheet: View {
    var body: some View { QuickAddSheet() }
}

/// On-device dictation with the Speech framework. Permission is asked on first use.
/// Tap to toggle (capture, chat composer), or start / finish / cancel for the chat's hold-to-talk.
/// The recognizer itself is `SpeechInput`, shared with voice mode.
@Observable
@MainActor
final class Dictation {
    private(set) var isRecording = false
    private(set) var used = false
    private(set) var error: String?
    @ObservationIgnored private let input = SpeechInput()

    func toggle(onText: @escaping @MainActor (String) -> Void) async {
        if isRecording { stop(); return }
        await start(onText: onText)
    }

    /// Starts listening; `onText` gets the live transcript. Returns false (with `error` set) when it can't.
    @discardableResult
    func start(onText: @escaping @MainActor (String) -> Void) async -> Bool {
        if isRecording { return true }
        if let problem = await SpeechInput.permissionProblem() {
            error = problem
            return false
        }
        guard input.isAvailable else {
            error = "Dictation isn't available right now."
            return false
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.record, mode: .measurement, options: .duckOthers)
            try AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)
            try input.start(onText: onText, onEnd: { [weak self] in self?.ended() })
            isRecording = true
            used = true
            error = nil
            return true
        } catch {
            self.error = "Dictation isn't available right now."
            input.cancel()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            return false
        }
    }

    /// Stops and returns the final transcript (waits a moment for the last words).
    func finish() async -> String {
        guard isRecording else { return input.text }
        let text = await input.finish()
        ended()
        return text
    }

    /// Stops and throws the words away (hold-to-talk slid away).
    func cancel() { stop() }

    func stop() {
        input.cancel()
        ended()
    }

    private func ended() {
        guard isRecording else { return }
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Captures waiting to be sorted, and recently sorted ones (with undo).
struct InboxView: View {
    @Environment(CaptureStore.self) private var captures
    @Environment(LifeStore.self) private var store
    @State private var sorting: UUID?
    /// A capture waiting on "Delete?" (deletes ask first, like people and documents).
    @State private var deleting: Capture?
    /// The last File / Sort that didn't go through (offline, assistant busy); the capture stays in the inbox.
    @State private var sortFailed: String?
    /// "File all" running: how many are done of how many.
    @State private var bulkProgress: (done: Int, total: Int)?

    var body: some View {
        List {
            if captures.inbox.isEmpty && captures.recent.isEmpty {
                Section {
                    EmptyState(symbol: "tray", title: "Inbox is empty", message: "Captures that couldn't be sorted wait here.",
                               actionTitle: "Capture something") { captures.open() }
                }
                .listRowBackground(DS.Palette.surface)
            }
            if let sortFailed {
                Section {
                    DSErrorState(title: "Couldn't sort it", message: sortFailed, compact: true) {
                        self.sortFailed = nil
                        await captures.reload()
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
            if !captures.inbox.isEmpty {
                Section {
                    // One tap for every capture that already has an on-device suggestion (2 or more).
                    let bulk = bulkPlan
                    if bulk.count >= 2 || bulkProgress != nil {
                        Button { fileAll(bulk) } label: {
                            Label(bulkProgress.map { "Filing \($0.done + 1) of \($0.total)…" } ?? InboxBulk.title(bulk.count), systemImage: "tray.and.arrow.down")
                                .font(DS.Typo.body).foregroundStyle(DS.Palette.accent)
                                .frame(maxWidth: .infinity, minHeight: DS.Layout.minTouch, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(bulkProgress != nil || sorting != nil)
                    }
                    ForEach(captures.inbox) { c in
                        let suggested = suggestedArea(for: c)
                        ListRow(title: c.rawText, subtitle: subtitle(for: c, suggested: suggested), symbol: c.source == "voice" ? "mic" : "text.alignleft") {
                            if sorting == c.id {
                                ProgressView().controlSize(.small)
                            } else {
                                // One tap: files it into the suggested area, or the assistant picks one (Undo under Sorted).
                                Button("File") { file(c, in: suggested?.name) }
                                    .buttonStyle(.bordered).controlSize(.small)
                                    .accessibilityLabel(suggested.map { "File \(c.rawText) in \($0.name)" } ?? "File \(c.rawText)")
                            }
                        }
                        .contextMenu {
                            if !store.visibleAreas.isEmpty {
                                Menu("File in…", systemImage: "folder") {
                                    ForEach(store.visibleAreas) { a in
                                        Button(a.name) { file(c, in: a.name) }
                                    }
                                }
                            }
                            Button("Let the assistant pick", systemImage: "sparkle") { file(c, in: nil) }
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = c }
                        }
                        .swipeActions(edge: .leading) {
                            Button("Sort", systemImage: "sparkle") { file(c, in: nil, haptic: false) }
                                .tint(DS.Palette.accent)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) { DS.Haptics.warning(); deleting = c }
                        }
                    }
                } header: { SectionHeader(title: "To sort · \(captures.inbox.count)") } footer: {
                    Text("Captures waiting for an area. Tap File to use the suggestion (or let the assistant pick); press and hold to choose another.")
                }
                .listRowBackground(DS.Palette.surface)
            }
            if !captures.recent.isEmpty {
                Section {
                    ForEach(captures.recent.prefix(20)) { c in
                        ListRow(title: c.summary ?? c.rawText, subtitle: c.rawText, symbol: "checkmark")
                            .swipeActions(edge: .trailing) {
                                Button("Undo", systemImage: "arrow.uturn.backward") {
                                    Task { await captures.undo(c.id); await store.reloadAll() }
                                }
                            }
                    }
                } header: { SectionHeader(title: "Sorted") }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Inbox")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await captures.reload() }
        .confirmationDialog("Delete this capture?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { c in
            Button("Delete", role: .destructive) {
                deleting = nil
                Task { await captures.delete(c) }
            }
        } message: { c in Text("\u{201C}\(c.rawText.prefix(80))\u{201D} will be removed. This can't be undone.") }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { captures.open() } label: { Image(systemName: "plus") }.accessibilityLabel("Capture")
            }
        }
    }

    /// On-device guess: an area named in the text, or an obvious kind (a workout set, an expense).
    private func suggestedArea(for c: Capture) -> Area? {
        let areas = store.visibleAreas
        let refs = areas.map { QuickAddParser.AreaRef(id: $0.id, name: $0.name, kind: $0.kind) }
        guard let id = QuickAddParser.captureArea(for: c.rawText, areas: refs) else { return nil }
        return areas.first { $0.id == id }
    }

    private func subtitle(for c: Capture, suggested: Area?) -> String {
        let when = c.createdAt.formatted(.relative(presentation: .named))
        return suggested.map { "\(when) · Suggested: \($0.name)" } ?? when
    }

    /// Inbox captures with an on-device area suggestion, in inbox order.
    private var bulkPlan: [(id: UUID, area: String)] {
        let byId = Dictionary(captures.inbox.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return InboxBulk.plan(captures.inbox.map(\.id)) { (id: UUID) -> String? in
            guard let c = byId[id] else { return nil }
            return suggestedArea(for: c)?.name
        }
    }

    /// Files each suggested capture in turn; stops at the first one that doesn't go through (it stays in the inbox).
    private func fileAll(_ plan: [(id: UUID, area: String)]) {
        guard bulkProgress == nil, sorting == nil, !plan.isEmpty else { return }
        bulkProgress = (0, plan.count)
        sortFailed = nil
        Task {
            var filed = 0
            for step in plan {
                guard let c = captures.inbox.first(where: { $0.id == step.id }) else { continue }   // sorted elsewhere meanwhile
                sorting = c.id
                let outcome = await captures.sort(c, area: step.area)
                sorting = nil
                guard outcome?.sorted == true else {
                    sortFailed = !NetworkStatus.shared.isOnline
                        ? "You're offline. Filed \(filed) of \(plan.count); the rest are still in your inbox."
                        : "Filed \(filed) of \(plan.count). The rest are still in your inbox."
                    break
                }
                filed += 1
                bulkProgress = (filed, plan.count)
            }
            await store.reloadAll()
            bulkProgress = nil
            if sortFailed == nil { DS.Haptics.success() } else { DS.Haptics.warning() }
        }
    }

    /// Files a capture: with an area, the assistant puts it there; without one, it picks.
    private func file(_ c: Capture, in area: String?, haptic: Bool = true) {
        guard sorting == nil else { return }
        sorting = c.id
        sortFailed = nil
        Task {
            let outcome = await captures.sort(c, area: area)
            await store.reloadAll()
            sorting = nil
            if outcome?.sorted == true {
                if haptic { DS.Haptics.success() }
            } else {
                // Saved either way: it waits in the inbox until it can be filed.
                DS.Haptics.warning()
                sortFailed = outcome == nil
                    ? (!NetworkStatus.shared.isOnline ? "You're offline. It's still in your inbox." : "The assistant didn't answer. It's still in your inbox.")
                    : "The assistant wasn't sure where it goes. Press and hold to pick an area."
            }
        }
    }
}
