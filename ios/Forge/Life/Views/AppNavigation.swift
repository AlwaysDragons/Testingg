import SwiftUI

/// The main tabs, so any screen can switch tabs instead of opening a second copy as a sheet.
enum AppTab: Hashable { case home, today, settings }

private struct SelectTabKey: EnvironmentKey {
    static let defaultValue: (AppTab) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Switches the main tab (e.g. Home's calendar row opens the Today tab).
    var selectTab: (AppTab) -> Void {
        get { self[SelectTabKey.self] }
        set { self[SelectTabKey.self] = newValue }
    }
}
