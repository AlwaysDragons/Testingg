import SwiftUI

// Home widget state: the saved layout (phone + cloud, with undo) and the in-place action Undo bar.

/// The Home layout: saved on the phone (`home.layout`, the same key the first Home used, migrated to
/// version 2 on first read) and in the cloud as `user_settings.features.home_layout` (a JSON string,
/// so no schema change is needed). The newer copy wins. Layout edits can be undone.
@Observable
@MainActor
final class HomeLayoutStore {
    static let shared = HomeLayoutStore()
    static let defaultsKey = "home.layout"
    static let cloudKey = "home_layout"

    private(set) var layout: HomeWidgetLayout
    private(set) var history: [HomeWidgetLayout] = []
    var canUndo: Bool { !history.isEmpty }

    @ObservationIgnored weak var store: LifeStore?
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let raw = defaults.string(forKey: Self.defaultsKey) ?? ""
        if let saved = HomeWidgetLayout.decode(raw) {
            if raw.contains("\"version\"") {
                layout = saved
            } else {
                // First Home layout: migrated once, keeping every card and its place; the new widgets go after.
                layout = saved.addingMissingDefaults()
                defaults.set(layout.encoded, forKey: Self.defaultsKey)
            }
        } else {
            layout = HomeWidgetLayout.defaultLayout()
        }
    }

    /// Saves a new layout (phone now, cloud shortly after). `undoable` keeps the old one for Undo.
    func save(_ new: HomeWidgetLayout, undoable: Bool = true, now: Date = Date()) {
        guard new != layout else { return }
        if undoable {
            history.append(layout)
            if history.count > 20 { history.removeFirst(history.count - 20) }
        }
        var n = new
        n.updatedAt = now
        layout = n
        defaults.set(n.encoded, forKey: Self.defaultsKey)
        schedulePush()
    }

    /// Edits the layout in place: `HomeLayoutStore.shared.edit { $0.remove(id) }`.
    func edit(undoable: Bool = true, _ change: (inout HomeWidgetLayout) -> Void) {
        var copy = layout
        change(&copy)
        save(copy, undoable: undoable)
    }

    func undo() {
        guard let previous = history.popLast() else { return }
        var p = previous
        p.updatedAt = Date()
        layout = p
        defaults.set(p.encoded, forKey: Self.defaultsKey)
        schedulePush()
    }

    /// Back to the starting widgets (areas keep their own order). Undoable.
    func resetToDefault() {
        var d = HomeWidgetLayout.defaultLayout()
        d.smartOrder = layout.smartOrder
        save(d)
    }

    /// Takes the cloud copy when it's newer than the phone's (another device changed Home).
    func adoptCloud(_ settings: UserSettings?) {
        guard let raw = settings?.features[Self.cloudKey]?.string, let cloud = HomeWidgetLayout.decode(raw),
              cloud.updatedAt > layout.updatedAt else { return }
        layout = cloud
        defaults.set(cloud.encoded, forKey: Self.defaultsKey)
    }

    /// Pushes the layout to `user_settings.features.home_layout` (debounced). Signed out: phone only.
    private func schedulePush() {
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self, let store = self.store, let s = store.settings else { return }
            if s.features[Self.cloudKey]?.string == self.layout.encoded { return }
            await store.updateSettings(["features": s.features.setting(Self.cloudKey, .string(self.layout.encoded))])
        }
    }
}

// MARK: - Undo for in-place actions

/// The last in-place widget action ("Checked off", "Added 16 fl oz"), undoable for a few seconds.
/// Same window and look as the Reminders `UndoBar`; works for any action through a closure.
@Observable
@MainActor
final class WidgetUndo {
    struct Pending: Identifiable, Equatable {
        let id = UUID()
        let message: String
    }

    private(set) var pending: Pending?
    @ObservationIgnored private var undoAction: (() async -> Void)?
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// Nanoseconds the Undo stays up.
    @ObservationIgnored var window: UInt64 = 5_000_000_000

    /// Shows "message · Undo". A newer action replaces the older one (which then can't be undone).
    func show(_ message: String, undo: @escaping () async -> Void) {
        timer?.cancel()
        let p = Pending(message: message)
        pending = p
        undoAction = undo
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: self?.window ?? 5_000_000_000)
            guard !Task.isCancelled, let self, self.pending?.id == p.id else { return }
            self.pending = nil
            self.undoAction = nil
        }
    }

    func undo() async {
        timer?.cancel()
        let action = undoAction
        pending = nil
        undoAction = nil
        await action?()
        DS.Haptics.tap()
    }

    func dismiss() {
        timer?.cancel()
        pending = nil
        undoAction = nil
    }
}

/// "Done · Undo" above the bottom edge (same look as `UndoBar`).
struct WidgetUndoBar: View {
    let undo: WidgetUndo

    var body: some View {
        if let p = undo.pending {
            HStack {
                Text(p.message).font(DS.Typo.body).dsLineLimit(1)
                Spacer()
                Button("Undo") { Task { await undo.undo() } }
                    .font(DS.Typo.bodyEmphasis)
                    .frame(minHeight: DS.Layout.minTouch)
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, DS.Space.xs)
            .background(DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .padding(.horizontal, DS.Space.m)
            .padding(.bottom, DS.Space.s)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .animation(DS.Motion.spring, value: p.id)
            .accessibilityElement(children: .combine)
        }
    }
}
