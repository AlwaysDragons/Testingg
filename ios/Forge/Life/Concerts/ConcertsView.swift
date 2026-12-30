import SwiftUI

// The Concerts page: shows Claude Duet found near Birmingham/Hoover, grouped by month, with artist photos,
// 30-second song previews and a yes or no for each. Tap an artist for their page (top 10 songs, Open in Spotify /
// YouTube Music / Apple Music). Swipe right for yes, left for no; every decision can be undone for a few seconds
// (and changed later from the long-press menu). Nothing here buys tickets or touches Duet's own fields.

@MainActor
struct ConcertsView: View {
    @State private var filter: ConcertFilter = .pending
    @State private var search = ""
    @State private var undo = WidgetUndo()
    @State private var openArtist: ConcertArtistRoute?
    /// "Add to Calendar": the system editor, prefilled; you tap Add there.
    @State private var calendarDraft: ConcertDraftBox?
    /// Right after a Yes to an upcoming show: "Add it to your calendar?" for a few seconds (one tap to the editor).
    @State private var calendarOffer: Concert?
    @State private var offerTimer: Task<Void, Never>?
    private var concerts: ConcertsStore { ConcertsStore.shared }
    private var player: ConcertPreviewPlayer { ConcertPreviewPlayer.shared }
    private let accent = DS.Palette.accent

