import SwiftUI

/// Liquid Glass where the system has it (iOS 26+, built with the iOS 26 SDK), a material elsewhere.
/// Feature code uses these instead of calling the glass APIs directly.
extension View {
    @ViewBuilder func dsGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
        }
        #else
        self.background(.regularMaterial, in: shape)
        #endif
    }

    /// The tab bar shrinks while you scroll down, giving content the room (iOS 26+).
    @ViewBuilder func dsMinimizingTabBar() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
