import AVFoundation
import Observation
import SwiftUI

/// Reads chat replies aloud: the speaker button under a reply, and (Settings → Assistant → "Read replies aloud",
/// off by default) the reply to a message you sent by holding the mic. Reuses voice mode's `VoiceSpeaker` and its
/// chosen voice (`VoiceSettings.voice()`: your pick, else the best installed voice for the phone's language, premium
/// and enhanced first). Other audio ducks while it talks and comes back when it stops. Voice mode has its own speaker.
@Observable
@MainActor
final class ChatSpeech {
    static let shared = ChatSpeech()
    /// Settings → Assistant → "Read replies aloud" (off by default).
    nonisolated static let readAloudKey = "chat.readRepliesAloud"

    static var readAloud: Bool { UserDefaults.standard.bool(forKey: readAloudKey) }

    /// The reply being read (its button shows Stop).
    private(set) var speakingId: UUID?
    /// The text you sent by holding the mic; its reply is read if "Read replies aloud" is on.
    @ObservationIgnored var spokenMessage: String?
    @ObservationIgnored private let speaker = VoiceSpeaker()
    @ObservationIgnored private var sessionActive = false

    func isSpeaking(_ id: UUID) -> Bool { speakingId == id }

    func toggle(_ m: ChatMessage) {
        if speakingId == m.id { stop() } else { speak(m) }
    }

    func speak(_ m: ChatMessage) {
        let text = Self.speakable(m)
        guard !text.isEmpty else { return }
        activate()
        speakingId = m.id
        let id = m.id
        speaker.speak(text) { [weak self] in self?.finished(id) }
    }

    /// Stops reading (tapping the mic, leaving the chat, voice mode opening).
    func stop() {
        speaker.stop()
        speakingId = nil
        deactivate()
    }

    /// A reply arrived (ChatStore.send): read it when that message was spoken and the setting is on.
    func replyArrived(_ m: ChatMessage, to message: String) {
        let byVoice = Self.sameMessage(spokenMessage, message)
        if byVoice { spokenMessage = nil }
        guard Self.shouldAutoSpeak(byVoice: byVoice, settingOn: Self.readAloud, isError: m.isError) else { return }
        speak(m)
    }

    /// The reply is for the message you spoke (a typed message sent later isn't read out).
    nonisolated static func sameMessage(_ spoken: String?, _ sent: String) -> Bool {
        guard let spoken else { return false }
        return spoken.trimmingCharacters(in: .whitespacesAndNewlines) == sent.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Pure: auto-read only a real reply to a spoken message, with the setting on.
    nonisolated static func shouldAutoSpeak(byVoice: Bool, settingOn: Bool, isError: Bool) -> Bool {
        byVoice && settingOn && !isError
    }

    /// The words to say: the reply without Markdown, sources or the "More" line, plus "tap Confirm" when a change waits.
    static func speakable(_ m: ChatMessage) -> String {
        VoiceText.utterance(reply: m.content, actions: m.actions,
                            hasPendingProposal: m.proposals.contains { $0.state == .pending })
    }

    private func finished(_ id: UUID) {
        guard speakingId == id else { return }
        speakingId = nil
        deactivate()
    }

    private func activate() {
        guard !sessionActive else { return }
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try s.setActive(true)
            sessionActive = true
        } catch {
            sessionActive = false   // still speaks with whatever session is active
        }
    }

