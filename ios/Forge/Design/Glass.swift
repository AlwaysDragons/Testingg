import SwiftUI

/// Liquid Glass where the system has it (iOS 26+, built with the iOS 26 SDK), a material elsewhere.
/// Feature code uses these instead of calling the glass APIs directly.
/// Glass is for floating controls only (tab bar, toolbar, ask bar), never behind body text.
/// With Reduce Transparency on, glass becomes a solid raised surface with a hairline edge.
extension View {
    func dsGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(DSGlassModifier(shape: shape, interactive: interactive))
    }

    /// The tab bar shrinks while you scroll down (iOS 26+), only when `DS.Layout.minimizesTabBar` is on.
    /// Off by default: the collapsed tab button covered the leading edge of rows.
    @ViewBuilder func dsMinimizingTabBar() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.tabBarMinimizeBehavior(DS.Layout.minimizesTabBar ? .onScrollDown : .never)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

/// See `View.dsGlass(in:interactive:)`.
struct DSGlassModifier<S: Shape>: ViewModifier {
    let shape: S
    var interactive = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(DS.Palette.elevated, in: shape)
                .overlay(shape.stroke(DS.Palette.hairlineStrong, lineWidth: 1))
        } else {
            glass(content)
        }
    }

    @ViewBuilder private func glass(_ content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
        #else
        content.background(.regularMaterial, in: shape)
        #endif
    }
}
