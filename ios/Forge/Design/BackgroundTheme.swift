import SwiftUI
import Combine

// Screen background styles (Settings → Appearance → Background / Accent).
// Every screen gets the chosen style through `dsScreen()`. Cards (`dsCard`, `DSCard`, list rows on
// `DS.Palette.surface`) are nearly opaque, so body text always sits on a calm surface; the style shows
// only around and faintly through them. The accent also tints controls (`dsAccentTint()`), so it
// does something on every style, Plain included. Light, dark and Automatic: `DSAppearance`.
//
// Contrast: tint strengths are capped so `DS.Palette.secondary` stays at or above 4.5:1 on the
// brightest (dark mode) or darkest (light mode) point of every style, on cards and on the bare background.

/// The background drawn behind every screen.
enum DSBackgroundStyle: String, CaseIterable, Identifiable {
    case plain, aurora, glow, dusk, areaTint

    var id: String { rawValue }
    static let `default` = DSBackgroundStyle.aurora

    var title: String {
        switch self {
        case .plain: return "Plain"
        case .aurora: return "Aurora"
        case .glow: return "Glow"
        case .dusk: return "Dusk"
        case .areaTint: return "Area tint"
        }
    }

    var detail: String {
        switch self {
        case .plain: return "Solid, no color"
        case .aurora: return "Soft color that drifts slowly"
        case .glow: return "A glow from the top in your accent"
        case .dusk: return "Deep navy to black (warm white in light mode)"
        case .areaTint: return "A wash of your first pinned area's color"
        }
    }
}

/// The accent that colors the background. Same muted hues as the area colors.
enum DSBackgroundAccent: String, CaseIterable, Identifiable {
    case blue, teal, amber, coral, purple, sky

    var id: String { rawValue }
    static let `default` = DSBackgroundAccent.blue

    var title: String { rawValue.capitalized }

    var hex: String {
        switch self {
        case .blue: return "#5B8CFF"
        case .teal: return "#34C3A0"
        case .amber: return "#F2A93B"
        case .coral: return "#E86A5C"
        case .purple: return "#A47CF3"
        case .sky: return "#4FB3D9"
        }
    }

    var color: Color { Color(rgb: RGB(hex: hex)!) }

    /// The accent plus two neighbours, for Aurora's three blobs.
    var auroraColors: [Color] {
        let companions: [DSBackgroundAccent]
        switch self {
        case .blue: companions = [.purple, .sky]
        case .teal: companions = [.sky, .blue]
        case .amber: companions = [.coral, .purple]
        case .coral: companions = [.amber, .purple]
        case .purple: companions = [.blue, .coral]
        case .sky: companions = [.teal, .purple]
        }
        return ([self] + companions).map(\.color)
    }
}

/// `@AppStorage` keys for the background settings.
enum DSThemeKeys {
    static let style = "appearance.background"
    static let accent = "appearance.accent"
    /// Automatic / Light / Dark (`DSAppearance`).
    static let appearance = "appearance.colorScheme"
}

/// The background for the current settings. Used by `dsScreen()`.
struct DSScreenBackground: View {
    @AppStorage(DSThemeKeys.style) private var style: DSBackgroundStyle = .default
    @AppStorage(DSThemeKeys.accent) private var accent: DSBackgroundAccent = .default
    /// Only for Area tint: the first pinned area's color. Nil in previews and before sign-in.
    @Environment(LifeStore.self) private var store: LifeStore?

    var body: some View {
        DSBackgroundView(style: style, accent: accent, areaColor: areaColor, animated: true)
    }

    private var areaColor: Color? {
        guard style == .areaTint, let store else { return nil }
        let top = store.areas.filter { $0.pinned && !$0.hidden }.min { $0.sortOrder < $1.sortOrder }
        return top.map { DS.Palette.area(for: $0) }   // signature color, so Lawn Bros / Health aren't gray
    }
}

/// Draws one background style. `animated: false` gives a still frame (setting swatches, Reduce Motion).
struct DSBackgroundView: View {
    let style: DSBackgroundStyle
    let accent: DSBackgroundAccent
    var areaColor: Color? = nil
    var animated: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private var dark: Bool { scheme == .dark }
    private var tint: Color { areaColor ?? accent.color }

