import SwiftUI

// The artist page (tap an artist on the Concerts list): photo, name, genre and fans, the show(s) with Yes / No,
// and their top 10 songs with 30-second previews and Open in Spotify / YouTube Music / Apple Music.
// Artist info comes from Deezer and iTunes (ConcertArtists, cached a week); nothing here is saved to the database
// except a Yes / No.

struct ConcertArtistRoute: Hashable, Identifiable {
    let artist: String
    var id: String { artist }
}

@MainActor
struct ConcertArtistView: View {
    let artist: String
    let undo: WidgetUndo

    @ScaledMetric(relativeTo: .largeTitle) private var photoSize: CGFloat = 160
    private var store: ConcertsStore { .shared }
    private var artists: ConcertArtists { ConcertsStore.shared.artists }
    private var player: ConcertPreviewPlayer { .shared }
    private let accent = DS.Palette.accent

    var body: some View {
        let profile = artists.profile(artist)
        let shows = ConcertSections.shows(for: artist, in: store.concerts)
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                header(profile, shows: shows)
                if !shows.isEmpty { showsSection(shows) }
                songsSection(profile)
                Text("Previews and photos from Deezer and Apple Music.")
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.top, DS.Space.s)
        }
        .dsScreen()
        .navigationTitle(profile?.name ?? artist)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await artists.load(artist, force: true) }
        .task { await artists.load(artist) }
        .concertsScreen()
        .dsBottomDock(isPresented: undo.pending != nil || player.nowPlaying != nil) {
            VStack(spacing: 0) {
                WidgetUndoBar(undo: undo)
                ConcertNowPlayingBar(accent: accent)
            }
        }
        .animation(DS.Motion.spring, value: player.nowPlaying)
        .animation(DS.Motion.spring, value: undo.pending?.id)
    }

    // MARK: Header

    private func header(_ profile: ArtistProfile?, shows: [Concert]) -> some View {
        VStack(spacing: DS.Space.sm) {
            ConcertArtwork(url: profile?.pictureURL, size: photoSize, circle: true, symbol: "music.mic")
            Text(profile?.name ?? artist)
                .font(DS.Typo.title)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let line = detailLine(profile, shows: shows) {
                Text(line).font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary).multilineTextAlignment(.center)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.s) { artistLinks(profile) }
                VStack(spacing: DS.Space.s) { artistLinks(profile) }
            }
            .padding(.top, DS.Space.xs)
        }
        .frame(maxWidth: .infinity)
    }

    /// "Indie folk · 2.1M fans on Deezer".
    private func detailLine(_ profile: ArtistProfile?, shows: [Concert]) -> String? {
        var parts: [String] = []
        let genre = shows.lazy.compactMap { $0.genre?.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? profile?.genre
        if let genre { parts.append(genre.prefix(1).uppercased() + genre.dropFirst()) }
        if let fans = profile?.fans, fans > 0 {
            parts.append("\(fans.formatted(.number.notation(.compactName))) \(fans == 1 ? "fan" : "fans") on Deezer")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder private func artistLinks(_ profile: ArtistProfile?) -> some View {
        ForEach(ConcertMusicService.allCases) { service in
            if let url = ConcertMusicLinks.url(service, artist: profile?.name ?? artist, appleMusic: profile?.appleMusicURL) {
                Button {
                    ConcertMusicOpener.open(url)
                } label: {
                    Label(service.title, systemImage: service.symbol).lineLimit(1)
                }
                .buttonStyle(.dsSecondary(nil, size: .small))
                .accessibilityLabel("Open \(profile?.name ?? artist) in \(service.title)")
            }
        }
    }

    // MARK: Shows

    private func showsSection(_ shows: [Concert]) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            SectionHeader(title: shows.count == 1 ? "Show" : "Shows")
            ForEach(shows) { c in
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            Text(c.venue).font(DS.Typo.bodyEmphasis).dsLineLimit(2)
                            Text([ConcertFormat.day(c.showDate), ConcertFormat.time(c.showTime), c.city].compactMap { $0 }.joined(separator: " · "))
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                        }
                        Spacer(minLength: DS.Space.s)
                        status(c)
                    }
                    if c.decision == .pending && c.showDate >= store.today {
                        ConcertDecisionButtons(concert: c, accent: accent) { ConcertDecisions.decide(c, $0, undo: undo) }
                    } else if c.showDate >= store.today {
                        Menu {
                            if c.decision != .yes { Button("Yes", systemImage: "checkmark") { ConcertDecisions.decide(c, .yes, undo: undo) } }
                            if c.decision != .no { Button("No", systemImage: "xmark") { ConcertDecisions.decide(c, .no, undo: undo) } }
                            Button("Back to pending", systemImage: "arrow.uturn.backward") { ConcertDecisions.decide(c, .pending, undo: undo) }
                        } label: {
                            Label("Change answer", systemImage: "arrow.triangle.2.circlepath")
                                .font(DS.Typo.secondary)
                                .frame(minHeight: DS.Layout.minTouch)
                        }
                    }
                }
                .dsCard()
            }
        }
    }

    @ViewBuilder private func status(_ c: Concert) -> some View {
        switch c.decision {
        case .yes: DSChip("Going", symbol: "checkmark", color: DS.Palette.positive)
        case .no: DSChip("Not going", color: DS.Palette.secondary)
        case .pending: if c.recommended { DSChip("Recommended", symbol: "star.fill", color: accent) }
        }
    }

    // MARK: Top songs

    @ViewBuilder private func songsSection(_ profile: ArtistProfile?) -> some View {
        let queue = ConcertQueuedPreview.queue(Array((profile?.tracks ?? []).prefix(10)), artist: artist)
        let artistKey = ConcertText.key(artist)
        let playingAll = player.queueArtist == artistKey && player.nowPlaying != nil
        VStack(alignment: .leading, spacing: DS.Space.s) {
            if queue.count > 1 {
                // Play the top songs one after another (the now-playing bar can skip).
                SectionHeader(title: "Top songs", actionTitle: playingAll ? "Stop" : "Play all") {
                    if playingAll { player.stop() } else { DS.Haptics.tap(); player.playAll(queue, artistKey: artistKey) }
                }
            } else {
                SectionHeader(title: "Top songs")
            }
            if let profile, !profile.tracks.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(profile.tracks.prefix(10).enumerated()), id: \.element.id) { i, t in
                        ConcertTrackRow(rank: i + 1, track: t, artist: artist, accent: accent)
                    }
                }
                .dsCard(padding: DS.Space.s)
            } else {
                switch artists.status(artist) ?? .loading {
                case .failed(let offline):
                    DSErrorState(title: offline ? "You're offline" : "Couldn't load songs",
                                 message: offline ? "Connect, then try again. The music app buttons above still work."
                                                  : "Deezer and Apple Music didn't answer. Try again, or open a music app above.") {
                        await artists.load(artist, force: true)
                    }
                    .dsCard()
                case .notFound, .ready:
                    EmptyState(symbol: "music.note.list", title: "No songs found",
                               message: "Deezer and Apple Music don't list \(artist). Search for them in a music app above.")
                        .dsCard()
                default:
                    DSSkeleton(lines: 5, showsBadge: true).dsCard()
                }
            }
        }
    }
}

