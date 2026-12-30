import SwiftUI
import UIKit

// Pieces shared by the Concerts list and the artist page: artwork, song chips, "Open in" menus, Yes / No buttons,
// the now-playing bar and the screen lifecycle that stops previews when you leave.

// MARK: - Actions

/// Opens a music link. Universal links (open.spotify.com, music.youtube.com, music.apple.com) open the app when
/// it's installed, else the website.
@MainActor
enum ConcertMusicOpener {
    static func open(_ url: URL) {
        DS.Haptics.tap()
        UIApplication.shared.open(url)
    }
}

@MainActor
enum ConcertPlayback {
    /// A song Duet sent: play / pause, looking the preview up first when needed.
    static func playSong(_ c: Concert, _ index: Int, artworkURL: String?) {
        let player = ConcertPreviewPlayer.shared
        let key = ConcertPreviewPlayer.key(c, index)
        if player.isCurrent(key) { player.togglePlayPause(); return }
        guard c.songs.indices.contains(index) else { return }
        let title = c.songs[index].title
        let artist = c.artist
        Task {
            if let url = await ConcertsStore.shared.previewURL(for: c, songIndex: index) {
                player.toggle(key: key, url: url, artist: artist, title: title, artworkURL: artworkURL)
            } else {
                DS.Haptics.warning()   // the chip turns into "Open in…"
            }
        }
    }

    /// One of an artist's top songs.
    static func playTrack(_ t: ArtistTrack, artist: String) {
        let player = ConcertPreviewPlayer.shared
        let key = ConcertPreviewPlayer.key(artist: artist, track: t)
        if player.isCurrent(key) { player.togglePlayPause(); return }
        guard ConcertPreviewExpiry.isUsable(t.previewURL), let s = t.previewURL, let url = URL(string: s) else {
            // An expired link: fetch the artist again (fresh links), then the tap works.
            Task { await ConcertsStore.shared.artists.load(artist, force: true) }
            return
        }
        player.toggle(key: key, url: url, artist: artist, title: t.title, artworkURL: t.artworkURL)
    }

    static func trackMode(_ t: ArtistTrack, artist: String) -> ConcertChipMode {
        let key = ConcertPreviewPlayer.key(artist: artist, track: t)
        return ConcertChipMode.mode(previewURL: t.previewURL, isLookingUp: ConcertsStore.shared.artists.isFetching(artist),
                                    lookupFailed: true, playbackFailed: ConcertPreviewPlayer.shared.failed.contains(key))
    }

    /// "Play preview of Too Sweet by Hozier".
    static func accessibilityLabel(_ mode: ConcertChipMode, title: String, artist: String, playing: Bool) -> String {
        switch mode {
        case .play: return "\(playing ? "Pause" : "Play") preview of \(title) by \(artist)"
        case .loading: return "Finding a preview of \(title) by \(artist)"
        case .open: return "\(title) by \(artist), no preview. Open in a music app"
        }
    }
}

@MainActor
enum ConcertDecisions {
    /// Yes / No / back to pending, with Undo in the bottom bar.
    static func decide(_ c: Concert, _ d: ConcertDecision, undo: WidgetUndo) {
        DS.Haptics.tap()
        let store = ConcertsStore.shared
        Task {
            guard let old = await store.decide(c, d) else { return }
            let message: String
            switch d {
            case .yes: message = "Yes to \(c.artist)"
            case .no: message = "No to \(c.artist)"
            case .pending: message = "\(c.artist) back to pending"
            }
            undo.show(message) { await store.restore(c, decision: old.decision, at: old.at) }
        }
    }
}

// MARK: - Artwork

/// A square (or round) remote image with a quiet placeholder. Decorative for VoiceOver.
struct ConcertArtwork: View {
    let url: String?
    var size: CGFloat
    var circle = false
    var symbol = "music.note"

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: circle ? size / 2 : max(6, size * 0.18), style: .continuous)
        ZStack {
            shape.fill(DS.Palette.raised)
            Image(systemName: symbol)
                .font(.system(size: max(10, size * 0.36), weight: DS.symbolWeight))
                .foregroundStyle(DS.Palette.tertiary)
            if let s = url, let u = URL(string: s) {
                AsyncImage(url: u) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Color.clear
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .accessibilityHidden(true)
    }
}

// MARK: - Open in…

/// "Open in Spotify / YouTube Music / Apple Music" menu items for a song (title) or the artist (no title).
struct ConcertOpenInButtons: View {
    let artist: String
    var title: String? = nil
    var spotifyTrackId: String? = nil
    var appleMusicURL: String? = nil

    var body: some View {
        ForEach(ConcertMusicService.allCases) { service in
            if let url = ConcertMusicLinks.url(service, artist: artist, title: title, spotifyTrackId: spotifyTrackId, appleMusic: appleMusicURL) {
                Button {
                    ConcertMusicOpener.open(url)
                } label: {
                    Label("Open in \(service.title)", systemImage: service.symbol)
                }
            }
        }
    }
}

// MARK: - Song chip

