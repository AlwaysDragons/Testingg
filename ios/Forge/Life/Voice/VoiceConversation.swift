import AVFoundation
import Foundation
import Observation

/// Voice mode: listen → you stop talking (~1.2 s of quiet) → send through `ChatStore.send` (same thread,
/// tools and proposals as typing) → read the reply aloud → listen again. The mic is off while it speaks,
/// so it never hears itself. A reply with a change waiting for Confirm pauses the loop on Confirm / Cancel.
@Observable
@MainActor
final class VoiceConversation {
    enum Phase: Equatable {
        case starting
        /// Waiting for you to tap the orb (nothing heard for a while, or after an error).
        case idle
        case listening
        case thinking
        case speaking
        /// A Hevy, Calendar or Lawn Bros change waits for Confirm / Cancel.
        case confirming
        /// Mic or speech recognition is off, or recognition isn't available.
        case blocked(String)
    }

    private(set) var phase: Phase = .starting
    /// What you're saying (live) or last said.
    private(set) var heard = ""
    /// The last reply, as spoken text.
    private(set) var replyText = ""
    /// Mic loudness 0...1 while listening, a gentle pulse while speaking.
    private(set) var level: Double = 0
    /// The reply whose proposals are waiting (shown as cards with Confirm / Cancel).
    private(set) var proposalMessageId: UUID?
    /// One-line status under the orb ("Couldn't hear that" ...).
    private(set) var note: String?

    @ObservationIgnored private let chat: ChatStore
    @ObservationIgnored private let input = SpeechInput()
    @ObservationIgnored private let speaker = VoiceSpeaker()
    @ObservationIgnored private var detector = EndOfSpeechDetector(startedAt: Date())
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var sendTask: Task<Void, Never>?
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var sessionActive = false

    init(chat: ChatStore) { self.chat = chat }

    /// Pending proposals of the reply in `proposalMessageId`.
    var pendingProposals: [ProposedAction] {
        guard let id = proposalMessageId, let m = chat.messages.first(where: { $0.id == id }) else { return [] }
        return m.proposals.filter { p -> Bool in
            switch p.state {
            case .pending, .failed: return true
            default: return false
            }
        }
    }

    var proposalMessage: ChatMessage? {
        guard let id = proposalMessageId else { return nil }
        return chat.messages.first { $0.id == id }
    }

    // MARK: Lifecycle

    func open() async {
        guard !isOpen else { return }
        isOpen = true
        phase = .starting
        if let problem = await SpeechInput.permissionProblem() {
            phase = .blocked(problem)
            return
        }
        guard input.isAvailable else {
            phase = .blocked("Speech recognition isn't available right now. Check your connection or try again later.")
            return
        }
        guard activateSession() else {
            phase = .blocked("The microphone is busy. End the call or recording that's using it, then try again.")
            return
        }
        startMeter()
        listen()
    }