    var body: some View {
        ZStack {
            DS.Palette.background
            switch style {
            case .plain:
                EmptyView()
            case .aurora:
                aurora
            case .glow:
                EllipticalGradient(colors: [accent.color.opacity(dark ? 0.22 : 0.14), accent.color.opacity(0)],
                                   center: UnitPoint(x: 0.5, y: -0.05), startRadiusFraction: 0, endRadiusFraction: 0.75)
            case .dusk:
                LinearGradient(colors: dark ? [Color(rgbHex: 0x161D38), Color(rgbHex: 0x0E1020), Color(rgbHex: 0x0B0B0D)]
                                            : [Color(rgbHex: 0xFBF5EC), Color(rgbHex: 0xF7F2EC), Color(rgbHex: 0xF3EFEA)],
                               startPoint: .top, endPoint: .bottom)
            case .areaTint:
                LinearGradient(colors: [tint.opacity(dark ? 0.20 : 0.14), tint.opacity(dark ? 0.06 : 0.04), tint.opacity(0)],
                               startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.7))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .accessibilityHidden(true)
    }

    /// Paused (a still frame) with Reduce Motion, Low Power Mode, in the background, or in swatches.
    private var paused: Bool { !animated || reduceMotion || lowPower || scenePhase != .active }

    /// Three large radial blobs, each in its own part of the screen so their centers never stack
    /// (keeps the peak tint, and so the text contrast, bounded). 15 fps, one Canvas, no blur filter.
    private var aurora: some View {
        let colors = accent.auroraColors
        let strength = dark ? 0.15 : 0.10
        let isPaused = paused
        return TimelineView(.animation(minimumInterval: 1.0 / 15, paused: isPaused)) { timeline in
            let t = isPaused ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let span = max(size.width, size.height)
                // (center x, center y, drift x, drift y, period seconds, phase)
                let blobs: [(Double, Double, Double, Double, Double, Double)] = [
                    (0.15, 0.08, 0.12, 0.06, 47, 0.0),
                    (0.90, 0.32, 0.10, 0.08, 61, 2.1),
                    (0.30, 0.72, 0.14, 0.07, 53, 4.2)
                ]
                for (i, b) in blobs.enumerated() {
                    let w = 2 * Double.pi / b.4
                    let cx = (b.0 + b.2 * sin(t * w + b.5)) * size.width
                    let cy = (b.1 + b.3 * cos(t * w * 0.8 + b.5)) * size.height
                    let r = span * 0.55
                    let rect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
                    let c = colors[i % colors.count]
                    ctx.fill(Path(ellipseIn: rect),
                             with: .radialGradient(Gradient(colors: [c.opacity(strength), c.opacity(strength * 0.4), c.opacity(0)]),
                                                   center: CGPoint(x: cx, y: cy), startRadius: 0, endRadius: r))
                }
            }
        }
    }
}

// MARK: Settings pickers

/// Small live previews of each background style. Tap to choose.
struct DSBackgroundStylePicker: View {
    @AppStorage(DSThemeKeys.style) private var style: DSBackgroundStyle = .default
    @AppStorage(DSThemeKeys.accent) private var accent: DSBackgroundAccent = .default

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text("Background").font(DS.Typo.body)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Space.s) {
                    ForEach(DSBackgroundStyle.allCases) { option in
                        Button {
                            withAnimation(DS.Motion.quick) { style = option }
                            DS.Haptics.tap()
                        } label: {
                            VStack(spacing: DS.Space.xs) {
                                DSBackgroundView(style: option, accent: accent)
                                    .overlay(alignment: .bottom) {
                                        // A mini card, so you see how cards sit on it.
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(DS.Palette.surface)
                                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(DS.Palette.hairline, lineWidth: 1))
                                            .frame(height: 18)
                                            .padding(6)
                                    }
                                    .frame(width: 64, height: 88)
                                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                                            .strokeBorder(option == style ? accent.color : DS.Palette.raised, lineWidth: option == style ? 2 : 1)
                                    )
                                Text(option.title)
                                    .font(DS.Typo.caption)
                                    .foregroundStyle(option == style ? DS.Palette.primary : DS.Palette.secondary)
                                    .dsLineLimit()
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityHint(option.detail)
                        .accessibilityAddTraits(option == style ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
            Text(style.detail).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
        }
        .padding(.vertical, DS.Space.xs)
    }
}

/// Accent swatches that tint the background.
struct DSBackgroundAccentPicker: View {
    @AppStorage(DSThemeKeys.style) private var style: DSBackgroundStyle = .default
    @AppStorage(DSThemeKeys.accent) private var accent: DSBackgroundAccent = .default

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text("Accent").font(DS.Typo.body)
            HStack(spacing: DS.Space.s) {
                ForEach(DSBackgroundAccent.allCases) { option in
                    Button {
                        withAnimation(DS.Motion.quick) { accent = option }
                        DS.Haptics.tap()
                    } label: {
                        Circle()
                            .fill(option.color)
                            .frame(width: 32, height: 32)
                            .padding(3)
                            .overlay(Circle().strokeBorder(option == accent ? DS.Palette.primary : .clear, lineWidth: 2))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.title)
                    .accessibilityAddTraits(option == accent ? .isSelected : [])
                }
            }
            Text(caption).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
        }
        .padding(.vertical, DS.Space.xs)
    }

    private var caption: String {
        switch style {
        case .plain: return "Colors buttons, links and highlights; the background stays solid"
        case .dusk: return "Colors buttons and highlights; Dusk keeps its own navy"
        case .areaTint: return "Colors buttons and highlights, and the background when no area is pinned"
        default: return "Colors the background, buttons and highlights"
        }
    }
}

extension Color {
    /// One fixed sRGB color from 0xRRGGBB.
    init(rgbHex v: UInt32, opacity: Double = 1) {
        self = Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
                     blue: Double(v & 0xFF) / 255, opacity: opacity)
    }
}

#Preview("Backgrounds") {
    ScrollView {
        VStack(spacing: DS.Space.m) {
            DSBackgroundStylePicker()
            DSBackgroundAccentPicker()
            DSCard { Text("Card on the background").font(DS.Typo.body) }
        }
        .padding()
    }
    .dsScreen()
}
