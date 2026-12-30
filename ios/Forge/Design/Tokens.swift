import SwiftUI
import UIKit

/// Design tokens ("New look"). Feature views use only these and the components in `Design/`:
/// no hardcoded colors, fonts, spacing or radii in feature code.
/// (The existing Forge screens keep their own `Theme`; they are untouched.)
///
/// Quick map of the design system (see `ComponentGallery.swift` for every piece, light and dark):
/// - Tokens: `DS.Palette`, `DS.Space`, `DS.Radius`, `DS.Typo`, `DS.Motion`, `DS.Chart`, `DS.Layout`, `DSArea`
/// - Surfaces: `.dsCard(level:padding:)`, `.dsSurface(_:radius:)`, `DSSurfaceLevel`, `.dsGlass(in:)` (floating controls only)
/// - Type: `DSNumber`, `StatView`, `SectionHeader`
/// - Controls: `DSButtonStyle` (`.dsPrimary` / `.dsSecondary` / `.dsQuiet`), `DSButton`, `DSChip`, `DSUrgency`, `DSUrgencyLabel`, `DSIconBadge`
/// - Data: `DSRing`, `DSProgressBar`, `DSSplitBar`, `DSSparkline`, `DSWeekDots`, `DSMiniTimeline`
/// - States: `DSSkeleton` / `.dsSkeleton(_:)`, `DSEmptyState`, `DSStaleLabel`, `DSErrorState`
/// - Layout: `.dsScreen()`, `.dsBottomDock { }`, `.dsScrollEdge()`, `.dsAccentTint()`, `.dsAppearance()`, `DSAppearance`
enum DS {
    // MARK: Color: near-neutral base, one signature color per area, status colors for meaning only

    enum Palette {
        // Surfaces, three levels (see `DSSurfaceLevel`).

