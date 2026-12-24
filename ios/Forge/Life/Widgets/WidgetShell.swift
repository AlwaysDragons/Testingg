import SwiftUI

// The shared widget frame: header (icon badge, title, urgency), content, action row, and the same
// loading, empty, stale and error states for every widget. Built only from the design system.

/// Loading / stale / error, shared by every widget. Empty is a `WidgetEmptyChoice`.
enum WidgetPhase: Equatable {
    case ready
    case loading
    /// Data shown is older than it should be: "Updated 3h ago" under the content.
    case stale(Date?)
    case error(String)
}

/// What a widget body asks Home to do. The host (`WidgetHost`) carries it out.
enum WidgetIntent: Equatable {
    /// An in-place action; `target` is the row it's for (task id, lead id...), `value` an amount.
    case action(ForgeWidgetAction, target: String? = nil, value: Double? = nil)
    /// Open the full page.
    case open
    case setup(WidgetSetup)
}

/// Grid metrics shared by the widgets and Home's grid.
enum WidgetMetrics {
    /// Height of a small or wide widget; large is two of these plus the grid spacing.
    static let rowHeight: CGFloat = 168
    static let spacing: CGFloat = DS.Space.m

    static func minHeight(_ size: ForgeWidgetSize) -> CGFloat {
        size == .large ? rowHeight * 2 + spacing : rowHeight
    }
}

/// Header + content + action row in a card. Each size gets the same frame; widgets give each size its
/// own content (more information, never the same thing stretched).
struct ForgeWidgetShell<Content: View, Actions: View>: View {
    let kind: ForgeWidgetKind
    var title: String? = nil
    let accent: Color
    let size: ForgeWidgetSize
    var urgency: DSUrgency = .normal
    /// Words for the urgency ("3 overdue"); shown on wide and large, read by VoiceOver on small.
    var urgencyText: String? = nil
    var phase: WidgetPhase = .ready
    var retry: (() async -> Void)? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            header
            switch phase {
            case .loading:
                DSSkeleton(lines: size == .large ? 5 : 2, showsHero: true, showsBadge: false)
            case .error(let message):
                DSErrorState(title: message, compact: true, retry: retry)
            case .ready, .stale:
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                actions
                if case .stale(let date) = phase { DSStaleLabel(updated: date) }
            }
        }
        .frame(maxWidth: .infinity, minHeight: WidgetMetrics.minHeight(size), maxHeight: .infinity, alignment: .topLeading)
        .dsCard(padding: DS.Space.m)
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(spacing: DS.Space.s) {
            DSIconBadge(symbol: kind.symbol, color: accent, size: .small)
            Text(title ?? kind.title)
                .font(DS.Typo.secondary.weight(.semibold))
                .foregroundStyle(DS.Palette.secondary)
                .dsLineLimit(1)
            Spacer(minLength: 0)
            if urgency != .normal {
                if size == .small {
                    Image(systemName: urgency.symbol)
                        .font(DS.Typo.caption.weight(.semibold))
                        .foregroundStyle(urgency.color)
                        .accessibilityLabel(urgencyText ?? urgency.label)
                } else {
                    DSUrgencyLabel(urgency: urgency, text: urgencyText)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension ForgeWidgetShell where Actions == EmptyView {
    init(kind: ForgeWidgetKind, title: String? = nil, accent: Color, size: ForgeWidgetSize, urgency: DSUrgency = .normal,
         urgencyText: String? = nil, phase: WidgetPhase = .ready, retry: (() async -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.init(kind: kind, title: title, accent: accent, size: size, urgency: urgency, urgencyText: urgencyText,
                  phase: phase, retry: retry, content: content, actions: { EmptyView() })
    }
}

/// A widget with nothing to show: a one-tap setup prompt, or a small calm line. Never a 0 or –.
struct WidgetEmptyCard: View {
    let kind: ForgeWidgetKind
    let accent: Color
    let choice: WidgetEmptyChoice
    let send: (WidgetIntent) -> Void

    var body: some View {
        ForgeWidgetShell(kind: kind, accent: accent, size: .small) {
            switch choice {
            case .setup(let s):
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Text(s.title).font(DS.Typo.bodyEmphasis).dsLineLimit(2)
                    if let m = s.message { Text(m).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2) }
                    Button(s.actionTitle) { DS.Haptics.tap(); send(.setup(s)) }
                        .buttonStyle(DSButtonStyle(kind: .secondary, color: accent, size: .small, fullWidth: false))
                }
            case .shrink(let line):
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Image(systemName: "checkmark.circle").font(DS.Typo.number).foregroundStyle(DS.Palette.positive)
                        .accessibilityHidden(true)
                    Text(line).font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                }
            case .content:
                EmptyView()
            }
        }
    }
}

/// One action button in a widget's action row. Small widgets show icons only (labelled for VoiceOver).
struct WidgetActionButton: View {
    let title: String
    let symbol: String
    let accent: Color
    var compact = false
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button {
            DS.Haptics.tap()
            action()
        } label: {
            Label(title, systemImage: symbol)
                .labelStyle(WidgetActionLabelStyle(compact: compact))
        }
        .buttonStyle(DSButtonStyle(kind: prominent ? .primary : .secondary, color: accent, size: .small, fullWidth: compact))
        .accessibilityLabel(title)
    }
}

private struct WidgetActionLabelStyle: LabelStyle {
    let compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        if compact {
            configuration.icon
        } else {
            HStack(spacing: DS.Space.xs) { configuration.icon; configuration.title }
        }
    }
}

/// A round check button (44pt target) for task and habit rows.
struct WidgetCheckButton: View {
    let isDone: Bool
    let accent: Color
    var label: String = "Check off"
    let action: () -> Void

    var body: some View {
        Button {
            action()
        } label: {
            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                .font(.title3.weight(DS.symbolWeight))
                .foregroundStyle(isDone ? DS.Palette.positive : accent)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isDone ? "Done" : label)
        .padding(.vertical, -DS.Space.s)   // keeps rows compact while the target stays 44pt
        .padding(.leading, -DS.Space.s)
    }
}

/// Title + one detail line, used inside widgets for list rows.
struct WidgetRowText: View {
    let title: String
    var detail: String? = nil
    var detailColor: Color = DS.Palette.secondary

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text(title).font(DS.Typo.secondary).foregroundStyle(DS.Palette.primary).dsLineLimit(1)
            if let detail { Text(detail).font(DS.Typo.caption).foregroundStyle(detailColor).dsLineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small labelled stat inside a widget: number + unit, caption under.
struct WidgetStat: View {
    let value: String
    var unit: String? = nil
    var prefix: String? = nil
    let label: String
    var color: Color = DS.Palette.primary

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            DSNumber(value: value, unit: unit, prefix: prefix, size: .medium, color: color)
            Text(label).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

extension ForgeWidgetSpec {
    /// The widget's color: its own accent setting, else the kind's signature color.
    var accentColor: Color {
        if let raw = settings.accent, let a = DSArea(rawValue: raw) { return a.color }
        return kind.area.color
    }
}