    var body: some View {
        let all = concerts.list(filter)
        let rows = ConcertSections.search(all, search)
        let sections = ConcertSections.byMonth(rows)
        List {
            Section {
                Picker("Show", selection: $filter) {
                    ForEach(ConcertFilter.allCases) { f in
                        let n = ConcertList.count(concerts.concerts, f, today: concerts.today)
                        Text(f.segmentTitle(count: n)).tag(f).accessibilityLabel(f.segmentAccessibility(count: n))
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            if let error = concerts.lastError, !concerts.concerts.isEmpty {
                Section {
                    DSErrorState(title: concerts.lastErrorOffline ? "You're offline" : "Couldn't refresh", message: error, compact: true) {
                        await concerts.refresh()
                    }
                }
            }

            if !concerts.hasLoaded && concerts.isLoading && concerts.concerts.isEmpty {
                Section {
                    ForEach(0..<3, id: \.self) { _ in DSSkeleton(lines: 2) }
                }
            } else if rows.isEmpty {
                Section { emptyState(searching: !all.isEmpty) }
                    .listRowBackground(Color.clear)
            } else {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.concerts) { c in row(c) }
                    } header: {
                        Text(section.title)
                            .font(DS.Typo.bodyEmphasis)
                            .foregroundStyle(DS.Palette.primary)
                            .textCase(nil)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
                Section {
                } footer: {
                    Text("From Claude Duet, which looks for shows every afternoon. Previews from Deezer and Apple Music.")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Concerts")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Search artists or venues")
        .refreshable { await concerts.refresh() }
        .task { await concerts.reload() }
        .navigationDestination(item: $openArtist) { route in
            ConcertArtistView(artist: route.artist, undo: undo)
        }
        .sheet(item: $calendarDraft) { box in
            EventEditSheet(source: .draft(box.draft)) { saved in
                calendarDraft = nil
                if saved { DS.Haptics.success() }
            }
            .ignoresSafeArea()
        }
        .concertsScreen()
        .dsBottomDock(isPresented: undo.pending != nil || player.nowPlaying != nil || calendarOffer != nil) {
            VStack(spacing: 0) {
                if let c = calendarOffer { calendarOfferBar(c) }
                WidgetUndoBar(undo: undo)
                ConcertNowPlayingBar(accent: accent)
            }
        }
        .animation(DS.Motion.spring, value: undo.pending?.id)
        .animation(DS.Motion.spring, value: player.nowPlaying)
        .animation(DS.Motion.spring, value: calendarOffer?.id)
        .onDisappear { offerTimer?.cancel(); calendarOffer = nil }
        .animation(DS.Motion.spring, value: rows.map(\.id))
    }

    private func row(_ c: Concert) -> some View {
        ConcertRow(concert: c, accent: accent,
                   decide: { decide(c, $0) },
                   openArtist: { openArtist = ConcertArtistRoute(artist: c.artist) })
            .listRowBackground(c.recommended && c.decision == .pending
                               ? AnyView(DS.Palette.surface.overlay(accent.opacity(0.08)))
                               : AnyView(DS.Palette.surface))
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if c.decision != .yes {
                    Button { decide(c, .yes) } label: { Label("Yes", systemImage: "checkmark") }.tint(DS.Palette.positive)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if c.decision != .no {
                    Button { decide(c, .no) } label: { Label("No", systemImage: "xmark") }.tint(DS.Palette.secondary)
                }
            }
            .contextMenu { menu(c) }
    }

    // MARK: Empty, loading and error

    @ViewBuilder private func emptyState(searching: Bool) -> some View {
        if let error = concerts.lastError, concerts.concerts.isEmpty {
            DSErrorState(title: concerts.lastErrorOffline ? "You're offline" : "Couldn't load concerts",
                         message: concerts.lastErrorOffline ? "Connect to the internet, then try again." : error) { await concerts.refresh() }
        } else if searching {
            EmptyState(symbol: "magnifyingglass", title: "No matches",
                       message: "No \(filter.title.lowercased()) shows match \u{201C}\(search)\u{201D}.",
                       actionTitle: "Clear search") { search = "" }
        } else if concerts.concerts.isEmpty {
            EmptyState(symbol: "music.mic", title: "No shows yet",
                       message: "Claude Duet looks for concerts near Birmingham and Hoover every afternoon and sends them here. Say yes or no to each one.")
        } else {
            switch filter {
            case .pending: EmptyState(symbol: "checkmark.circle", title: "Nothing waiting", message: "New shows from Claude Duet show up here.")
            case .yes: EmptyState(symbol: "music.mic", title: "No yeses yet", message: "Swipe right on a show to say yes.")
            case .no: EmptyState(symbol: "xmark.circle", title: "Nothing turned down")
            case .past: EmptyState(symbol: "clock", title: "No past shows")
            }
        }
    }

    // MARK: Actions

    /// Yes / No / pending with Undo; a Yes to an upcoming show also offers "Add to Calendar" (nothing saved until you tap Add there).
    private func decide(_ c: Concert, _ d: ConcertDecision) {
        ConcertDecisions.decide(c, d, undo: undo)
        offerTimer?.cancel()
        guard d == .yes, ConcertCalendarOffer.shouldOffer(c, today: concerts.today), ConcertCalendarDraft.make(c) != nil else { calendarOffer = nil; return }
        calendarOffer = c
        offerTimer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            calendarOffer = nil
        }
    }

    private func calendarOfferBar(_ c: Concert) -> some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: "calendar.badge.plus").foregroundStyle(DS.Palette.secondary).accessibilityHidden(true)
            Text("Add \(c.artist) to Calendar?").font(DS.Typo.body).dsLineLimit(1)
            Spacer()
            Button("Add") {
                offerTimer?.cancel()
                calendarOffer = nil
                if let draft = ConcertCalendarDraft.make(c) { calendarDraft = ConcertDraftBox(draft: draft) }
            }
            .font(DS.Typo.bodyEmphasis)
            .frame(minHeight: DS.Layout.minTouch)
            Button { offerTimer?.cancel(); calendarOffer = nil } label: {
                Image(systemName: "xmark").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
            }
            .buttonStyle(.plain)
            .foregroundStyle(DS.Palette.secondary)
            .accessibilityLabel("Not now")
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Space.xs)
        .background(DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .padding(.horizontal, DS.Space.m)
        .padding(.bottom, DS.Space.s)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    @ViewBuilder private func menu(_ c: Concert) -> some View {
        Button("Open artist", systemImage: "music.mic") { openArtist = ConcertArtistRoute(artist: c.artist) }
        if c.decision != .yes { Button("Yes", systemImage: "checkmark") { decide(c, .yes) } }
        if c.decision != .no { Button("No", systemImage: "xmark") { decide(c, .no) } }
        if c.decision != .pending { Button("Back to pending", systemImage: "arrow.uturn.backward") { decide(c, .pending) } }
        if c.showDate >= concerts.today, let draft = ConcertCalendarDraft.make(c) {
            Button("Add to Calendar", systemImage: "calendar.badge.plus") { calendarDraft = ConcertDraftBox(draft: draft) }
        }
    }
}

// MARK: - Row

@MainActor
private struct ConcertRow: View {
    let concert: Concert
    let accent: Color
    let decide: (ConcertDecision) -> Void
    let openArtist: () -> Void

    @ScaledMetric(relativeTo: .title2) private var photo: CGFloat = 52
    private var store: ConcertsStore { ConcertsStore.shared }

    var body: some View {
        let profile = store.artists.profile(concert.artist)
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Button(action: openArtist) {
                HStack(spacing: DS.Space.sm) {
                    ConcertArtwork(url: profile?.thumbURL, size: photo, circle: true, symbol: "music.mic")
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text(concert.artist).font(DS.Typo.title).foregroundStyle(DS.Palette.primary)
                            .multilineTextAlignment(.leading).dsLineLimit(2)
                        Text(ConcertFormat.whereWhen(concert)).font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary)
                            .multilineTextAlignment(.leading).dsLineLimit(2)
                    }
                    Spacer(minLength: DS.Space.xs)
                    Image(systemName: "chevron.right")
                        .font(DS.Typo.caption.weight(.semibold))
                        .foregroundStyle(DS.Palette.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(concert.artist), \(ConcertFormat.whereWhen(concert))")
            .accessibilityHint("Opens the artist with their top songs")

            if status != nil || about(profile) != nil {
                HStack(spacing: DS.Space.s) {
                    if let status { status }
                    if let about = about(profile) {
                        Text(about).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                    }
                }
            }
            chips(profile)
            if concert.decision == .pending && concert.showDate >= store.today {
                ConcertDecisionButtons(concert: concert, accent: accent, decide: decide)
            }
        }
        .padding(.vertical, DS.Space.xs)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Yes") { decide(.yes) }
        .accessibilityAction(named: "No") { decide(.no) }
        .task(id: concert.id) {
            store.artists.request(concert.artist)
            await store.resolvePreviews(concert)
        }
    }

    /// Genre and Duet's few words on why it fits (or why it isn't a pick), one line.
    private func about(_ profile: ArtistProfile?) -> String? {
        let why = concert.recommended ? concert.whyFit : (concert.skipReason.map { "Not a pick: " + $0 } ?? concert.whyFit)
        let parts = [concert.genre ?? profile?.genre, why].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var status: DSChip? {
        switch concert.decision {
        case .yes: return DSChip("Going", symbol: "checkmark", color: DS.Palette.positive)
        case .no: return DSChip("Not going", color: DS.Palette.secondary)
        case .pending: return concert.recommended ? DSChip("Recommended", symbol: "star.fill", color: accent) : nil
        }
    }

    /// Duet's 1–3 songs; with none, the artist's top 3 (from Deezer / iTunes, not saved).
    @ViewBuilder private func chips(_ profile: ArtistProfile?) -> some View {
        if !concert.songs.isEmpty {
            ConcertChipFlow(spacing: DS.Space.s) {
                ForEach(Array(concert.songs.prefix(3).enumerated()), id: \.offset) { i, song in
                    ConcertSongChip(artist: concert.artist, title: song.title, key: ConcertPreviewPlayer.key(concert, i),
                                    mode: store.chipMode(concert, i), spotifyTrackId: song.spotifyTrackId, accent: accent) {
                        ConcertPlayback.playSong(concert, i, artworkURL: profile?.thumbURL)
                    }
                }
            }
        } else if let profile, !profile.tracks.isEmpty {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("Top songs").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                ConcertChipFlow(spacing: DS.Space.s) {
                    ForEach(profile.tracks.prefix(3)) { t in
                        ConcertSongChip(artist: concert.artist, title: t.title, key: ConcertPreviewPlayer.key(artist: concert.artist, track: t),
                                        mode: ConcertPlayback.trackMode(t, artist: concert.artist), appleMusicURL: t.appleMusicURL, accent: accent) {
                            ConcertPlayback.playTrack(t, artist: concert.artist)
                        }
                    }
                }
            }
        }
    }
}

/// Lays chips out left to right, wrapping onto new lines (at most 3 song chips, so no scrolling inside a row).
struct ConcertChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if x > 0, x + s.width > maxWidth { y += rowHeight + spacing; x = 0; rowHeight = 0 }
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX, x + s.width > bounds.maxX { y += rowHeight + spacing; x = bounds.minX; rowHeight = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(s.width, bounds.width), height: s.height))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
    }
}