        /// Level 0. Screen background: near-white / near-black.
        static let background = Color(light: 0xF2F2F5, dark: 0x0B0B0D)
        /// Level 1. Cards: one tone step off the background. Nearly opaque, so body text never sits on
        /// a busy background (Aurora, Glow); the style shows through only as a faint tint.
        static let surface = Color(light: 0xFFFFFF, dark: 0x18181B, lightAlpha: 0.97, darkAlpha: 0.96)
        /// Inputs, pressed states and inset fills inside a card (one step "into" the card in light mode).
        static let raised = Color(light: 0xEDEDF0, dark: 0x26262B)
        /// Level 2. Raised cards: sheets inside a screen, popovers, the hero card. One more step up.
        static let elevated = Color(light: 0xFFFFFF, dark: 0x222226)
        /// 1 px edge on cards. Gives depth without a border or heavy shadow.
        static let hairline = Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.08)
        /// Edge for raised surfaces and selected outlines.
        static let hairlineStrong = Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.14, darkAlpha: 0.13)
        /// Solid fill behind bars and the bottom dock (scroll edges), so content never shows through.
        static let chrome = Color(light: 0xF2F2F5, dark: 0x0B0B0D)

        // Text.
        static let primary = Color.primary
        /// Secondary text. Opaque and higher contrast than the system `.secondary`: ≥ 5:1 on background,
        /// surface and raised in both modes, and ≥ 4.5:1 over every background style.
        static let secondary = Color(light: 0x55555B, dark: 0xA8A8B0)
        /// Least important text (disabled labels, placeholders in charts). Still ≥ 4.5:1 on cards.
        static let tertiary = Color(light: 0x6B6B71, dark: 0x8C8C94)

        /// The accent: Settings → Appearance → Accent (blue by default). Tints buttons, links and
        /// selection on every background style, Plain included. Areas use `area(...)` instead.
        static var accent: Color {
            let raw = UserDefaults.standard.string(forKey: DSThemeKeys.accent) ?? ""
            return (DSBackgroundAccent(rawValue: raw) ?? .default).color
        }

        // Status: color signals meaning only, and always comes with an icon or text (see `DSUrgency`).
        /// Done, improvements, PRs, "up" trends.
        static let positive = Color(light: 0x23925F, dark: 0x3CC48A)
        /// Needs attention soon.
        static let warning = Color(light: 0xB8740F, dark: 0xF0A63E)
        /// Problems only: overdue, failed, errors. Never for decoration or PRs.
        static let critical = Color(light: 0xD92D20, dark: 0xFF5A4F)

        /// Alias of `positive`: improvements and PRs are green everywhere.
        static var good: Color { positive }
        /// Alias of `warning`.
        static var attention: Color { warning }
        /// Alias of `critical`: red means a problem.
        static var problem: Color { critical }

        /// An area's accent from `areas.color`, falling back to the kind's signature color.
        /// Prefer `area(for: area)`: it also knows the name, so "Lawn Bros" and "Health" (kind custom) get
        /// green and pink instead of gray.
        static func area(hex: String?, kind: String = "custom") -> Color {
            area(name: nil, kind: kind, hex: hex)
        }

        /// The signature color of an area (Gym coral, Health pink, Lawn Bros green, ...).
        static func area(_ area: DSArea) -> Color { area.color }

        /// An area's color by name and kind: a stored color wins (except the old default gray), then the
        /// signature color by name ("Lawn Bros", "Health", "YMCA pay"...), then by kind.
        static func area(name: String?, kind: String, hex: String?) -> Color {
            if let hex, let rgb = RGB(hex: hex), rgb.hex != AreaPalette.neutralHex { return Color(rgb: rgb) }
            if let match = DSArea.match(name: name, kind: kind) { return match.color }
            // Nothing matched: an explicit color (gray included, e.g. the editor's Gray swatch) or the kind default.
            return Color(rgb: RGB(hex: hex) ?? RGB(hex: AreaPalette.defaultHex(forKind: kind))!)
        }

        /// The color for a dashboard area row (`Area` from Supabase).
        static func area(for area: Area) -> Color {
            self.area(name: area.name, kind: area.kind, hex: area.color)
        }

        /// Same, for a lookup that may find no area (no area → neutral gray, as before).
        static func area(for area: Area?) -> Color {
            guard let area else { return Color(rgb: RGB(hex: AreaPalette.neutralHex)!) }
            return self.area(for: area)
        }
    }

    // MARK: Spacing: 8pt grid

    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let sm: CGFloat = 12
        static let m: CGFloat = 16
        static let l: CGFloat = 24
        static let xl: CGFloat = 32
        static let xxl: CGFloat = 48
        /// Padding for the one most important card on a screen, so it carries more weight than the rest.
        static let hero: CGFloat = 24
        /// Between groups of cards ("more air between groups, less dead space inside cards").
        static let group: CGFloat = 28
    }

    // MARK: Shape

    enum Radius {
        static let card: CGFloat = 20
        static let control: CGFloat = 12
        /// Icon badges and small tiles.
        static let badge: CGFloat = 8
        /// Chips are capsules; this is for square-ish chips.
        static let chip: CGFloat = 8
        /// Matching inner corner for a shape inset `padding` inside a card, so the curves stay concentric.
        static func inner(padding: CGFloat, outer: CGFloat = card) -> CGFloat { max(4, outer - padding) }
    }

    // MARK: Type: one scale. Dynamic Type aware.

    enum Typo {
        /// Hero stat: big rounded number with aligned digits.
        static let hero = Font.system(.largeTitle, design: .rounded, weight: .semibold).monospacedDigit()
        /// Same as `hero` (name used by `DSNumber`).
        static let heroNumber = hero
        /// Second-tier stat (wide widgets, list headers).
        static let largeNumber = Font.system(.title, design: .rounded, weight: .semibold).monospacedDigit()
        /// Stat inside a row or small widget.
        static let number = Font.system(.title3, design: .rounded, weight: .semibold).monospacedDigit()
        /// Inline number at body size.
        static let smallNumber = Font.system(.body, design: .rounded, weight: .semibold).monospacedDigit()
        /// Screen and card titles.
        static let title = Font.system(.title2, design: .default, weight: .semibold)
        /// Widget / card header.
        static let headline = Font.headline
        static let body = Font.body
        static let bodyEmphasis = Font.body.weight(.semibold)
        /// Detail lines under a title (pair with `DS.Palette.secondary`).
        static let secondary = Font.subheadline
        static let caption = Font.footnote
        /// Chips, axis labels, week-dot letters.
        static let micro = Font.caption2.weight(.medium)
    }

    // MARK: Motion: fast, never blocking. Every token respects Reduce Motion.

    enum Motion {
        private static var reduce: Bool { UIAccessibility.isReduceMotionEnabled }
        /// With Reduce Motion on, springs become a short fade-speed ease (no overshoot or travel feel).
        static var spring: Animation {
            reduce ? .easeInOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.86)
        }
        static var quick: Animation {
            reduce ? .easeInOut(duration: 0.12) : .spring(response: 0.25, dampingFraction: 0.9)
        }
        /// Default for state changes (expand, reorder, swap content).
        static var standard: Animation { spring }
        /// Tile → page and other larger moves.
        static var emphasized: Animation {
            reduce ? .easeInOut(duration: 0.18) : .spring(response: 0.45, dampingFraction: 0.82)
        }
        /// Numbers rolling (`contentTransition(.numericText())`).
        static var number: Animation { reduce ? .easeInOut(duration: 0.1) : .snappy(duration: 0.3) }
        /// Rings and bars filling.
        static var fill: Animation { reduce ? .easeInOut(duration: 0.15) : .easeOut(duration: 0.6) }
        /// Skeleton shimmer period (paused with Reduce Motion).
        static let shimmerDuration: Double = 1.2
    }

    // MARK: Data visuals: one shared style for rings, bars, sparklines, dots and timelines

    enum Chart {
        static let lineWidth: CGFloat = 2
        static let ringWidth: CGFloat = 6
        static let barHeight: CGFloat = 8
        /// Unfilled part of a ring or bar, as an opacity of the series color.
        static let trackOpacity: Double = 0.2
        /// Area under a sparkline / the "scheduled" part of a split bar.
        static let fillOpacity: Double = 0.14
        static let scheduledOpacity: Double = 0.38
        static let dotSize: CGFloat = 10
    }

    // MARK: Layout

    enum Layout {
        /// Minimum touch target.
        static let minTouch: CGFloat = 44
        /// Fade above the bottom dock and below the top bar.
        static let edgeFade: CGFloat = 20
        /// The floating tab bar collapses to a single button on scroll (iOS 26) only when this is true.
        /// Off: the collapsed button covered the leading edge of rows.
        static let minimizesTabBar = false
    }

    // MARK: Icons: SF Symbols, one weight

    static let symbolWeight = Font.Weight.medium

    // MARK: Haptics

    /// Every haptic in the app goes through here, so Settings → Appearance → Haptics turns them all off.
    @MainActor
    enum Haptics {
        private static func isEnabled() -> Bool { DSHapticsPreference.isEnabled() }

        static func success() { guard isEnabled() else { return }; UINotificationFeedbackGenerator().notificationOccurred(.success) }
        static func tap() { guard isEnabled() else { return }; UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        static func warning() { guard isEnabled() else { return }; UINotificationFeedbackGenerator().notificationOccurred(.warning) }
        static func selection() { guard isEnabled() else { return }; UISelectionFeedbackGenerator().selectionChanged() }
    }
}

