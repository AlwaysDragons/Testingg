import AVFoundation

/// Voice mode's settings (Settings → Assistant → Voice mode, and the gear in voice mode).
enum VoiceSettings {
    /// Read replies aloud in voice mode (on by default).
    static let speakRepliesKey = "voice.speakReplies"
    /// Identifier of the chosen system voice; empty is the best voice for the phone's language.
    static let voiceKey = "voice.identifier"

    static var speakReplies: Bool {
        UserDefaults.standard.object(forKey: speakRepliesKey) as? Bool ?? true
    }

    /// System voices for the phone's language first, then the rest; novelty and Personal Voices left out.
    static func availableVoices() -> [AVSpeechSynthesisVoice] {
        let lang = AVSpeechSynthesisVoice.currentLanguageCode()
        let base = lang.split(separator: "-").first.map(String.init) ?? lang
        let all = AVSpeechSynthesisVoice.speechVoices().filter { v in
            !v.voiceTraits.contains(.isNoveltyVoice) && !v.voiceTraits.contains(.isPersonalVoice)
        }
        return all.filter { $0.language.hasPrefix(base) }
            .sorted { a, b in
                if (a.language == lang) != (b.language == lang) { return a.language == lang }
                if a.quality.rawValue != b.quality.rawValue { return a.quality.rawValue > b.quality.rawValue }
                return a.name < b.name
            }
    }

    /// The chosen voice, or the highest quality one for the phone's language.
    static func voice() -> AVSpeechSynthesisVoice? {
        let id = UserDefaults.standard.string(forKey: voiceKey) ?? ""
        if !id.isEmpty, let v = AVSpeechSynthesisVoice(identifier: id) { return v }
        return availableVoices().first ?? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
    }

    static func qualityLabel(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality {
        case .premium: return "Premium"
        case .enhanced: return "Enhanced"
        default: return "Default"
        }
    }
}

/// Reads text aloud with the system voice. `onFinish` runs when an utterance ends on its own
/// (not after `stop()`), so voice mode knows when to listen again.
@MainActor
final class VoiceSpeaker: NSObject {
    private let synth = AVSpeechSynthesizer()
    private var finish: (@MainActor () -> Void)?
    /// The utterance being spoken: a late "finished" from an earlier one is ignored.
    private var current: ObjectIdentifier?
    private(set) var isSpeaking = false

    override init() {
        super.init()
        synth.delegate = self
    }

    func speak(_ text: String, voice: AVSpeechSynthesisVoice? = VoiceSettings.voice(), onFinish: @escaping @MainActor () -> Void) {
        stop()
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        u.pitchMultiplier = 1
        u.postUtteranceDelay = 0.1
        finish = onFinish
        current = ObjectIdentifier(u)
        isSpeaking = true
        synth.speak(u)
    }

    func stop() {
        finish = nil
        current = nil
        isSpeaking = false
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }

    fileprivate func didFinish(_ id: ObjectIdentifier) {
        guard isSpeaking, id == current else { return }
        isSpeaking = false
        current = nil
        let f = finish
        finish = nil
        f?()
    }
}

extension VoiceSpeaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.didFinish(id) }
    }
}
