import SwiftUI

// The smart card at the top of Home: greeting, the briefing (wording from the AI, numbers drawn live here),
// and the top 3 actions across areas with one button each. Widgets below leave those out (`TopAction.covered`).

struct RightNowCard: View {
    let greeting: String
    var note: String? = nil
    let briefing: String
    var detail: String? = nil
    /// "Updated 9:12 AM", "Updated 9:12 AM · couldn't refresh": the briefing is never shown as newer than it is.
    var status: String? = nil
    /// Live numbers drawn by the app (the AI text adds only wording): "Gym 2/4 this week", "1 overdue".
    var facts: [String] = []
    /// Up to 3 actions across areas (`TopActions.rank`), each with one button.
    let actions: [TopAction]
    /// "Tomorrow: 8:00 AM YMCA shift".
    var tomorrow: String? = nil
    /// Shown when there's nothing to act on ("Free the rest of today").
    var calmLine = "Nothing urgent"
    var accent: Color = DS.Palette.accent
    var onTap: (TopAction) -> Void = { _ in }

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(greeting).font(DS.Typo.title)
                if let note { Text(note).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
                let rows = BriefingDetailRow.parse(detail)
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                    Text(briefing)
                        .font(DS.Typo.body)
                        .foregroundStyle(DS.Palette.primary.opacity(0.85))
                        .lineLimit(expanded ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                    if !rows.isEmpty {
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(DS.Typo.caption.weight(.semibold))
                            .foregroundStyle(DS.Palette.tertiary)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { guard !rows.isEmpty else { return }; withAnimation(DS.Motion.spring) { expanded.toggle() } }
                .accessibilityAddTraits(rows.isEmpty ? [] : .isButton)
                .accessibilityHint(rows.isEmpty ? "" : (expanded ? "Show less" : "Show details"))
                if expanded, !rows.isEmpty {
                    BriefingDetailList(rows: rows, accent: accent).transition(.opacity)
                }
                if !facts.isEmpty {
                    Text(facts.joined(separator: " · "))
                        .font(DS.Typo.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(DS.Palette.primary)
                        .contentTransition(.numericText())
                        .accessibilityLabel(facts.joined(separator: ", "))   // VoiceOver doesn't read the dots
                }
                if let status {
                    Text(status).font(DS.Typo.caption)
                        .foregroundStyle(status.contains("couldn't") ? DS.Palette.warning : DS.Palette.tertiary)
                }
            }
            if actions.isEmpty {
                HStack(spacing: DS.Space.sm) {
                    DSIconBadge(symbol: "sun.max", color: accent, size: .large)
                    Text(calmLine).font(DS.Typo.bodyEmphasis).foregroundStyle(DS.Palette.primary)
                    Spacer(minLength: 0)
                }
                .padding(DS.Space.sm)
                .background(DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.inner(padding: DS.Space.hero - DS.Space.sm), style: .continuous))
            } else {
                VStack(spacing: DS.Space.xs) {
                    ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                        row(action, first: index == 0)
                    }
                }
            }
            if let tomorrow {
                Label(tomorrow, systemImage: "sunrise").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
        }
        .dsCard(level: .raised, padding: DS.Space.hero)   // Home's hero: one step above the widgets
    }

    /// One action: the whole row is its one button; the verb on the right says what a tap does.
    private func row(_ a: TopAction, first: Bool) -> some View {
        Button {
            DS.Haptics.tap()
            onTap(a)
        } label: {
            HStack(spacing: DS.Space.sm) {
                DSIconBadge(symbol: a.symbol, color: a.urgency == .normal ? accent : a.urgency.color, size: first ? .large : .regular,
                            filled: first && a.progress != nil)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(a.title).font(first ? DS.Typo.bodyEmphasis : DS.Typo.body).foregroundStyle(DS.Palette.primary).dsLineLimit(2)
                    if let d = a.detail {
                        Text(d).font(DS.Typo.caption)
                            .foregroundStyle(a.urgency == .normal ? DS.Palette.secondary : a.urgency.color)
                            .dsLineLimit(2)
                    }
                    if let p = a.progress { DSProgressBar(progress: p, color: accent).padding(.top, DS.Space.xxs) }
                }
                Spacer(minLength: 0)
                Text(a.button)
                    .font(DS.Typo.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, DS.Space.sm)
                    .padding(.vertical, DS.Space.xs)
                    .background(accent.opacity(0.12), in: Capsule())
            }
            .padding(DS.Space.sm)
            .background(DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.inner(padding: DS.Space.hero - DS.Space.sm), style: .continuous))
        }
        .buttonStyle(PressableCardStyle())
        .accessibilityLabel([a.title, a.detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(a.button)
    }
}

#Preview("Right now light") {
    RightNowCard(greeting: "Good morning", briefing: "Clear the Lawn Bros quotes before your shift.",
                 status: "Updated 9:12 AM", facts: ["Gym 2/4 this week", "1 overdue"],
                 actions: [
                    TopAction(id: "e", symbol: "calendar", title: "Learn and Play", detail: "Now · 25m left", button: "View",
                              progress: 0.6, target: .event("1"), score: 100),
                    TopAction(id: "leads", symbol: "leaf", title: "2 leads waiting", detail: "Dana · Waiting 30h", button: "Open",
                              urgency: .urgent, target: .lawnBros, score: 82),
                 ],
                 tomorrow: "Tomorrow: 8:00 AM YMCA shift")
        .padding().dsScreen().preferredColorScheme(.light)
}

#Preview("Right now dark") {
    RightNowCard(greeting: "Good evening", briefing: "Quiet night.", status: "Updated 6:02 PM · couldn't refresh",
                 actions: [], tomorrow: "Tomorrow: nothing scheduled", calmLine: "Free the rest of today")
        .padding().dsScreen().preferredColorScheme(.dark)
}
