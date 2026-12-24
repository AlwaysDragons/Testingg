import SwiftUI

// "New look" building blocks: numbers, icon badges, buttons, chips and urgency.
// Built only from `DS` tokens. See `ComponentGallery.swift` for each one in light and dark.

// MARK: - Number + unit

/// A stat number with a smaller unit: "7.4 h", "$456 earned", "64 oz".
/// Rounded, aligned digits; rolls when the value changes.
///
///     DSNumber(value: "456", unit: "earned", prefix: "$")
///     DSNumber(value: 7.4, fractionDigits: 1, unit: "h", size: .large, color: DS.Palette.area(.health))
struct DSNumber: View {
    enum Size: Sendable {
        case hero, large, medium, small

        var number: Font {
            switch self {
            case .hero: return DS.Typo.heroNumber
            case .large: return DS.Typo.largeNumber
            case .medium: return DS.Typo.number
            case .small: return DS.Typo.smallNumber
            }
        }

        var unit: Font {
            switch self {
            case .hero: return Font.system(.title3, design: .rounded, weight: .medium)
            case .large: return Font.system(.body, design: .rounded, weight: .medium)
            case .medium: return Font.system(.subheadline, design: .rounded, weight: .medium)
            case .small: return Font.system(.footnote, design: .rounded, weight: .medium)
            }
        }
    }

    let value: String
    var unit: String? = nil
    /// Currency or sign placed before the number at the unit size ("$", "+").
    var prefix: String? = nil
    var size: Size = .hero
    var color: Color = DS.Palette.primary
    /// Unit color; secondary by default so the number leads.
    var unitColor: Color = DS.Palette.secondary

    init(value: String, unit: String? = nil, prefix: String? = nil, size: Size = .hero,
         color: Color = DS.Palette.primary, unitColor: Color = DS.Palette.secondary) {
        self.value = value
        self.unit = unit
        self.prefix = prefix
        self.size = size
        self.color = color
        self.unitColor = unitColor
    }

    /// Formats a number with grouping and `fractionDigits` decimals.
    init(value: Double, fractionDigits: Int = 0, unit: String? = nil, prefix: String? = nil, size: Size = .hero,
         color: Color = DS.Palette.primary, unitColor: Color = DS.Palette.secondary) {
        self.init(value: value.formatted(.number.precision(.fractionLength(fractionDigits))),
                  unit: unit, prefix: prefix, size: size, color: color, unitColor: unitColor)
    }

    var body: some View {
        text
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
            .animation(DS.Motion.number, value: value)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([prefix, value, unit].compactMap { $0 }.joined(separator: " "))
    }

    private var text: Text {
        var t = Text(verbatim: "")
        if let prefix { t = t + Text(prefix).font(size.unit).foregroundStyle(color) }
        t = t + Text(value).font(size.number).foregroundStyle(color)
        if let unit, !unit.isEmpty { t = t + Text(" " + unit).font(size.unit).foregroundStyle(unitColor) }
        return t
    }
}

// MARK: - Icon badge

/// An SF Symbol in a small tinted rounded square. One weight everywhere.
///
///     DSIconBadge(symbol: "leaf", color: DS.Palette.area(.lawnBros))
///     DSIconBadge(area: .health, size: .large)
struct DSIconBadge: View {
    enum Size: Sendable {
        case small, regular, large
        var side: CGFloat { switch self { case .small: return 24; case .regular: return 32; case .large: return 40 } }
        var font: Font { switch self { case .small: return .caption; case .regular: return .subheadline; case .large: return .body } }
    }

    let symbol: String
    var color: Color = DS.Palette.accent
    var size: Size = .regular
    /// Solid fill with a white glyph (for the one most important badge on screen).
    var filled = false

    init(symbol: String, color: Color = DS.Palette.accent, size: Size = .regular, filled: Bool = false) {
        self.symbol = symbol
        self.color = color
        self.size = size
        self.filled = filled
    }

    init(area: DSArea, size: Size = .regular, filled: Bool = false) {
        self.init(symbol: area.symbol, color: area.color, size: size, filled: filled)
    }