/// One top song: rank, artwork, title, album · length, play/pause with progress, and Open in… in a menu.
@MainActor
private struct ConcertTrackRow: View {
    let rank: Int
    let track: ArtistTrack
    let artist: String
    let accent: Color

    @ScaledMetric(relativeTo: .body) private var art: CGFloat = 44
    private var player: ConcertPreviewPlayer { .shared }

    var body: some View {
        let key = ConcertPreviewPlayer.key(artist: artist, track: track)
        let mode = ConcertPlayback.trackMode(track, artist: artist)
        let current = player.isCurrent(key)
        let playing = player.isPlayingKey(key)
        HStack(spacing: DS.Space.s) {
            if mode == .open {
                Menu {
                    ConcertOpenInButtons(artist: artist, title: track.title, appleMusicURL: track.appleMusicURL)
                } label: {
                    content(mode: mode, current: false, playing: false)
                }
                .accessibilityLabel(ConcertPlayback.accessibilityLabel(mode, title: track.title, artist: artist, playing: false))
            } else {
                Button {
                    ConcertPlayback.playTrack(track, artist: artist)
                } label: {
                    content(mode: mode, current: current, playing: playing)
                }
                .buttonStyle(.plain)
                .disabled(mode == .loading)
                .accessibilityLabel(ConcertPlayback.accessibilityLabel(mode, title: track.title, artist: artist, playing: playing))
                Menu {
                    ConcertOpenInButtons(artist: artist, title: track.title, appleMusicURL: track.appleMusicURL)
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(DS.Palette.secondary)
                        .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Open \(track.title) in a music app")
            }
        }
        .padding(.vertical, DS.Space.xs)
    }

    private func content(mode: ConcertChipMode, current: Bool, playing: Bool) -> some View {
        HStack(spacing: DS.Space.sm) {
            Text("\(rank)")
                .font(DS.Typo.smallNumber)
                .foregroundStyle(DS.Palette.secondary)
                .frame(minWidth: 22, alignment: .trailing)
            ConcertArtwork(url: track.artworkURL, size: art)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(track.title).font(DS.Typo.body).foregroundStyle(current ? accent : DS.Palette.primary).dsLineLimit(2)
                let sub = [track.album, track.durationText, mode == .open ? "No preview" : nil].compactMap { $0 }.joined(separator: " · ")
                if !sub.isEmpty {
                    Text(sub).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                }
            }
            Spacer(minLength: DS.Space.xs)
            Group {
                switch mode {
                case .loading:
                    ProgressView().controlSize(.small)
                case .open:
                    Image(systemName: "arrow.up.right").foregroundStyle(DS.Palette.secondary)
                case .play:
                    DSRing(progress: current ? player.progress : 0, color: accent, size: 32, lineWidth: 2.5) {
                        Image(systemName: playing ? "pause.fill" : "play.fill").imageScale(.small).foregroundStyle(accent)
                    }
                }
            }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}