    private func deactivate() {
        guard sessionActive else { return }
        sessionActive = false
        // Lets music you were playing come back to full volume.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// The calm line next to the typing dots while a reply is pending: a guess at what the assistant is checking,
/// from the words of your message ("Checking your calendar"). The reply isn't streamed, so this is a hint, not a log.
enum ChatProgress {
    private static let rules: [(pattern: String, line: String)] = [
        (#"\b(e-?mails?|gmail|inbox)\b"#, "Reading your recent emails"),
        (#"\b(lawn ?bros|leads?|quotes?|customers?|mow(ing)?|yards?)\b"#, "Checking Lawn Bros"),
        (#"\b(concerts?|gigs?|artists?|bands?|tickets?|duet)\b"#, "Checking your concerts"),
        (#"\b(packages?|orders?|tracking|deliver(y|ed)|shipping)\b"#, "Checking your packages"),
        (#"\b(workouts?|gym|bench|squats?|deadlifts?|lifts?|lifting|hevy|routines?|pr|prs|sets?|reps?)\b"#, "Looking at your workouts"),
        (#"\b(remind(er|ers)?|to-?dos?|tasks?|overdue)\b"#, "Checking your reminders"),
        (#"\b(calendar|schedule|events?|meetings?|free|busy|shifts?|ymca|tomorrow|tonight|weekend|next week|plan)\b"#, "Checking your calendar"),
        (#"(\$|\b(spen[dt]|spending|budget|money|expenses?|paid|pay|paycheck|bills?|subscriptions?)\b)"#, "Checking your money"),
        (#"\b(steps|sleep|weight|water|protein|calories|meals?|hrv|heart rate|health)\b"#, "Checking your health data"),
        (#"\b(journal|diary)\b"#, "Opening your journal"),
        (#"\b(friends?|birthdays?|hang ?out|called|texted)\b"#, "Checking your people"),
        (#"\b(charts?|graphs?|trends?|progress|compare)\b"#, "Pulling the numbers"),
    ]

    /// Nil when nothing in the message points anywhere (the dots say "Thinking").
    static func hint(for message: String?) -> String? {
        guard let text = message?.lowercased(), !text.isEmpty else { return nil }
        for r in rules where text.range(of: r.pattern, options: .regularExpression) != nil { return r.line }
        return nil
    }

    /// What the line says `seconds` after sending: nothing at first, then the hint (or "Thinking"), then "Still working on it".
    static func line(hint: String?, seconds: Double) -> String? {
        if seconds < 1 { return nil }
        if seconds > 12 { return "Still working on it" }
        return hint ?? "Thinking"
    }
}

/// The speaker under a reply: tap to hear it, tap again to stop.
struct ChatSpeakButton: View {
    let message: ChatMessage
    private var speech: ChatSpeech { ChatSpeech.shared }

    var body: some View {
        let on = speech.isSpeaking(message.id)
        Button {
            DS.Haptics.selection()
            speech.toggle(message)
        } label: {
            Image(systemName: on ? "stop.circle" : "speaker.wave.2")
                .font(DS.Typo.caption.weight(.semibold))
                .foregroundStyle(on ? DS.Palette.accent : DS.Palette.tertiary)
                .contentTransition(.symbolEffect(.replace))
                .frame(minWidth: DS.Layout.minTouch, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Stop reading" : "Read aloud")
    }
}

/// The charts a reply carried, one under another.
struct ChatReplyCharts: View {
    let charts: [ChatChartSpec]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            ForEach(Array(charts.enumerated()), id: \.offset) { _, c in
                ChatChartView(spec: c)
            }
        }
    }
}

/// Follow-up chips the assistant suggested (`follow_ups` in the reply). Pure.
enum ChatFollowUps {
    /// Trimmed, each once (case-insensitive), at most 3, none longer than 60 characters.
    static func cleaned(_ list: [String]?) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in list ?? [] {
            let s = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !s.isEmpty, s.count <= 60, seen.insert(s.lowercased()).inserted else { continue }
            out.append(s)
            if out.count == 3 { break }
        }
        return out
    }

    /// What the chips under the last reply start from: the assistant's own follow-ups when it gave some, else the
    /// app's suggestions (`ChatTimeline.followUps` then adds "More" and leaves out what you just asked).
    static func base(server: [String], fallback: [String]) -> [String] {
        server.isEmpty ? fallback : server
    }
}
