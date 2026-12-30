import SwiftUI
import UIKit
import WidgetKit

// One look for Forge's Lock Screen Live Activities, taken from the YMCA shift card: bold title, gray
// subtitle lines, a big right-aligned number or timer, and a thin accent bar underneath. Colors are
// .primary / .secondary so the card follows light and dark mode (and the Lock Screen's own tinting).

enum LAStyle {
    static let shiftTint = Color(.sRGB, red: 0.25, green: 0.55, blue: 0.95, opacity: 1)
    static let packageTint = Color(.sRGB, red: 0.85, green: 0.55, blue: 0.20, opacity: 1)
    static let routeTint = Color(.sRGB, red: 0.25, green: 0.65, blue: 0.42, opacity: 1)
    static let eventTint = Color(.sRGB, red: 0.36, green: 0.55, blue: 1.0, opacity: 1)

    /// "#RRGGBB" → Color, else `fallback`.
    static func color(hex: String?, fallback: Color) -> Color {
        guard let rgb = RGB(hex: hex) else { return fallback }
        return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1)
    }

    /// The big right-hand number / timer.
    static let bigFont = Font.system(.title2, design: .rounded, weight: .semibold)
}

/// The Lock Screen card. `trailing` is the big number or timer, `bar` the thin progress bar, `footer`
/// optional buttons (pass `EmptyView()` for none).
struct LACard<Trailing: View, Bar: View, Footer: View>: View {
    let title: String
    var subtitle: String?
    var caption: String?
    /// Hide the subtitle and caption while the phone is locked (pay, customers, item names).
    var isPrivate = false
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var bar: () -> Bar
    @ViewBuilder var footer: () -> Footer

    init(title: String, subtitle: String? = nil, caption: String? = nil, isPrivate: Bool = false,
         @ViewBuilder trailing: @escaping () -> Trailing, @ViewBuilder bar: @escaping () -> Bar,
         @ViewBuilder footer: @escaping () -> Footer) {
        self.title = title
        self.subtitle = subtitle
        self.caption = caption
        self.isPrivate = isPrivate
        self.trailing = trailing
        self.bar = bar
        self.footer = footer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(1)
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).privacySensitive(isPrivate)
                    }
                    if let caption {
                        Text(caption).font(.caption2).foregroundStyle(.secondary).lineLimit(1).privacySensitive(isPrivate)
                    }
                }
                Spacer(minLength: 8)
                trailing()
            }
            .accessibilityElement(children: .combine)
            bar()
            footer()
        }
        .padding()
    }
}

/// Big countdown (or count-up) on the right, never with a reversed range.
struct LATimer: View {
    let range: ClosedRange<Date>
    var countsDown = true
    var tint: Color? = nil
    var label: String? = nil
    var width: CGFloat = 110

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if let label { Text(label).font(.caption2).foregroundStyle(.secondary) }
            Text(timerInterval: range, countsDown: countsDown)
                .font(LAStyle.bigFont).monospacedDigit()
                .multilineTextAlignment(.trailing).frame(maxWidth: width, alignment: .trailing)
                .foregroundStyle(tint ?? Color.primary)
        }
    }
}

/// Big static value on the right ("2/5", "Now").
struct LAValue: View {
    let text: String
    var label: String? = nil
    var tint: Color? = nil

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if let label { Text(label).font(.caption2).foregroundStyle(.secondary) }
            Text(text).font(LAStyle.bigFont).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(tint ?? Color.primary)
        }
    }
}

/// Thin bar for a 0...1 value.
struct LABar: View {
    let value: Double
    let tint: Color

    var body: some View {
        ProgressView(value: min(1, max(0, value))).tint(tint)
    }
}

/// Thin bar that fills by itself over a time range (no updates needed).
struct LATimeBar: View {
    let range: ClosedRange<Date>
    let tint: Color

    var body: some View {
        ProgressView(timerInterval: range, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
            .tint(tint)
    }
}

/// A short stepped bar (Ordered → Shipped → Out for delivery → Delivered) with the step names below.
struct LASteps: View {
    let step: Int
    let labels: [String]
    let tint: Color
    var showLabels = true

