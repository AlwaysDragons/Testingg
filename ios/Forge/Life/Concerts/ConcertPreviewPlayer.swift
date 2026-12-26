import AVFoundation
import Foundation
import Observation

/// Plays one 30-second song preview at a time (tap a song chip on the Concerts screen).
/// Starting another preview stops the first; leaving the screen stops it too.
@Observable
@MainActor
final class ConcertPreviewPlayer {
    /// The chip that's playing or paused ("<concert id>#<song index>").
    private(set) var currentKey: String?
    private(set) var isPlaying = false
    /// 0...1 through the preview.
    private(set) var progress: Double = 0
    /// A chip whose preview is being looked up.
    private(set) var loadingKey: String?
    /// A chip that has no preview anywhere (shown dimmed).
    private(set) var missing: Set<String> = []

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    static func key(_ concert: Concert, _ index: Int) -> String { concert.id.uuidString + "#\(index)" }

    func isCurrent(_ key: String) -> Bool { currentKey == key }

    func markLoading(_ key: String?) { loadingKey = key }
    func markMissing(_ key: String) { missing.insert(key); if loadingKey == key { loadingKey = nil } }

    /// Tap on a chip that already has a URL: play, pause or resume it.
    func toggle(key: String, url: URL) {
        if currentKey == key, let player {
            if isPlaying { player.pause(); isPlaying = false } else { activateSession(); player.play(); isPlaying = true }
            return
        }
        stop()
        activateSession()
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        player = p
        currentKey = key
        progress = 0
        loadingKey = nil
        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, let item = self.player?.currentItem else { return }
                let total = item.duration.seconds
                let total30 = total.isFinite && total > 0 ? total : 30
                self.progress = min(1, max(0, time.seconds / total30))
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.stop() }
        }
        p.play()
        isPlaying = true
    }

    func stop() {
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player?.pause()
        player = nil
        let wasActive = currentKey != nil
        currentKey = nil
        isPlaying = false
        progress = 0
        loadingKey = nil
        // Let music the user was listening to before carry on.
        if wasActive { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    /// Plain playback (plays with the silent switch on, pauses other audio while the preview plays).
    private func activateSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [])
        try? s.setActive(true)
    }
}