/// Settings → Appearance → Haptics. On unless the switch is turned off; `DS.Haptics` checks it every time.
enum DSHapticsPreference {
    /// UserDefaults key (`@AppStorage` in the Settings row).
    static let key = "appearance.haptics"

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }
}

// MARK: - Areas

/// The signature areas. Each has one color (icon badge, chart, main button) and one symbol.
/// `DSArea.match(name:kind:)` maps a dashboard area or widget to its signature.
enum DSArea: String, CaseIterable, Identifiable, Sendable {
    case gym, health, nutrition, lawnBros, money, calendar, tasks, people, habits, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gym: return "Gym"
        case .health: return "Health"
        case .nutrition: return "Nutrition"
        case .lawnBros: return "Lawn Bros"
        case .money: return "Money"
        case .calendar: return "Calendar"
        case .tasks: return "Tasks"
        case .people: return "People"
        case .habits: return "Habits"
        case .custom: return "Custom"
        }
    }

    /// Light/dark pair: the light value is deeper so badges and bars hold up on white.
    var color: Color {
        switch self {
        case .gym: return Color(light: 0xE0533F, dark: 0xFF7B63)        // coral
        case .health: return Color(light: 0xD6337A, dark: 0xFF6FA8)     // pink
        case .nutrition: return Color(light: 0x0B93AD, dark: 0x3DD3EA)  // cyan
        case .lawnBros: return Color(light: 0x24924A, dark: 0x4BD27B)   // green
        case .money: return Color(light: 0xA97A00, dark: 0xF5C243)      // gold
        case .calendar, .tasks: return Color(light: 0x2F6BEA, dark: 0x6B98FF) // blue
        case .people: return Color(light: 0x7B4FE0, dark: 0xB08CFF)     // purple
        case .habits: return Color(light: 0xD06A0A, dark: 0xFF9F43)     // orange
        case .custom: return DS.Palette.accent
        }
    }

    /// One hex per area (the dark value) for places that store a single color (widgets, `areas.color`).
    var hex: String {
        switch self {
        case .gym: return "#FF7B63"
        case .health: return "#FF6FA8"
        case .nutrition: return "#3DD3EA"
        case .lawnBros: return "#4BD27B"
        case .money: return "#F5C243"
        case .calendar, .tasks: return "#6B98FF"
        case .people: return "#B08CFF"
        case .habits: return "#FF9F43"
        case .custom: return AreaPalette.fallback
        }
    }

    var symbol: String {
        switch self {
        case .gym: return "dumbbell"
        case .health: return "heart"
        case .nutrition: return "fork.knife"
        case .lawnBros: return "leaf"
        case .money: return "dollarsign"
        case .calendar: return "calendar"
        case .tasks: return "checklist"
        case .people: return "person.2"
        case .habits: return "flame"
        case .custom: return "square.grid.2x2"
        }
    }

    /// Signature for an area by name first ("Lawn Bros", "YMCA pay", "Health"), then by kind.
    /// Nil when nothing matches (custom areas keep their own color).
    static func match(name: String?, kind: String? = nil) -> DSArea? {
        if let n = name?.lowercased() {
            let rules: [(DSArea, [String])] = [
                (.lawnBros, ["lawn", "customer"]),
                (.health, ["health", "sleep", "recovery", "readiness"]),
                (.nutrition, ["nutrition", "food", "meal", "water", "protein"]),
                (.money, ["money", "pay", "ymca", "finance", "budget", "expense", "income"]),
                (.people, ["people", "friend", "family"]),
                (.habits, ["habit"]),
                (.calendar, ["calendar", "schedule"]),
                (.tasks, ["task", "reminder", "today", "to-do", "todo"]),
                (.gym, ["gym", "lift", "workout", "training"]),
            ]
            for (area, words) in rules where words.contains(where: { n.contains($0) }) { return area }
        }
        switch kind {
        case "gym": return .gym
        case "health": return .health
        case "finance": return .money
        case "tasks": return .tasks
        case "habits": return .habits
        case "nutrition": return .nutrition
        case "people": return .people
        case "calendar": return .calendar
        case "lead", "customer", "job", "quote": return .lawnBros
        default: return nil
        }
    }
}

