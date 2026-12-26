import SwiftUI

// The Concerts page: shows Claude Duet found near Birmingham/Hoover, with 30-second song previews and a yes or no
// for each. Swipe right for yes, left for no; every decision can be undone for a few seconds (and changed later
// from the long-press menu). Nothing here buys tickets or touches Duet's own fields.

@MainActor
struct ConcertsView: View {
    @State private var filter: ConcertFilter = .pending
    @State private var player = ConcertPreviewPlayer()
    @State private var undo = WidgetUndo()
    private var concerts: ConcertsStore { ConcertsStore.shared }
    private let accent = DS.Palette.accent

    var body: some View {
        let rows = concerts.list(filter)
        List {
            Section {
                Picker("Show", selection: $filter) {
                    ForEach(ConcertFilter.allCases) { f in Text(f.title).tag(f) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            if rows.isEmpty {
                Section { emptyState }
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(rows) { c in
                        ConcertRow(concert: c, accent: accent, player: player,
                                   decide: { decide(c, $0) }, play: { play(c, $0) })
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
                } footer: {
                    Text("From Claude Duet, which looks for shows every afternoon.")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Concerts")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await concerts.reload() }
        .task { await concerts.reload() }
        .onChange(of: filter) { player.stop() }
        .onDisappear { player.stop() }
        .dsBottomDock(isPresented: undo.pending != nil) { WidgetUndoBar(undo: undo) }
        .animation(DS.Motion.spring, value: undo.pending?.id)
        .animation(DS.Motion.spring, value: rows.map(\.id))
    }

    // MARK: Empty and error

    @ViewBuilder private var emptyState: some View {
        if let error = concerts.lastError, concerts.concerts.isEmpty {
            DSErrorState(title: "Couldn't load concerts", message: error) { await concerts.reload() }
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

    @ViewBuilder private func menu(_ c: Concert) -> some View {
        if c.decision != .yes { Button("Yes", systemImage: "checkmark") { decide(c, .yes) } }
        if c.decision != .no { Button("No", systemImage: "xmark") { decide(c, .no) } }
        if c.decision != .pending { Button("Back to pending", systemImage: "arrow.uturn.backward") { decide(c, .pending) } }
    }

    private func decide(_ c: Concert, _ d: ConcertDecision) {
        DS.Haptics.tap()
        Task {
            guard let old = await concerts.decide(c, d) else { return }
            let message: String
            switch d {
            case .yes: message = "Yes to \(c.artist)"
            case .no: message = "No to \(c.artist)"
            case .pending: message = "\(c.artist) back to pending"
            }
            undo.show(message) { await concerts.restore(c, decision: old.decision, at: old.at) }
        }
    }

    private func play(_ c: Concert, _ index: Int) {
        let key = ConcertPreviewPlayer.key(c, index)
        Task {
            if !player.isCurrent(key) { player.markLoading(key) }
            if let url = await concerts.previewURL(for: c, songIndex: index) {
                player.toggle(key: key, url: url)
            } else {
                player.markMissing(key)
            }
        }
    }
}

// MARK: - Row

@MainActor
private struct ConcertRow: View {
    let concert: Concert
    let accent: Color
    let player: ConcertPreviewPlayer
    let decide: (ConcertDecision) -> Void
    let play: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                Text(concert.artist).font(DS.Typo.title).dsLineLimit(2)
                Spacer(minLength: DS.Space.s)
                status
            }
            Text(ConcertFormat.whereWhen(concert)).font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
            if let about = about {
                Text(about).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(3)
            }
            if !concert.songs.isEmpty {
                ConcertChipFlow(spacing: DS.Space.s) {
                    ForEach(Array(concert.songs.prefix(3).enumerated()), id: \.offset) { i, song in
                        SongChip(title: song.title, key: ConcertPreviewPlayer.key(concert, i), accent: accent, player: player) { play(i) }
                    }
                }
            }
            if concert.decision == .pending {
                HStack(spacing: DS.Space.s) {
                    decisionButton("No", "xmark", filled: false) { decide(.no) }
                    decisionButton("Yes", "checkmark", filled: true) { decide(.yes) }
                }
            }
        }
        .padding(.vertical, DS.Space.xs)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Yes") { decide(.yes) }
        .accessibilityAction(named: "No") { decide(.no) }
    }

    /// Genre and Duet's few words on why it fits (or why it isn't a pick).
    private var about: String? {
        let why = concert.recommended ? concert.whyFit : (concert.skipReason.map { "Not a pick: " + $0 } ?? concert.whyFit)
        let parts = [concert.genre, why].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder private var status: some View {
        switch concert.decision {
        case .yes: DSChip("Going", symbol: "checkmark", color: DS.Palette.positive)
        case .no: DSChip("Not going", color: DS.Palette.secondary)
        case .pending: if concert.recommended { DSChip("Recommended", symbol: "star.fill", color: accent) }
        }
    }

    /// Borderless with its own look, so a tap hits only this button and not the whole list row.
    private func decisionButton(_ title: String, _ symbol: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(DS.Typo.secondary.weight(.semibold))
                .foregroundStyle(filled ? Color.white : DS.Palette.primary)
                .frame(maxWidth: .infinity, minHeight: DS.Layout.minTouch)
                .background(filled ? accent : DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(title) to \(concert.artist)")
    }
}

/// A song chip: tap to play its 30-second preview, tap again to pause. Shows progress while it plays.
@MainActor
private struct SongChip: View {
    let title: String
    let key: String
    let accent: Color
    let player: ConcertPreviewPlayer
    let tap: () -> Void

    private var isCurrent: Bool { player.isCurrent(key) }
    private var isLoading: Bool { player.loadingKey == key }
    private var isMissing: Bool { player.missing.contains(key) }

    var body: some View {
        Button(action: tap) {
            HStack(spacing: DS.Space.xs) {
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: isCurrent && player.isPlaying ? "pause.fill" : "play.fill").imageScale(.small)
                }
                Text(title).lineLimit(1)
            }
            .font(DS.Typo.caption.weight(.medium))
            .foregroundStyle(isMissing ? DS.Palette.tertiary : (isCurrent ? accent : DS.Palette.primary))
            .padding(.horizontal, DS.Space.sm)
            .frame(minHeight: 32)
            .background {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(DS.Palette.raised)
                        if isCurrent {
                            Capsule().fill(accent.opacity(0.18)).frame(width: max(0, geo.size.width * player.progress))
                        }
                    }
                }
            }
            .clipShape(Capsule())
        }
        .buttonStyle(.borderless)
        .disabled(isMissing)
        .accessibilityLabel(isMissing ? "\(title), no preview" : "\(title), \(isCurrent && player.isPlaying ? "pause" : "play") preview")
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
