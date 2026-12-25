import SwiftUI

// The one smart "right now" card at the top of Home: greeting, the briefing, and the single most
// relevant now/next item. Widgets below leave that item out (see `RightNowPick.covered`).

struct RightNowCard: View {
    let greeting: String
    var note: String? = nil
    let briefing: String
    var detail: String? = nil
    let pick: RightNowPick
    var accent: Color = DS.Palette.accent
    var onTapPick: () -> Void = {}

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
            }
            Button {
                DS.Haptics.tap()
                onTapPick()
            } label: {
                HStack(spacing: DS.Space.sm) {
                    DSIconBadge(symbol: pick.symbol, color: pick.urgency == .normal ? accent : pick.urgency.color, size: .large,
                                filled: pick.progress != nil)
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text(pick.title).font(DS.Typo.bodyEmphasis).foregroundStyle(DS.Palette.primary).dsLineLimit(2)
                        if let d = pick.detail {
                            Text(d).font(DS.Typo.caption)
                                .foregroundStyle(pick.urgency == .normal ? DS.Palette.secondary : pick.urgency.color)
                                .dsLineLimit(2)
                        }
                        if let p = pick.progress { DSProgressBar(progress: p, color: accent).padding(.top, DS.Space.xxs) }
                    }
                    Spacer(minLength: 0)
                    if pick.target != .nothing {
                        Image(systemName: "chevron.right").font(DS.Typo.caption).foregroundStyle(DS.Palette.tertiary)
                    }
                }
                .padding(DS.Space.sm)
                .background(DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.inner(padding: DS.Space.hero - DS.Space.sm), style: .continuous))
            }
            .buttonStyle(PressableCardStyle())
            .disabled(pick.target == .nothing)
            .accessibilityLabel([pick.title, pick.detail].compactMap { $0 }.joined(separator: ", "))
        }
        .dsCard(level: .raised, padding: DS.Space.hero)   // Home's hero: one step above the widgets
    }
}

#Preview("Right now light") {
    RightNowCard(greeting: "Good morning", briefing: "Shift at 3, two leads waiting and legs are overdue. Free until 2:30.",
                 pick: RightNowPick(symbol: "calendar", title: "Learn and Play", detail: "Now · 25m left", progress: 0.6, target: .event("1")))
        .padding().dsScreen().preferredColorScheme(.light)
}

#Preview("Right now dark") {
    RightNowCard(greeting: "Good evening", briefing: "Quiet night. One task overdue.",
                 pick: RightNowPick(symbol: "exclamationmark.circle", title: "Test booking on 3 sites", detail: "Overdue · 2 more",
                                    urgency: .attention, target: .nothing))
        .padding().dsScreen().preferredColorScheme(.dark)
}