/// A song chip: tap to play its 30-second preview, tap again to pause, with progress while it plays. With no
/// preview anywhere it shows an arrow and opens a music app instead (never a dead tap). Long-press: Open in….
@MainActor
struct ConcertSongChip: View {
    let artist: String
    let title: String
    let key: String
    let mode: ConcertChipMode
    var spotifyTrackId: String? = nil
    var appleMusicURL: String? = nil
    let accent: Color
    let play: () -> Void

    private var player: ConcertPreviewPlayer { .shared }

    var body: some View {
        let current = player.isCurrent(key)
        let playing = player.isPlayingKey(key)
        Group {
            if mode == .open {
                Menu {
                    ConcertOpenInButtons(artist: artist, title: title, spotifyTrackId: spotifyTrackId, appleMusicURL: appleMusicURL)
                } label: {
                    label(symbol: "arrow.up.right", current: false)
                }
            } else {
                Button(action: play) {
                    label(symbol: playing ? "pause.fill" : "play.fill", current: current)
                }
                .buttonStyle(.borderless)
                .disabled(mode == .loading)
                .contextMenu {
                    ConcertOpenInButtons(artist: artist, title: title, spotifyTrackId: spotifyTrackId, appleMusicURL: appleMusicURL)
                }
            }
        }
        .accessibilityLabel(ConcertPlayback.accessibilityLabel(mode, title: title, artist: artist, playing: playing))
    }

    private func label(symbol: String, current: Bool) -> some View {
        HStack(spacing: DS.Space.xs) {
            if mode == .loading {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: symbol).imageScale(.small)
            }
            Text(title).lineLimit(1)
        }
        .font(DS.Typo.caption.weight(.medium))
        .foregroundStyle(mode == .open ? DS.Palette.secondary : (current ? accent : DS.Palette.primary))
        .padding(.horizontal, DS.Space.sm)
        .frame(minHeight: 32)
        .background {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.Palette.raised)
                    if current {
                        Capsule().fill(accent.opacity(0.18)).frame(width: max(0, geo.size.width * player.progress))
                    }
                }
            }
        }
        .clipShape(Capsule())
        .contentShape(Capsule())
    }
}

// MARK: - Yes / No

/// The two decision buttons. Borderless with their own look, so a tap hits only the button, not the list row.
struct ConcertDecisionButtons: View {
    let concert: Concert
    let accent: Color
    let decide: (ConcertDecision) -> Void

    var body: some View {
        HStack(spacing: DS.Space.s) {
            button("No", "xmark", filled: false) { decide(.no) }
            button("Yes", "checkmark", filled: true) { decide(.yes) }
        }
    }

    private func button(_ title: String, _ symbol: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(DS.Typo.secondary.weight(.semibold))
                .foregroundStyle(filled ? Color.white : DS.Palette.primary)
                .frame(maxWidth: .infinity, minHeight: DS.Layout.minTouch)
                .background(filled ? accent : DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(title) to \(concert.artist)")
    }
}

// MARK: - Now playing

/// The bar at the bottom of the Concerts screens while a preview plays or is paused: song, artist, play/pause,
/// close, and a thin progress line.
@MainActor
struct ConcertNowPlayingBar: View {
    var accent: Color = DS.Palette.accent
    private var player: ConcertPreviewPlayer { .shared }

    var body: some View {
        if let np = player.nowPlaying {
            HStack(spacing: DS.Space.sm) {
                ConcertArtwork(url: np.artworkURL, size: 40)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(np.title).font(DS.Typo.bodyEmphasis).dsLineLimit(1)
                    Text(np.artist).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Now playing: \(np.title) by \(np.artist)")
                Spacer(minLength: DS.Space.s)
                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(DS.Typo.headline)
                        .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(player.isPlaying ? "Pause" : "Play") preview of \(np.title) by \(np.artist)")
                if !player.upNext.isEmpty {
                    // "Play all": skip to the next song.
                    Button {
                        player.playNext()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(DS.Typo.secondary.weight(.semibold))
                            .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Next song, \(player.upNext.first?.title ?? "")")
                }
                Button {
                    player.stop()
                } label: {
                    Image(systemName: "xmark")
                        .font(DS.Typo.secondary.weight(.semibold))
                        .foregroundStyle(DS.Palette.secondary)
                        .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop preview")
            }
            .padding(.leading, DS.Space.s)
            .padding(.vertical, DS.Space.xs)
            .background(DS.Palette.raised)
            .overlay(alignment: .bottomLeading) {
                GeometryReader { geo in
                    Capsule().fill(accent)
                        .frame(width: max(0, geo.size.width * player.progress), height: 3)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .padding(.horizontal, DS.Space.m)
            .padding(.bottom, DS.Space.s)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - Screen lifecycle

extension View {
    /// Every Concerts screen: previews stop once you've left all of them, and when the app goes to the background.
    func concertsScreen() -> some View { modifier(ConcertsScreenLifecycle()) }
}

@MainActor
private struct ConcertsScreenLifecycle: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { ConcertPreviewPlayer.shared.enterScreen(id) }
            .onDisappear { ConcertPreviewPlayer.shared.leaveScreen(id) }
            .onChange(of: phase) { _, p in
                if p == .background { ConcertPreviewPlayer.shared.stop() }
            }
    }
}
