import AVFoundation
import Speech

/// The mic's latest loudness (RMS), written on the audio thread and read on the main thread.
final class AudioLevelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Float = 0
    func set(_ v: Float) { lock.lock(); value = v; lock.unlock() }
    func get() -> Float { lock.lock(); defer { lock.unlock() }; return value }
}

enum SpeechInputError: Error { case unavailable }

/// On-device speech to text with the Speech framework: one listening turn at a time, partial results,
/// and a loudness meter. Shared by `Dictation` (capture and the chat composer) and voice mode.
/// It doesn't touch the audio session: the caller sets it up (record for dictation, play-and-record
/// for voice mode) so the two never fight over it.
@MainActor
final class SpeechInput {
    private let recognizer = SFSpeechRecognizer()
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false
    /// Bumped on every start and cancel, so a late callback from an old turn is ignored.
    private var generation = 0
    private var gotFinal = false
    private(set) var isRunning = false
    /// Best transcript so far for this turn.
    private(set) var text = ""
    let levels = AudioLevelBox()

    var isAvailable: Bool { recognizer?.isAvailable ?? false }

    /// Asks for speech recognition and the microphone (only the first time). Returns what's missing, or nil.
    static func permissionProblem() async -> String? {
        let speech = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        guard speech == .authorized else {
            return "Speech recognition is off for Forge. Turn it on in Settings → Privacy & Security → Speech Recognition."
        }
        let mic = await AVAudioApplication.requestRecordPermission()
        guard mic else { return "The microphone is off for Forge. Turn it on in Settings → Privacy & Security → Microphone." }
        return nil
    }

    /// Starts a turn. `onText` gets each partial transcript; `onEnd` runs once when the recognizer
    /// finishes on its own (final result or error), not after `cancel()`.
    func start(onText: @escaping @MainActor (String) -> Void, onEnd: @escaping @MainActor () -> Void) throws {
        cancel()
        guard let recognizer, recognizer.isAvailable else { throw SpeechInputError.unavailable }
        generation += 1
        let gen = generation
        let engine = AVAudioEngine()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw SpeechInputError.unavailable }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tapBlock(req, levels))
        self.engine = engine
        tapInstalled = true
        request = req
        text = ""
        gotFinal = false
        levels.set(0)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            cancel()
            throw error
        }
        isRunning = true
        task = recognizer.recognitionTask(with: req) { [weak self] result, err in
            let t = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            Task { @MainActor in
                guard let self, self.generation == gen else { return }
                if let t {
                    self.text = t
                    onText(t)
                }
                if final || err != nil {
                    self.gotFinal = true
                    self.teardown()
                    onEnd()
                }
            }
        }
    }

    /// Stops the mic and waits briefly for the recognizer's final words, then returns the transcript.
    func finish(timeout: Double = 0.8) async -> String {
        guard isRunning else { return text }
        let gen = generation
        stopAudio()
        request?.endAudio()
        let deadline = Date().addingTimeInterval(timeout)
        while !gotFinal, generation == gen, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        let out = text
        if generation == gen { cancel() }
        return out
    }

    /// Stops at once and drops anything still coming.
    func cancel() {
        generation += 1
        teardown()
    }

    private func stopAudio() {
        engine?.stop()
        // Remove the tap even when start failed, or the next installTap crashes.
        if tapInstalled { engine?.inputNode.removeTap(onBus: 0); tapInstalled = false }
    }

    private func teardown() {
        stopAudio()
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        engine = nil
        isRunning = false
        levels.set(0)
    }

    /// Built outside the main actor: the tap runs on the audio thread.
    nonisolated private static func tapBlock(_ req: SFSpeechAudioBufferRecognitionRequest, _ levels: AudioLevelBox) -> AVAudioNodeTapBlock {
        return { buffer, _ in
            req.append(buffer)
            levels.set(SpeechInput.rms(buffer))
        }
    }

    nonisolated static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        let samples = data[0]
        var sum: Float = 0
        for i in 0..<n { sum += samples[i] * samples[i] }
        return (sum / Float(n)).squareRoot()
    }
}