    var body: some View {
        Image(systemName: symbol)
            .font(size.font.weight(.semibold))
            .symbolVariant(.none)
            .foregroundStyle(filled ? Color.white : color)
            .frame(width: size.side, height: size.side)
            .background(filled ? color : color.opacity(0.16),
                        in: RoundedRectangle(cornerRadius: DS.Radius.badge, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Buttons

/// Primary, secondary and quiet buttons with pressed, disabled and loading states. 44pt minimum height.
///
///     Button("Send quote") { ... }.buttonStyle(.dsPrimary)
///     Button("New job") { ... }.buttonStyle(.dsSecondary(DS.Palette.area(.lawnBros)))
///     Button("Later") { ... }.buttonStyle(.dsQuiet).dsLoading(isSaving)
///     DSButton("Sync now", symbol: "arrow.clockwise", kind: .secondary, isLoading: syncing) { ... }
struct DSButtonStyle: ButtonStyle {
    enum Kind: Sendable { case primary, secondary, quiet }
    enum Size: Sendable { case regular, small }

    var kind: Kind = .primary
    /// Nil uses the app accent.
    var color: Color? = nil
    var size: Size = .regular
    /// Stretch to the container's width (primary defaults to true).
    var fullWidth: Bool? = nil

    func makeBody(configuration: Configuration) -> some View {
        DSButtonBody(configuration: configuration, kind: kind, color: color ?? DS.Palette.accent, size: size,
                     fullWidth: fullWidth ?? (kind == .primary && size == .regular))
    }
}

private struct DSButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: DSButtonStyle.Kind
    let color: Color
    let size: DSButtonStyle.Size
    let fullWidth: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dsButtonLoading) private var isLoading

    var body: some View {
        let pressed = configuration.isPressed
        ZStack {
            configuration.label
                .opacity(isLoading ? 0 : 1)
            if isLoading {
                ProgressView().controlSize(.small).tint(foreground)
            }
        }
        .font(size == .regular ? DS.Typo.bodyEmphasis : DS.Typo.secondary.weight(.semibold))
        .lineLimit(1)
        .foregroundStyle(foreground)
        .padding(.horizontal, size == .regular ? DS.Space.m : DS.Space.sm)
        .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: size == .regular ? 48 : 36)
        .background(background(pressed: pressed), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        .frame(minHeight: DS.Layout.minTouch)   // touch target even for small buttons
        .contentShape(Rectangle())
        .scaleEffect(pressed ? 0.97 : 1)
        .opacity(isEnabled ? 1 : 0.45)
        .animation(DS.Motion.quick, value: pressed)
        .allowsHitTesting(!isLoading)
        .accessibilityAddTraits(isLoading ? .updatesFrequently : [])
        .accessibilityValue(isLoading ? Text("Loading") : Text(""))
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .secondary, .quiet: return color
        }
    }

    private func background(pressed: Bool) -> Color {
        switch kind {
        case .primary: return color.opacity(pressed ? 0.82 : 1)
        case .secondary: return color.opacity(pressed ? 0.26 : 0.16)
        case .quiet: return pressed ? DS.Palette.raised : .clear
        }
    }
}

extension ButtonStyle where Self == DSButtonStyle {
    static var dsPrimary: DSButtonStyle { DSButtonStyle(kind: .primary) }
    static var dsSecondary: DSButtonStyle { DSButtonStyle(kind: .secondary) }
    static var dsQuiet: DSButtonStyle { DSButtonStyle(kind: .quiet) }
    static func dsPrimary(_ color: Color? = nil, size: DSButtonStyle.Size = .regular) -> DSButtonStyle { DSButtonStyle(kind: .primary, color: color, size: size) }
    static func dsSecondary(_ color: Color? = nil, size: DSButtonStyle.Size = .regular) -> DSButtonStyle { DSButtonStyle(kind: .secondary, color: color, size: size) }
    static func dsQuiet(_ color: Color? = nil, size: DSButtonStyle.Size = .regular) -> DSButtonStyle { DSButtonStyle(kind: .quiet, color: color, size: size) }
}

private struct DSButtonLoadingKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Read by `DSButtonStyle`: shows a spinner and ignores taps. Set with `.dsLoading(_:)`.
    var dsButtonLoading: Bool {
        get { self[DSButtonLoadingKey.self] }
        set { self[DSButtonLoadingKey.self] = newValue }
    }
}

extension View {
    /// Loading state for buttons styled with `DSButtonStyle`.
    func dsLoading(_ isLoading: Bool) -> some View { environment(\.dsButtonLoading, isLoading) }
}

/// A button with a title, optional symbol, style and loading state in one call.
struct DSButton: View {
    let title: String
    var symbol: String? = nil
    var kind: DSButtonStyle.Kind = .primary
    var color: Color? = nil
    var size: DSButtonStyle.Size = .regular
    var isLoading = false
    let action: () -> Void

