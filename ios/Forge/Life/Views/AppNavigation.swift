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

extension Area {
    /// A stand-in for redacted loading cards (never saved).
    static let placeholder = Area(id: UUID(), name: "Loading", icon: "circle", color: nil, kind: "custom", config: .object([:]),
                                  sortOrder: 0, pinned: true, hidden: false, createdAt: .distantPast, updatedAt: .distantPast)
}
