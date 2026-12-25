import SwiftUI
import UniformTypeIdentifiers

// Editing Home like the iPhone Home Screen: long-press empty space to enter edit mode, drag to
// reorder, resize, remove, "+" opens a gallery with live previews of your real data, and a
// settings sheet per widget. Every layout change can be undone and syncs (HomeLayoutStore).

// MARK: - Grid

/// Home's widgets and area cards in a 2-column grid (small 1×1, wide 2×1, large 2×2).
struct HomeWidgetGrid<AreaTile: View>: View {
    let entries: [HomeEntry]
    @Binding var editing: Bool
    var covered: Set<String> = []
    /// Area cards set to Wide in their card options.
    var areaWide: Set<UUID> = []
    /// The minute Home was last redrawn (passed on so widgets with times left recompute).
    var now = Date()
    let open: (WidgetRoute) -> Void
    let configure: (ForgeWidgetSpec) -> Void
    @ViewBuilder let areaTile: (UUID) -> AreaTile

    @Environment(LifeStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragging: String?

    private var layoutStore: HomeLayoutStore { .shared }

    var body: some View {
        WidgetSourcesReader { sources in
            let sizes = drawnSizes(sources)
            VStack(spacing: WidgetMetrics.spacing) {
                // Identity follows the entries, not their position, so a widget's in-place state (a row just
                // checked off, an open sheet) never jumps to another widget when Smart order or a resize reflows Home.
                ForEach(HomeGrid.rows(sizes).map { KeyedRow(row: $0, entries: entries) }) { keyed in
                    let row = keyed.row
                    HStack(alignment: .top, spacing: WidgetMetrics.spacing) {
                        ForEach(row.indexes.map { entries[$0] }) { entry in tile(entry) }
                        if row.size == .small, row.indexes.count == 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                    .fixedSize(horizontal: false, vertical: true)   // both smalls in a row get the same height
                }
            }
            .animation(DS.Motion.spring, value: entries.map(\.id))
            .animation(DS.Motion.spring, value: sizes)
        }
    }

    /// A grid row named by the entries in it (stable across reorders, unlike its position).
    private struct KeyedRow: Identifiable {
        let row: HomeGrid.Row
        let id: String
        init(row: HomeGrid.Row, entries: [HomeEntry]) {
            self.row = row
            id = row.indexes.map { entries[$0].id }.joined(separator: "|")
        }
    }

    /// The size each entry is drawn at: an empty widget (setup prompt or calm line) takes one small cell,
    /// so it pairs with the next small instead of leaving half a row blank.
    private func drawnSizes(_ sources: WidgetSources) -> [ForgeWidgetSize] {
        entries.map { e in
            switch e {
            case .area(let id): return areaWide.contains(id) ? .wide : .small
            case .widget(let spec): return sources.renderedSize(spec, covered: covered)
            }
        }
    }

    @ViewBuilder private func tile(_ entry: HomeEntry) -> some View {
        let base = Group {
            switch entry {
            case .widget(let spec):
                WidgetHost(spec: spec, covered: covered, isPreview: editing, clock: now, open: open, menu: menu(spec))
            case .area(let id):
                areaTile(id).allowsHitTesting(!editing)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

        if editing {
            base
                // Catches taps over the (non-interactive) widget: tap to configure, long-press to drag.
                .overlay {
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { if case .widget(let s) = entry { configure(s) } }
                }
                .overlay(alignment: .topLeading) { removeButton(entry) }
                .overlay(alignment: .topTrailing) { if case .widget(let s) = entry, s.kind.sizes.count > 1 { resizeButton(s) } }
                .rotationEffect(.degrees(reduceMotion ? 0 : (entry.id.count % 2 == 0 ? 0.6 : -0.6)))
                .opacity(dragging == entry.id ? 0.4 : 1)
                .draggable(entry.id) { dragPreview(entry) }
                .dropDestination(for: String.self) { tokens, _ in
                    guard let token = tokens.first else { return false }
                    move(token, before: entry.id)
                    return true
                } isTargeted: { on in if on { DS.Haptics.selection() } }
                .accessibilityAction(named: "Move up") { moveBy(entry.id, -1) }
                .accessibilityAction(named: "Move down") { moveBy(entry.id, 1) }
        } else {
            base
        }
    }

    private func dragPreview(_ entry: HomeEntry) -> some View {
        RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
            .fill(DS.Palette.elevated)
            .frame(width: 120, height: 80)
            .overlay {
                if case .widget(let s) = entry { DSIconBadge(symbol: s.kind.symbol, color: s.accentColor) }
                else { DSIconBadge(symbol: "square.grid.2x2", color: DS.Palette.accent) }
            }
            .onAppear { dragging = entry.id }
            .onDisappear { dragging = nil }
    }

    private func removeButton(_ entry: HomeEntry) -> some View {
        Button {
            DS.Haptics.tap()
            switch entry {
            case .widget(let s): layoutStore.edit { $0.remove(s.id) }
            case .area(let id): if let a = store.area(id) { Task { await store.updateArea(a, ["pinned": .bool(false)]) } }
            }
        } label: {
            Image(systemName: "minus")
                .font(DS.Typo.caption.weight(.bold))
                .foregroundStyle(DS.Palette.primary)
                .frame(width: 26, height: 26)
                .background(DS.Palette.raised, in: Circle())
                .overlay(Circle().strokeBorder(DS.Palette.hairlineStrong, lineWidth: 1))
                .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: -DS.Space.sm, y: -DS.Space.sm)
        .accessibilityLabel("Remove from Home")
    }

    private func resizeButton(_ s: ForgeWidgetSpec) -> some View {
        Button {
            DS.Haptics.selection()
            layoutStore.edit { $0.setSize(s.id, s.size.next(in: s.kind.sizes)) }
        } label: {
            Text(s.size.title)
                .font(DS.Typo.micro)
                .foregroundStyle(DS.Palette.primary)
                .padding(.horizontal, DS.Space.s)
                .padding(.vertical, DS.Space.xs)
                .background(DS.Palette.raised, in: Capsule())
                .overlay(Capsule().strokeBorder(DS.Palette.hairlineStrong, lineWidth: 1))
                .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: DS.Space.xs, y: -DS.Space.sm)
        .accessibilityLabel("Resize, now \(s.size.title)")
    }

    private func menu(_ s: ForgeWidgetSpec) -> WidgetMenuHandlers {
        WidgetMenuHandlers(
            resize: { size in layoutStore.edit { $0.setSize(s.id, size) } },
            configure: { configure(s) },
            hide: { layoutStore.edit { $0.remove(s.id) } },
            editHome: { withAnimation(DS.Motion.spring) { editing = true } })
    }

    /// Drops `token` before `target`, saving the full shown order. Area cards reordered among
    /// themselves also update the areas' own order (sort_order, which syncs).
    private func move(_ token: String, before target: String?) {
        guard token != target else { return }
        // Work on the full order (every visible area's slot, like Edit Home), not just the cards drawn here:
        // saving only the drawn ones dropped the slots of unpinned areas, and pinned cards then jumped to the end.
        let full = layoutStore.layout.entries(areas: store.visibleAreas.map(\.id)).map(\.id)
        var ids = full
        ids.removeAll { $0 == token }
        if let target, let i = ids.firstIndex(of: target) { ids.insert(token, at: i) } else { ids.append(token) }
        DS.Haptics.tap()
        layoutStore.edit { $0.order = ids }
        let areaIds = ids.compactMap { t -> UUID? in t.hasPrefix("a:") ? UUID(uuidString: String(t.dropFirst(2))) : nil }
        let before = full.compactMap { t -> UUID? in t.hasPrefix("a:") ? UUID(uuidString: String(t.dropFirst(2))) : nil }
        if areaIds != before {
            let moved = areaIds.compactMap { store.area($0) }
            let rest = store.areas.filter { a in !areaIds.contains(a.id) }
            Task { await store.reorder(moved + rest) }
        }
    }

    private func moveBy(_ token: String, _ delta: Int) {
        let ids = entries.map(\.id)
        guard let i = ids.firstIndex(of: token) else { return }
        let j = i + delta
        guard ids.indices.contains(j) else { return }
        if delta < 0 { move(token, before: ids[j]) } else { move(token, before: j + 1 < ids.count ? ids[j + 1] : nil) }
    }
}

/// The bar above the grid while editing: add, undo, smart order, reset, done.
struct HomeEditBar: View {
    @Binding var editing: Bool
    let showGallery: () -> Void
    @State private var confirmReset = false
    private var layoutStore: HomeLayoutStore { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Button { showGallery() } label: { Label("Add widget", systemImage: "plus") }
                    .buttonStyle(.dsSecondary(size: .small))
                Button { layoutStore.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .buttonStyle(.dsQuiet(size: .small))
                    .disabled(!layoutStore.canUndo)
                Spacer(minLength: 0)
                Button("Done") { DS.Haptics.tap(); withAnimation(DS.Motion.spring) { editing = false } }
                    .buttonStyle(.dsPrimary(size: .small))
            }
            HStack {
                Toggle(isOn: Binding(get: { layoutStore.layout.smartOrder },
                                     set: { on in layoutStore.edit { $0.smartOrder = on } })) {
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text("Smart order").font(DS.Typo.secondary.weight(.semibold))
                        Text("Moves what matters now to the top. Pinned widgets stay put.")
                            .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                    }
                }
            }
            Button("Reset to default", role: .destructive) { confirmReset = true }
                .font(DS.Typo.caption)
                .confirmationDialog("Reset Home widgets?", isPresented: $confirmReset, titleVisibility: .visible) {
                    Button("Reset", role: .destructive) { layoutStore.resetToDefault() }
                } message: { Text("Your areas stay. You can undo this.") }
        }
        .dsCard(level: .raised)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - Gallery

/// Every widget with a live preview of your real data, in the size you pick. Tap Add to put it on Home.
struct WidgetGallery: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sizes: [ForgeWidgetKind: ForgeWidgetSize] = [:]
    private var layoutStore: HomeLayoutStore { .shared }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Space.group) {
                    ForEach(ForgeWidgetKind.allCases) { kind in item(kind) }
                }
                .padding(DS.Space.m)
            }
            .dsScreen()
            .navigationTitle("Add widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func item(_ kind: ForgeWidgetKind) -> some View {
        let size = sizes[kind] ?? kind.defaultSize
        let count = layoutStore.layout.widgets.filter { $0.kind == kind }.count
        return VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                DSIconBadge(symbol: kind.symbol, color: kind.area.color)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(kind.title).font(DS.Typo.bodyEmphasis)
                    Text(kind.blurb).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                }
                Spacer(minLength: 0)
                if count > 0 { DSChip(count == 1 ? "On Home" : "\(count) on Home", color: kind.area.color) }
            }
            if kind.sizes.count > 1 {
                Picker("Size", selection: Binding(get: { size }, set: { sizes[kind] = $0 })) {
                    ForEach(kind.sizes) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            WidgetPreviewRow(spec: ForgeWidgetSpec(id: "preview-" + kind.rawValue, kind: kind, size: size))
                .accessibilityHidden(true)
            Button {
                DS.Haptics.success()
                layoutStore.edit { $0.add(kind, size: size) }
                dismiss()
            } label: { Label(count > 0 ? "Add another" : "Add to Home", systemImage: "plus") }
                .buttonStyle(.dsSecondary(kind.area.color, size: .small))
                .accessibilityLabel("Add \(kind.title) widget, \(size.title)")
        }
    }
}