    init(_ title: String, symbol: String? = nil, kind: DSButtonStyle.Kind = .primary, color: Color? = nil,
         size: DSButtonStyle.Size = .regular, isLoading: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.kind = kind
        self.color = color
        self.size = size
        self.isLoading = isLoading
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
        }
        .buttonStyle(DSButtonStyle(kind: kind, color: color, size: size))
        .dsLoading(isLoading)
    }
}

// MARK: - Chips and urgency

/// How urgent something is. Always shown as icon + text + color, never color alone.
enum DSUrgency: Int, Comparable, CaseIterable, Sendable {
    case normal, attention, urgent

    static func < (a: DSUrgency, b: DSUrgency) -> Bool { a.rawValue < b.rawValue }

    var color: Color {
        switch self {
        case .normal: return DS.Palette.secondary
        case .attention: return DS.Palette.warning
        case .urgent: return DS.Palette.critical
        }
    }

    var symbol: String {
        switch self {
        case .normal: return "checkmark.circle"
        case .attention: return "exclamationmark.circle"
        case .urgent: return "exclamationmark.triangle.fill"
        }
    }

    /// Default words when the caller has none ("2 overdue" is better; pass your own text).
    var label: String {
        switch self {
        case .normal: return "On track"
        case .attention: return "Needs attention"
        case .urgent: return "Urgent"
        }
    }
}

/// A small status chip: optional symbol + short text, tinted.
///
///     DSChip("Quoted", color: DS.Palette.area(.lawnBros))
///     DSChip("PR", symbol: "arrow.up.right", color: DS.Palette.good)
///     DSChip(urgency: .urgent, text: "3 overdue")
struct DSChip: View {
    enum Style: Sendable { case tinted, outline, solid }

    let text: String
    var symbol: String? = nil
    var color: Color = DS.Palette.secondary
    var style: Style = .tinted

    init(_ text: String, symbol: String? = nil, color: Color = DS.Palette.secondary, style: Style = .tinted) {
        self.text = text
        self.symbol = symbol
        self.color = color
        self.style = style
    }

    /// Urgency chip; `.normal` renders neutral.
    init(urgency: DSUrgency, text: String? = nil) {
        self.init(text ?? urgency.label, symbol: urgency.symbol, color: urgency.color)
    }

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text).lineLimit(1)
        }
        .font(DS.Typo.micro)
        .foregroundStyle(style == .solid ? Color.white : color)
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, DS.Space.xs)
        .background {
            switch style {
            case .tinted: Capsule().fill(color.opacity(0.15))
            case .outline: Capsule().strokeBorder(color.opacity(0.5), lineWidth: 1)
            case .solid: Capsule().fill(color)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Inline urgency: icon + text in the urgency color (no background). For headers and rows.
struct DSUrgencyLabel: View {
    let urgency: DSUrgency
    var text: String? = nil

    var body: some View {
        Label(text ?? urgency.label, systemImage: urgency.symbol)
            .font(DS.Typo.caption.weight(.semibold))
            .foregroundStyle(urgency.color)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
    }
}

/// A trend delta: "+11%" green with an up arrow, "−4%" neutral or red. Improvements are always green.
///
///     DSDelta(value: 0.11)                     // +11% green
///     DSDelta(value: -0.04, higherIsBetter: false) // −4% green (e.g. resting HR)
struct DSDelta: View {
    /// Fraction (0.11 = 11%) unless `isPercent` is false, then shown as-is with `unit`.
    let value: Double
    var higherIsBetter = true
    var isPercent = true
    var unit: String = ""
    /// A worse value is shown neutral unless this is set (red only for real problems).
    var worseIsProblem = false

    private var improved: Bool { higherIsBetter ? value > 0 : value < 0 }

    var body: some View {
        let color: Color = value == 0 ? DS.Palette.secondary : (improved ? DS.Palette.good : (worseIsProblem ? DS.Palette.critical : DS.Palette.secondary))
        let shown = isPercent ? (abs(value) * 100).formatted(.number.precision(.fractionLength(0))) + "%"
                              : abs(value).formatted(.number.precision(.fractionLength(0...1))) + unit
        Label((value > 0 ? "+" : value < 0 ? "−" : "") + shown,
              systemImage: value > 0 ? "arrow.up.right" : value < 0 ? "arrow.down.right" : "equal")
            .labelStyle(.titleAndIcon)
            .font(DS.Typo.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1)
    }
}