    var body: some View {
        let n = max(1, labels.count)
        let current = min(max(0, step), n - 1)
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(0..<n, id: \.self) { i in
                    Capsule().fill(i <= current ? tint : Color.secondary.opacity(0.3)).frame(height: 4)
                }
            }
            if showLabels {
                HStack(spacing: 4) {
                    ForEach(0..<n, id: \.self) { i in
                        Text(labels[i])
                            .font(.system(size: 10, weight: i == current ? .semibold : .regular))
                            .foregroundStyle(i == current ? Color.primary : Color.secondary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: i == 0 ? .leading : (i == n - 1 ? .trailing : .center))
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(labels.isEmpty ? "" : "Step \(current + 1) of \(n), \(labels[current])")
    }
}

/// A wide pill button for Live Activity intents.
struct LAPill: View {
    let title: String
    let symbol: String
    let tint: Color

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(tint, in: Capsule())
    }
}

// MARK: - Hero card (round 8): the look of every Forge Live Activity

// One layout for all of them, after the delivery-app style cards: a small glyph + area name in the accent
// at the top left, one big bold headline, a secondary line with the key time in bold, a round badge on
// the right, and a separated bottom strip with a short status and a chevron (the whole card deep links).
// Background: a translucent system color (not flat black) with a faint wash of the accent, so it reads
// in light and dark mode. Flat colors only (no gradients), per the design rules.

extension LAStyle {
    /// Big headline ("Earning $15.46", "Rest 1:30").
    static let headlineFont = Font.system(size: 24, weight: .bold, design: .rounded)
    /// Lock Screen card background: translucent, follows light / dark.
    static let cardBackground = Color(uiColor: .secondarySystemBackground).opacity(0.72)
    static let lawnJobTint = Color(.sRGB, red: 0.25, green: 0.65, blue: 0.42, opacity: 1)
    static let workoutTint = Color(.sRGB, red: 0.30, green: 0.56, blue: 1.0, opacity: 1)
    static let reminderTint = Color(.sRGB, red: 0.95, green: 0.55, blue: 0.20, opacity: 1)

    /// A secondary line with its bold part in the primary color.
    static func line(_ l: LiveActivityText.Line) -> Text {
        Text(l.lead) + Text(l.bold).fontWeight(.bold).foregroundColor(.primary) + Text(l.tail)
    }
}

/// Glyph + area name in the accent ("YMCA · Learn & Play").
struct LAAppGlyph: View {
    let symbol: String
    let label: String
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(tint, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(tint).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The round badge on the right: the activity's symbol on an accent circle.
struct LABadge: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 46

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(tint))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// A headline that ends in a live timer ("Rest 1:30", "Starts in 12:40"): no updates needed.
struct LAHeadlineTimer: View {
    let prefix: String
    let range: ClosedRange<Date>
    var countsDown = true
    var tint: Color? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if !prefix.isEmpty { Text(prefix) }
            Text(timerInterval: range, countsDown: countsDown)
                .monospacedDigit()
                .foregroundStyle(tint ?? Color.primary)
                .multilineTextAlignment(.leading)
        }
    }
}

/// A small capsule button for the bottom strip (Log set, +15, Stop, Done).
struct LAStripButton: View {
    let title: String
    var symbol: String? = nil
    let tint: Color
    var filled = true

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(title).monospacedDigit()
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(filled ? Color.white : Color.primary)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(filled ? tint : Color.primary.opacity(0.12), in: Capsule())
    }
}

/// The Lock Screen card. `strip` is the bottom row's content (status text, buttons); a chevron follows
/// it unless `showsChevron` is false. `bar` is an optional progress bar under the headline.
struct LAHeroCard<Headline: View, Secondary: View, Badge: View, Bar: View, Strip: View>: View {
    let glyph: String
    let label: String
    let tint: Color
    /// Hide the secondary line while the phone is locked (pay, customers, item names). Strip text that is
    /// private marks itself (buttons in the strip must stay visible).
    var isPrivate = false
    var showsChevron = true
    @ViewBuilder var headline: () -> Headline
    @ViewBuilder var secondary: () -> Secondary
    @ViewBuilder var badge: () -> Badge
    @ViewBuilder var bar: () -> Bar
    @ViewBuilder var strip: () -> Strip

    init(glyph: String, label: String, tint: Color, isPrivate: Bool = false, showsChevron: Bool = true,
         @ViewBuilder headline: @escaping () -> Headline, @ViewBuilder secondary: @escaping () -> Secondary,
         @ViewBuilder badge: @escaping () -> Badge, @ViewBuilder bar: @escaping () -> Bar,
         @ViewBuilder strip: @escaping () -> Strip) {
        self.glyph = glyph
        self.label = label
        self.tint = tint
        self.isPrivate = isPrivate
        self.showsChevron = showsChevron
        self.headline = headline
        self.secondary = secondary
        self.badge = badge
        self.bar = bar
        self.strip = strip
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    LAAppGlyph(symbol: glyph, label: label, tint: tint)
                    headline()
                        .font(LAStyle.headlineFont)
                        .foregroundStyle(.primary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    secondary()
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .privacySensitive(isPrivate)
                }
                Spacer(minLength: 4)
                badge()
            }
            .accessibilityElement(children: .combine)
            if Bar.self != EmptyView.self {
                bar().padding(.top, 10)
            }
            Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5)
                .padding(.top, 10).padding(.bottom, 8)
                .accessibilityHidden(true)
            HStack(spacing: 8) {
                strip()
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(tint.opacity(0.08))
        .activityBackgroundTint(LAStyle.cardBackground)
        .activitySystemActionForegroundColor(Color.primary)
    }
}

/// Dynamic Island expanded layout shared by every activity: badge on the leading side, glyph label +
/// headline in the center, a short value on the trailing side, and the bar + strip at the bottom.
struct LAIslandCenter<Headline: View>: View {
    let label: String
    let tint: Color
    @ViewBuilder var headline: () -> Headline

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(tint).lineLimit(1)
            headline().font(.system(.title3, design: .rounded, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