    /// Leaves voice mode. A reply still on its way is saved to the chat; it just isn't read out.
    func close() {
        isOpen = false
        input.cancel()
        speaker.stop()
        meterTask?.cancel()
        meterTask = nil
        if sessionActive {
            sessionActive = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func activateSession() -> Bool {
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers])
            try s.setActive(true, options: .notifyOthersOnDeactivation)
            sessionActive = true
            return true
        } catch {
            return false
        }
    }

    // MARK: Orb

    /// Tap the orb: interrupt speaking, finish talking now, or start listening again.
    func tapOrb() {
        switch phase {
        case .speaking:
            speaker.stop()
            listen()
        case .listening:
            Task { await endTurn() }
        case .idle:
            listen()
        case .starting, .thinking, .confirming, .blocked:
            break
        }
    }

    // MARK: Listening

    private func listen() {
        guard isOpen else { return }
        speaker.stop()
        note = nil
        heard = ""
        detector = EndOfSpeechDetector(startedAt: Date())
        do {
            try input.start(onText: { [weak self] text in
                guard let self else { return }
                self.heard = text
                self.detector.transcript(text, at: Date())
            }, onEnd: { [weak self] in
                // The recognizer stopped on its own (its time limit, or an error): send what it heard.
                guard let self, self.phase == .listening else { return }
                Task { await self.endTurn() }
            })
            phase = .listening
        } catch {
            phase = .idle
            note = "Couldn't start listening. Tap to try again."
        }
    }

    /// You stopped talking (or tapped): send what was heard.
    private func endTurn() async {
        guard phase == .listening else { return }
        phase = .thinking
        let text = await input.finish(timeout: 0.6).trimmingCharacters(in: .whitespacesAndNewlines)
        guard isOpen else { return }
        guard !text.isEmpty else {
            phase = .idle
            note = "Didn't catch that. Tap to talk."
            return
        }
        heard = text
        send(text)
    }

    /// Checks for the end of your turn a few times a second and drives the orb.
    private func startMeter() {
        meterTask?.cancel()
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(80))
                guard let self else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        switch phase {
        case .listening:
            let rms = input.levels.get()
            let now = Date()
            detector.level(rms: rms, at: now)
            level = level * 0.5 + VoiceText.meterLevel(rms: rms) * 0.5
            switch detector.decision(at: now) {
            case .keepListening: break
            case .endOfSpeech: Task { await endTurn() }
            case .noSpeech:
                input.cancel()
                phase = .idle
                note = "Tap to talk."
            }
        case .speaking:
            // No mic while speaking; a soft pulse shows the voice.
            let t = Date().timeIntervalSinceReferenceDate
            level = 0.35 + 0.2 * sin(t * 6)
        default:
            level = level * 0.6
        }
    }

    // MARK: Sending and speaking

    private func send(_ text: String) {
        guard !chat.isSending else {
            phase = .idle
            note = "Still answering your last message. Tap to talk when it's done."
            return
        }
        phase = .thinking
        let sentAt = Date()
        sendTask = Task { [weak self] in
            guard let self else { return }
            await self.chat.send(text)
            self.replied(since: sentAt)
        }
    }

    private func replied(since sentAt: Date) {
        guard isOpen else { return }
        // The reply this turn added (local line, or the saved row after a reload).
        guard let reply = chat.messages.last, reply.role == "assistant", reply.createdAt >= sentAt.addingTimeInterval(-1) else {
            listen()
            return
        }
        let waiting = reply.proposals.contains { $0.state == .pending }
        proposalMessageId = waiting ? reply.id : nil
        let said = VoiceText.utterance(reply: reply.content, actions: reply.actions, hasPendingProposal: waiting)
        replyText = said
        speakThen(said) { [weak self] in
            guard let self else { return }
            if waiting { self.phase = .confirming } else { self.listen() }
        }
    }

    /// Speaks (when "Speak replies" is on), then runs `next`.
    private func speakThen(_ text: String, next: @escaping @MainActor () -> Void) {
        guard isOpen else { return }
        input.cancel()   // the mic is off while it talks, so it doesn't hear itself
        guard VoiceSettings.speakReplies, !text.isEmpty else {
            next()
            return
        }
        phase = .speaking
        speaker.speak(text, onFinish: next)
    }

    // MARK: Proposals

    func confirm(_ proposal: ProposedAction) {
        guard let id = proposalMessageId else { return }
        speaker.stop()
        phase = .confirming
        Task { [weak self] in
            guard let self else { return }
            let ok = await self.chat.confirm(id, proposal.id)
            self.afterDecision(said: ok ? self.doneLine(id, proposal.id) : "That didn't work. The reason is on the card.")
        }
    }

    func cancel(_ proposal: ProposedAction) {
        guard let id = proposalMessageId else { return }
        speaker.stop()
        chat.cancel(id, proposal.id)
        afterDecision(said: pendingProposals.isEmpty ? "Okay, I left it as it is." : nil)
    }

    /// Keep talking without deciding: the change stays in the chat with its Confirm button.
    func skipProposals() {
        proposalMessageId = nil
        listen()
    }

    private func doneLine(_ messageId: UUID, _ proposalId: String) -> String {
        let p = chat.messages.first(where: { $0.id == messageId })?.proposals.first { $0.id == proposalId }
        if case .done(let message)? = p?.state, !message.isEmpty { return VoiceText.spoken(message) }
        return "Done."
    }

    private func afterDecision(said: String?) {
        guard isOpen else { return }
        if !pendingProposals.isEmpty {
            // Failed or still waiting: stay on the cards (a failure shows its reason there).
            if let said { replyText = said; speakThen(said) { [weak self] in self?.phase = .confirming } }
            return
        }
        proposalMessageId = nil
        if let said {
            replyText = said
            speakThen(said) { [weak self] in self?.listen() }
        } else {
            listen()
        }
    }
}