// MARK: - Surfaces

/// The three surface levels. `.background` is the screen, `.card` sits on it, `.raised` sits on cards
/// (or marks the one hero card). Glass is not a level: it's only for floating controls (`dsGlass`).
enum DSSurfaceLevel: Sendable {
    case background, card, raised

    var fill: Color {
        switch self {
        case .background: return DS.Palette.background
        case .card: return DS.Palette.surface
        case .raised: return DS.Palette.elevated
        }
    }

    var edge: Color {
        switch self {
        case .background: return .clear
        case .card: return DS.Palette.hairline
        case .raised: return DS.Palette.hairlineStrong
        }
    }
}

extension Color {
    /// A color that adapts to light and dark mode.
    init(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) {
        self = Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(rgbHex: dark).withAlphaComponent(darkAlpha)
                : UIColor(rgbHex: light).withAlphaComponent(lightAlpha)
        })
    }

    init(rgb: RGB) {
        self = Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1)
    }
}

private extension UIColor {
    convenience init(rgbHex v: UInt32) {
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}

extension View {
    /// Standard screen background for new screens: the style chosen in Settings → Appearance
    /// (Plain, Aurora, Glow, Dusk, Area tint; see `BackgroundTheme.swift`), plus a solid scroll edge
    /// behind the top bar so toolbar buttons never sit on top of content.
    func dsScreen() -> some View {
        // Extra room under the last row so it always scrolls clear of the tab bar and bottom dock.
        contentMargins(.bottom, DS.Space.xl, for: .scrollContent)
            .background(DSScreenBackground().ignoresSafeArea())
            .dsScrollEdge()
    }

    /// Line limit that relaxes at accessibility text sizes, so large type wraps instead of truncating.
    func dsLineLimit(_ lines: Int = 1) -> some View {
        modifier(DSLineLimit(lines: lines))
    }

    /// Free-standing text field (outside a Form): same surface and 20pt radius as cards, so fields
    /// read the same as the rounded Form rows on other sheets.
    func dsField() -> some View {
        self.padding(DS.Space.m)
            .dsSurface(.card)
    }

    /// Card: padding, full width, the level's fill, 20pt radius and a hairline edge.
    /// `.dsCard()` is a level-1 card; `.dsCard(level: .raised, padding: DS.Space.hero)` is a hero card.
    func dsCard(level: DSSurfaceLevel = .card, padding: CGFloat = DS.Space.m) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsSurface(level)
    }

    /// Just the surface (fill, edge, raised shadow in light mode) without padding or sizing.
    func dsSurface(_ level: DSSurfaceLevel = .card, radius: CGFloat = DS.Radius.card) -> some View {
        modifier(DSSurfaceModifier(level: level, radius: radius))
    }
}

/// See `View.dsSurface(_:radius:)`.
struct DSSurfaceModifier: ViewModifier {
    let level: DSSurfaceLevel
    var radius: CGFloat = DS.Radius.card
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(level.fill, in: shape)
            .overlay(shape.strokeBorder(level.edge, lineWidth: 1 / max(displayScale, 1)))
            // Raised gets a soft lift in light mode only; in dark mode the tone step does the work.
            .shadow(color: .black.opacity(level == .raised && scheme == .light ? 0.06 : 0), radius: 10, y: 3)
    }
}

/// See `View.dsLineLimit(_:)`.
struct DSLineLimit: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    let lines: Int
    func body(content: Content) -> some View {
        content.lineLimit(typeSize.isAccessibilitySize ? lines + 2 : lines)
    }
}
