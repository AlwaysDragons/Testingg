import SwiftUI

/// Settings only some kinds have, shown in the widget's settings sheet: the lift for Lift progress, the
/// area and metric for Custom. Every choice lists real data (Hevy lifts, the area's own metric names).
struct WidgetKindSettingsSection: View {
    let spec: ForgeWidgetSpec
    let save: (ForgeWidgetSpec) -> Void

    @Environment(AppModel.self) private var model
    @Environment(LifeStore.self) private var store
    @Environment(AreaLock.self) private var areaLock

    var body: some View {
        switch spec.kind {
        case .liftProgress: liftSection
        case .custom: customSection
        default: EmptyView()
        }
    }

    // MARK: Lift progress

    @ViewBuilder private var liftSection: some View {
        let choices = LiftProgressSnapshot.choices(model.analysis.lifts)
        let chosen = spec.settings.option("lift") ?? ""
        Section {
            if choices.isEmpty {
                Text("No weighted lifts in your Hevy history yet.").foregroundStyle(DS.Palette.secondary)
            } else {
                Picker("Lift", selection: Binding(get: { chosen }, set: { v in
                    var s = spec
                    s.settings.setOption("lift", v.isEmpty ? nil : v)
                    save(s)
                })) {
                    Text("Most trained (automatic)").tag("")
                    // A saved lift that's left the history stays selectable so the picker shows it.
                    if !chosen.isEmpty, !choices.contains(chosen) { Text(chosen).tag(chosen) }
                    ForEach(choices, id: \.self) { Text($0).tag($0) }
                }
            }
        } header: { SectionHeader(title: "Lift") } footer: { Text("From your Hevy history, most sessions first.") }
        .listRowBackground(DS.Palette.surface)
    }

    // MARK: Custom

    /// Areas you can pick: visible ones, and only those open right now (Face ID-locked areas stay out).
    private var areas: [Area] { store.visibleAreas.filter(areaLock.isOpen) }

    @ViewBuilder private var customSection: some View {
        let areaId = spec.settings.option(CustomMetricSnapshot.areaKey) ?? ""
        let area = UUID(uuidString: areaId).flatMap { store.area($0) }
        let names = area.map { CustomMetricSnapshot.metricNames(store.metrics(in: $0)) } ?? []
        let metric = spec.settings.option(CustomMetricSnapshot.metricKey) ?? ""
        Section {
            Picker("Area", selection: Binding(get: { areaId }, set: { v in
                var s = spec
                s.settings.setOption(CustomMetricSnapshot.areaKey, v.isEmpty ? nil : v)
                // A new area starts on its most recent metric.
                let first = UUID(uuidString: v).flatMap { store.area($0) }.flatMap { CustomMetricSnapshot.metricNames(store.metrics(in: $0)).first }
                s.settings.setOption(CustomMetricSnapshot.metricKey, first)
                save(s)
            })) {
                Text("Choose").tag("")
                if let area, !areas.contains(where: { $0.id == area.id }) { Text(area.name).tag(areaId) }
                ForEach(areas) { Text($0.name).tag($0.id.uuidString) }
            }
            if area != nil {
                if names.isEmpty {
                    Text("Nothing logged with a number in this area yet.").foregroundStyle(DS.Palette.secondary)
                } else {
                    Picker("Metric", selection: Binding(get: { metric }, set: { v in
                        var s = spec
                        s.settings.setOption(CustomMetricSnapshot.metricKey, v.isEmpty ? nil : v)
                        save(s)
                    })) {
                        if metric.isEmpty || !names.contains(metric) { Text(metric.isEmpty ? "Choose" : MetricNames.name(metric)).tag(metric) }
                        ForEach(names, id: \.self) { Text(MetricNames.name($0)).tag($0) }
                    }
                }
            }
        } header: { SectionHeader(title: "Shows") } footer: { Text("The latest value, its unit and the last 14 readings.") }
        .listRowBackground(DS.Palette.surface)
    }
}
