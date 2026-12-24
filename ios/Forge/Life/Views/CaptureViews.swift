import AVFoundation
import Speech
import SwiftUI

/// One-tap capture, now the quick add for everything: type or dictate, see a preview of what it will
/// create (kind, area, date), save, and undo. Unclear text still goes to the assistant's capture flow.
struct CaptureSheet: View {
    var body: some View { QuickAddSheet() }
}

/// On-device dictation with the Speech framework. Permission is asked on first use.
@Observable
@MainActor
final class Dictation {
    private(set) var isRecording = false
    private(set) var used = false
    private(set) var error: String?
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private let recognizer = SFSpeechRecognizer()
    @ObservationIgnored private var tapInstalled = false

    func toggle(onText: @escaping @MainActor (String) -> Void) async {
        if isRecording { stop(); return }
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        let mic = await AVAudioApplication.requestRecordPermission()
        guard speech == .authorized, mic, let recognizer, recognizer.isAvailable else {
            error = "Allow speech recognition and the microphone in Settings to dictate."
            return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.record, mode: .measurement, options: .duckOthers)
            try AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
            request = req
            let input = engine.inputNode
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in req.append(buffer) }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            isRecording = true
            used = true
            error = nil
            task = recognizer.recognitionTask(with: req) { [weak self] result, err in
                let text = result?.bestTranscription.formattedString
                let final = result?.isFinal ?? false
                Task { @MainActor in
                    if let text { onText(text) }
                    if err != nil || final { self?.stop() }
                }
            }
        } catch {
            self.error = "Dictation isn't available right now."
            stop()
        }
    }

    func stop() {
        guard isRecording || task != nil || tapInstalled else { return }
        engine.stop()
        // Remove the tap even when start failed, or the next installTap crashes.
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Captures waiting to be sorted, and recently sorted ones (with undo).
struct InboxView: View {
    @Environment(CaptureStore.self) private var captures
    @Environment(LifeStore.self) private var store
    @State private var sorting: UUID?

    var body: some View {
        List {
            if captures.inbox.isEmpty && captures.recent.isEmpty {
                Section { EmptyState(symbol: "tray", title: "Inbox is empty", message: "Captures that couldn't be sorted wait here.") }
                    .listRowBackground(DS.Palette.surface)
            }
            if !captures.inbox.isEmpty {
                Section {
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
                        }
                        .swipeActions(edge: .leading) {
                            Button("Sort", systemImage: "sparkle") { file(c, in: nil, haptic: false) }
                                .tint(DS.Palette.accent)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) { Task { await captures.delete(c) } }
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

    /// Files a capture: with an area, the assistant puts it there; without one, it picks.
    private func file(_ c: Capture, in area: String?, haptic: Bool = true) {
        guard sorting == nil else { return }
        sorting = c.id
        Task {
            _ = await captures.sort(c, area: area)
            await store.reloadAll()
            sorting = nil
            if haptic { DS.Haptics.success() }
        }
    }
}
