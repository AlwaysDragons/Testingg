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

/// Re-tapping the tab you're on, like any iPhone app: the tab goes back to its first screen, or scrolls
/// to the top when it's already there. Each tab counts its re-taps; its screens watch their own count.
struct TabReselects: Equatable {
    private var counts: [AppTab: Int] = [:]

    func count(_ tab: AppTab) -> Int { counts[tab, default: 0] }
    mutating func bump(_ tab: AppTab) { counts[tab, default: 0] += 1 }

    /// A tap in the tab bar: switches to `new`, or counts a re-tap when `new` is already selected.
    /// True when the tab changed (worth a selection haptic).
    @discardableResult
    static func tap(_ new: AppTab, selected: inout AppTab, reselects: inout TabReselects) -> Bool {
        guard new != selected else {
            reselects.bump(new)
            return false
        }
        selected = new
        return true
    }
}

/// What a re-tap does on a tab's screen.
enum TabReselectAction: Equatable {
    /// Something is pushed: go back to the tab's first screen.
    case popToRoot
    /// Already on the first screen: scroll to the top.
    case scrollToTop
    /// Leave it (an Undo is waiting, so the screen must not be rebuilt).
    case stay

    static func decide(atRoot: Bool, pushed: Bool, busy: Bool = false) -> TabReselectAction {
        if busy { return .stay }
        return pushed || !atRoot ? .popToRoot : .scrollToTop
    }
}

private struct TabReselectsKey: EnvironmentKey {
    static let defaultValue = TabReselects()
}

extension EnvironmentValues {
    /// Re-taps per tab (see `TabReselects`).
    var tabReselects: TabReselects {
        get { self[TabReselectsKey.self] }
        set { self[TabReselectsKey.self] = newValue }
    }
}

extension Area {
    /// A stand-in for redacted loading cards (never saved).
    static let placeholder = Area(id: UUID(), name: "Loading", icon: "circle", color: nil, kind: "custom", config: .object([:]),
                                  sortOrder: 0, pinned: true, hidden: false, createdAt: .distantPast, updatedAt: .distantPast)
}
