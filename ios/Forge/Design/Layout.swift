import SwiftUI
import UIKit

// Screen chrome: the bottom dock (ask bar + tab bar as one area), the top scroll edge,
// the app accent and the Automatic / Light / Dark appearance.

// MARK: - Bottom dock

extension View {
    /// Pins controls (the ask bar) to the bottom as one solid area that runs down behind the tab bar.
    /// Content scrolls clear of it (safe-area inset, so the last row stays reachable) and never shows
    /// through: the dock has an opaque background with a short fade above it.
    ///
    ///     .dsBottomDock(isPresented: cloud.isSignedIn) { ChatBar() }
    func dsBottomDock<Dock: View>(isPresented: Bool = true, @ViewBuilder content: @escaping () -> Dock) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if isPresented {
                content()
                    .frame(maxWidth: .infinity)
                    .padding(.top, DS.Space.xs)
                    .background(DSDockBackground())
            }
        }
    }

    /// A solid background behind the navigation bar once content scrolls under it, so the top-right
    /// toolbar buttons never sit on top of text. Applied by `dsScreen()`.
    @ViewBuilder func dsScrollEdge() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.scrollEdgeEffectStyle(.hard, for: .top)
        } else {
            self.toolbarBackground(DS.Palette.chrome, for: .navigationBar)
        }
        #else
        self.toolbarBackground(DS.Palette.chrome, for: .navigationBar)
        #endif
    }

    /// Tints buttons, links, toggles and selection with the accent from Settings → Appearance,
    /// on every background style (Plain included). Applied once at the root.
    func dsAccentTint() -> some View { modifier(DSAccentTint()) }

    /// Applies Settings → Appearance → Mode (Automatic / Light / Dark) to the whole app, sheets included.
    /// Applied once at the root.
    func dsAppearance() -> some View { modifier(DSAppearanceModifier()) }
}

/// Opaque dock fill with a fade on top. Extends under the home indicator and tab bar.
struct DSDockBackground: View {
    var body: some View {
        DS.Palette.chrome
            .overlay(alignment: .top) {
                LinearGradient(colors: [DS.Palette.chrome.opacity(0), DS.Palette.chrome], startPoint: .top, endPoint: .bottom)
                    .frame(height: DS.Layout.edgeFade)
                    .offset(y: -DS.Layout.edgeFade)
                    .allowsHitTesting(false)
            }
            .ignoresSafeArea(edges: .bottom)
            .accessibilityHidden(true)
    }
}

// MARK: - Accent

/// See `View.dsAccentTint()`.
struct DSAccentTint: ViewModifier {
    @AppStorage(DSThemeKeys.accent) private var accent: DSBackgroundAccent = .default
    func body(content: Content) -> some View { content.tint(accent.color) }
}

// MARK: - Appearance (Automatic / Light / Dark)

enum DSAppearance: String, CaseIterable, Identifiable {
    case automatic, light, dark

    var id: String { rawValue }
    static let `default` = DSAppearance.automatic

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// For `preferredColorScheme` (nil follows the system).
    var colorScheme: ColorScheme? {
        switch self {
        case .automatic: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .automatic: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// See `View.dsAppearance()`. Sets the window's style rather than `preferredColorScheme(nil)`,
/// which doesn't switch back to the system setting reliably on iOS 17.
struct DSAppearanceModifier: ViewModifier {
    @AppStorage(DSThemeKeys.appearance) private var appearance: DSAppearance = .default

    func body(content: Content) -> some View {
        content
            .onAppear { apply(appearance) }
            .onChange(of: appearance) { _, new in apply(new) }
    }

    @MainActor private func apply(_ value: DSAppearance) {
        for scene in UIApplication.shared.connectedScenes {
            guard let scene = scene as? UIWindowScene else { continue }
            for window in scene.windows { window.overrideUserInterfaceStyle = value.interfaceStyle }
        }
    }
}

/// Settings row: Automatic / Light / Dark.
struct DSAppearancePicker: View {
    @AppStorage(DSThemeKeys.appearance) private var appearance: DSAppearance = .default

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text("Mode").font(DS.Typo.body)
            Picker("Mode", selection: $appearance) {
                ForEach(DSAppearance.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: appearance) { _, _ in DS.Haptics.selection() }
            Text(appearance == .automatic ? "Follows your iPhone's light and dark setting" : "Always \(appearance.title.lowercased())")
                .font(DS.Typo.caption)
                .foregroundStyle(DS.Palette.secondary)
        }
        .padding(.vertical, DS.Space.xs)
    }
}

// MARK: - Haptics

/// Settings row: Haptics on / off (`DSHapticsPreference`). Every `DS.Haptics` call follows it.
struct DSHapticsToggle: View {
    @AppStorage(DSHapticsPreference.key) private var enabled = true

    var body: some View {
        Toggle(isOn: $enabled) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text("Haptics").font(DS.Typo.body)
                Text(enabled ? "Light taps when you check things off and switch options" : "Off · no vibration in Forge")
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.secondary)
            }
        }
        .onChange(of: enabled) { _, on in if on { DS.Haptics.success() } }   // a sample when turned back on
    }
}
