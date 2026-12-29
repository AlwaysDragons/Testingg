import AVFoundation
import Foundation
import Observation

/// Plays one 30-second song preview at a time, for the Concerts list and the artist pages alike (one shared
/// player, so starting a song anywhere stops the other). Stops when you leave the Concerts screens or the app goes
/// to the background. The audio session is only active while a preview plays, then handed back so your own music
/// resumes.
@Observable
@MainActor
final class ConcertPreviewPlayer {
    static let shared = ConcertPreviewPlayer()

    /// What the now-playing bar shows.
    struct NowPlaying: Equatable, Sendable {
        let key: String
        let artist: String
        let title: String
        let artworkURL: String?
    }

    /// The song that's playing or paused (see `key` functions).
    private(set) var currentKey: String?
    private(set) var nowPlaying: NowPlaying?
    private(set) var isPlaying = false
    /// 0...1 through the preview.
    private(set) var progress: Double = 0
    /// A song whose preview is being looked up.
    private(set) var loadingKey: String?
    /// Songs whose preview link didn't play (expired or gone); their chip offers Spotify / YouTube Music instead.
    private(set) var failed: Set<String> = []

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var screens: Set<UUID> = []
    @ObservationIgnored private var sessionActive = false

    // MARK: Keys

    /// One of the 1–3 songs Duet sent with a show.
    static func key(_ concert: Concert, _ index: Int) -> String { concert.id.uuidString + "#\(index)" }
    /// One of an artist's top songs (artist page, or a row's "Top songs" when Duet sent none).
    static func key(artist: String, track: ArtistTrack) -> String { "artist:" + ConcertText.key(artist) + "#" + track.id }

    func isCurrent(_ key: String) -> Bool { currentKey == key }
    func isPlayingKey(_ key: String) -> Bool { currentKey == key && isPlaying }

    func markLoading(_ key: String?) { loadingKey = key }
    func clearFailed() { failed = [] }
    func clearFailed(_ key: String) { failed.remove(key) }

    // MARK: Playback

    /// Tap on a song: play it, or pause / resume it when it's the current one.
    func toggle(key: String, url: URL, artist: String, title: String, artworkURL: String? = nil) {
        if currentKey == key, player != nil {
            togglePlayPause()
            return
        }
        stop()
        activateSession()
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        player = p
        currentKey = key
        nowPlaying = NowPlaying(key: key, artist: artist, title: title, artworkURL: artworkURL)
        progress = 0
        loadingKey = nil
        failed.remove(key)
        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor [weak self] in
                guard let self, let item = self.player?.currentItem else { return }
                let total = item.duration.seconds
                let length = total.isFinite && total > 0 ? total : 30
                self.progress = min(1, max(0, seconds / length))
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.stop() }
        }
        // An expired or missing preview link fails here; the chip then offers the music apps instead.
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor [weak self] in self?.playbackFailed(key) }
        }
        p.play()
        isPlaying = true
    }

    /// The now-playing bar's button.
    func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            deactivateSession()
        } else {
            activateSession()
            player.play()
            isPlaying = true
        }
    }

    func stop() {
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        statusObservation?.invalidate()
        statusObservation = nil
        player?.pause()
        player = nil
        currentKey = nil
        nowPlaying = nil
        isPlaying = false
        progress = 0
        loadingKey = nil
        deactivateSession()
    }

    private func playbackFailed(_ key: String) {
        guard currentKey == key else { return }
        stop()
        failed.insert(key)
    }

    // MARK: Leaving the Concerts screens

    /// Each Concerts screen (list, artist page) calls this on appear (idempotent per screen)...
    func enterScreen(_ id: UUID) { screens.insert(id) }

    /// ...and this on disappear. When none is left (after a moment, so pushing the artist page doesn't count as
    /// leaving), playback stops.
    func leaveScreen(_ id: UUID) {
        screens.remove(id)
        guard screens.isEmpty else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self, self.screens.isEmpty else { return }
            self.stop()
        }
    }

    // MARK: Audio session

    /// `.playback` only while a preview plays (so it's heard with the silent switch on, like any music app).
    private func activateSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [])
        try? s.setActive(true)
        sessionActive = true
    }

    /// Hands audio back so whatever the user was listening to resumes.
    private func deactivateSession() {
        guard sessionActive else { return }
        sessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