// MARK: - Per-widget settings

/// Size, what it shows, which buttons, accent color, pin, duplicate and remove, with a live preview.
struct WidgetSettingsSheet: View {
    let widgetId: String
    @Environment(\.dismiss) private var dismiss
    private var layoutStore: HomeLayoutStore { .shared }

    var body: some View {
        NavigationStack {
            Group {
                if let spec = layoutStore.layout.widget(widgetId) { form(spec) } else {
                    DSEmptyState(symbol: "square.dashed", title: "Widget removed")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func save(_ spec: ForgeWidgetSpec) {
        DS.Haptics.selection()
        layoutStore.edit { $0.update(spec) }
    }

    private func form(_ spec: ForgeWidgetSpec) -> some View {
        List {
            Section {
                WidgetPreviewRow(spec: spec)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityHidden(true)
            } header: { SectionHeader(title: "Preview") }

            Section {
                if spec.kind.sizes.count > 1 {
                    Picker("Size", selection: Binding(get: { spec.size }, set: { var s = spec; s.size = $0; save(s) })) {
                        ForEach(spec.kind.sizes) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if !spec.kind.metricOptions.isEmpty {
                    Picker("Shows", selection: Binding(get: { spec.settings.metric(for: spec.kind) ?? "" },
                                                       set: { var s = spec; s.settings.metric = $0; save(s) })) {
                        ForEach(spec.kind.metricOptions, id: \.id) { Text($0.title).tag($0.id) }
                    }
                }
                Picker("Color", selection: Binding(get: { spec.settings.accent ?? "" },
                                                   set: { var s = spec; s.settings.accent = $0.isEmpty ? nil : $0; save(s) })) {
                    Text("\(spec.kind.area.title) (default)").tag("")
                    ForEach(DSArea.allCases.filter { $0 != .custom && $0 != spec.kind.area }) { a in
                        Label(a.title, systemImage: "circle.fill").foregroundStyle(a.color).tag(a.rawValue)
                    }
                }
                Toggle("Pinned", isOn: Binding(get: { spec.pinned }, set: { var s = spec; s.pinned = $0; save(s) }))
            } footer: { Text("Pinned widgets never move when Smart order is on.") }
            .listRowBackground(DS.Palette.surface)

            WidgetKindSettingsSection(spec: spec, save: save)   // lift, area and metric choices (some kinds only)

            if !spec.kind.availableActions.isEmpty {
                Section {
                    ForEach(spec.kind.availableActions) { a in
                        let shown = spec.settings.shownActions(for: spec.kind)
                        Toggle(isOn: Binding(get: { shown.contains(a) }, set: { on in
                            var s = spec
                            var list = shown
                            if on { list.append(a) } else { list.removeAll { $0 == a } }
                            s.settings.actions = list.count == spec.kind.availableActions.count ? nil : list
                            save(s)
                        })) { Label(a.title, systemImage: a.symbol) }
                    }
                } header: { SectionHeader(title: "Buttons") }
                .listRowBackground(DS.Palette.surface)
            }

            Section {
                Button("Duplicate", systemImage: "plus.square.on.square") {
                    DS.Haptics.tap()
                    layoutStore.edit { $0.duplicate(spec.id) }
                    dismiss()
                }
                Button("Remove from Home", systemImage: "minus.circle", role: .destructive) {
                    DS.Haptics.warning()
                    layoutStore.edit { $0.remove(spec.id) }
                    dismiss()
                }
            } footer: { Text("Copies can show different things, like water on one and protein on another.") }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(spec.kind.title)
    }
}
