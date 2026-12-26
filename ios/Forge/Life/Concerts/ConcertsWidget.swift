import SwiftUI

// The Home "Concerts" card: how many shows wait for a yes or no (one hero number) and the next one to look at
// (recommended first). Tap opens the Concerts page (forge://concerts). It's added to Home by itself the first time
// Claude Duet sends a show (ConcertsStore), and can be added from the gallery any time.

/// Opens the Concerts page from anywhere (Home card, Settings search, deep links).
@MainActor
enum ConcertsLinks {
    static let url = URL(string: "forge://concerts")!
    static func open() { WidgetDeepLinks.request(url) }
}

extension WidgetSources {
    func concertsSummary() -> ConcertsSummary {
        store.isConnected ? ConcertsStore.shared.summary(now: now) : ConcertsSummary(pending: 0, next: nil, nextYes: nil)
    }

    func concertsChoice() -> WidgetEmptyChoice {
        if !store.isConnected { return .shrink("Sign in to see concerts") }
        if concertsSummary().hasContent { return .content }
        return .shrink(ConcertsStore.shared.concerts.isEmpty ? "Claude Duet sends shows here daily" : "No shows waiting")
    }
}

/// The card's text, kept out of the view so it's unit-tested.
enum ConcertsWidgetText {
    /// "Oak Mountain · Sat · Recommended".
    static func detail(_ c: Concert, now: Date = Date(), calendar: Calendar = .current) -> String {
        var parts = [ConcertFormat.shortVenue(c.venue), ConcertFormat.shortDay(c.showDate, now: now, calendar: calendar)]
        if c.decision == .yes { parts.append("Going") } else if c.recommended { parts.append("Recommended") }
        return parts.joined(separator: " · ")
    }
}

@MainActor
struct ConcertsWidgetBody: View {
    let summary: ConcertsSummary
    let size: ForgeWidgetSize
    let accent: Color
    var now = Date()

    var body: some View {
        ForgeWidgetShell(kind: .concerts, accent: accent, size: size) {
            VStack(alignment: .leading, spacing: size == .small ? DS.Space.xs : DS.Space.s) {
                if summary.pending > 0 {
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        DSNumber(value: "\(summary.pending)", size: .large)
                        Text(summary.heroLabel).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
                ForEach(rows, id: \.id) { c in
                    WidgetRowText(title: c.artist, detail: size == .small ? nil : ConcertsWidgetText.detail(c, now: now),
                                  detailColor: c.recommended || c.decision == .yes ? accent : DS.Palette.secondary)
                }
            }
        }
    }

    /// Small and wide: the one show to look at; large: the next few (the next yes first).
    private var rows: [Concert] {
        let lead = [summary.next, summary.nextYes].compactMap { $0 }
        if size != .large { return Array(lead.prefix(1)) }
        let more = ConcertsStore.shared.list(.pending).filter { c in !lead.contains(where: { $0.id == c.id }) }
        return Array((lead + more).prefix(4))
    }
}
