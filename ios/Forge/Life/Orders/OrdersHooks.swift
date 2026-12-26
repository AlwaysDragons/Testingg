import SwiftUI

/// Gmail scan + USPS refresh once the dashboard has loaded and each time the app comes to the front
/// (each at most every 30 minutes; nothing runs until Gmail or USPS is set up).
@MainActor
private struct OrdersRefreshModifier: ViewModifier {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .task(id: store.hasLoaded) {
                if store.hasLoaded { await OrdersStore.shared.foreground(store: store, model: model) }
            }
            .onChange(of: phase) { _, new in
                if new == .active, store.hasLoaded {
                    Task { await OrdersStore.shared.foreground(store: store, model: model) }
                }
            }
    }
}

extension View {
    /// Orders and packages: background Gmail scan and USPS tracking (Life/Orders).
    func ordersRefresh() -> some View { modifier(OrdersRefreshModifier()) }
}

extension OrdersStore {
    /// The assistant's one line about packages (nil when nothing is tracked or the area is locked).
    static func contextLine(store: LifeStore, areaLock: AreaLock?) -> String? {
        let s = OrdersStore.shared
        guard let a = s.area(store) else { return nil }
        if let areaLock, !areaLock.isOpen(a) { return nil }
        if areaLock == nil, AreaLock.isLocked(a) { return nil }
        return s.summary(store).contextLine()
    }
}
