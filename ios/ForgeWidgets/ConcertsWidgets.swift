import SwiftUI
import WidgetKit

// Concerts (Home Screen + Lock Screen): the next show you said yes to, else the next recommended one waiting for a
// decision, and how many are waiting. Data: `concerts-glance.json` the app writes to the App Group (ConcertsGlance).
// Tap opens the Concerts page.

struct ConcertsEntry: TimelineEntry {
    let date: Date
    let glance: ConcertsGlance?
}

struct ConcertsProvider: TimelineProvider {
    static let sample = ConcertsGlance(updated: Date(), pending: 3,
                                       show: .init(artist: "Hozier", venue: "Oak Mountain Amphitheatre", when: "Sat, Jan 9 · 7:30 PM",
                                                   day: Date().addingTimeInterval(3 * 86_400), going: false, recommended: true))

    func placeholder(in context: Context) -> ConcertsEntry { ConcertsEntry(date: Date(), glance: Self.sample) }

    func getSnapshot(in context: Context, completion: @escaping (ConcertsEntry) -> Void) {
        completion(ConcertsEntry(date: Date(), glance: context.isPreview ? Self.sample : ConcertsGlance.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ConcertsEntry>) -> Void) {
        let now = Date()
        let glance = ConcertsGlance.load()
        // Redraw at midnight so a show that's over drops off even if the app isn't opened.
        let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) ?? now
        let entries = [now, midnight].map { ConcertsEntry(date: $0, glance: glance) }
        // The app reloads this widget whenever concerts change; this is only a fallback.
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(6 * 3600))))
    }
}

struct ConcertsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ConcertsWidget", provider: ConcertsProvider()) { entry in
            ConcertsWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://concerts"))
        }
        .configurationDisplayName("Concerts")
        .description("Your next show, and how many Claude Duet found that wait for a yes or no.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct ConcertsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ConcertsEntry

    private var show: ConcertsGlance.Show? { entry.glance?.currentShow(at: entry.date) }
    private var pending: Int { entry.glance?.pending ?? 0 }
    private var status: String {
        guard entry.glance != nil else { return "Open Forge to show your concerts here." }
        return pending > 0 ? "\(pending) \(pending == 1 ? "show" : "shows") to decide on" : "No shows waiting"
    }
    private func label(_ s: ConcertsGlance.Show) -> String { s.going ? "Going" : s.recommended ? "Recommended" : "Next show" }

    var body: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("Concerts", systemImage: "music.mic").font(.caption).widgetAccentable().lineLimit(1)
                if let s = show {
                    Text(s.artist).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    Text(s.when).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text(status).font(.caption).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 4) {
                Label(show.map(label) ?? "Concerts", systemImage: "music.mic").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                if let s = show {
                    Text(s.artist).font(.system(.title3, design: .default, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7)
                    Text(family == .systemMedium ? s.venue : ConcertsWidgetView.shortVenue(s.venue)).font(.subheadline).lineLimit(1)
                    Text(s.when).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if family == .systemMedium, pending > 0 { Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                } else {
                    Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// First two words of a long venue name for the small widget.
    static func shortVenue(_ v: String) -> String {
        let words = v.split(separator: " ")
        return words.count > 2 ? words.prefix(2).joined(separator: " ") : v
    }
}
