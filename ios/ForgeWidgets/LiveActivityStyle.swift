import SwiftUI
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
