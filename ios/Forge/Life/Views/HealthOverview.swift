import SwiftUI

/// Health area → Overview: readiness with its reasons, today's body signals with their dates,
/// nutrition today, and when Apple Health last synced. Old readings are never shown as current.
struct HealthOverviewSections: View {
    @Environment(AppModel.self) private var model
    @Environment(LifeStore.self) private var store
    let area: Area
    let accent: Color

    var body: some View {
        let signals = HealthStatus.signals(health: model.health, stored: store.metrics(in: area))
        RecoverySection(accent: accent)
        Section {
            ForEach(signals) { s in signalRow(s) }
            NavigationLink { MeasurementsView() } label: { ListRow(title: "Measurements", symbol: "ruler") }
        } header: { SectionHeader(title: "Body") }
        .listRowBackground(DS.Palette.surface)
        nutrition
        HealthSyncSection(signals: signals)
    }

    private func signalRow(_ s: HealthStatus.Signal) -> some View {
        let subtitle: String
        if let d = s.latestDate {
            subtitle = s.isFresh ? Summaries.relative(d, now: Date()).capitalizedFirst : "No data since \(d.formatted(.dateTime.month(.abbreviated).day().year()))"
        } else {
            subtitle = "No data yet"
        }
        let value = s.isFresh ? s.latestValue.map { HealthFormat.value(s.metric, $0, lbs: model.useLbs) } : nil
        return ListRow(title: s.name, subtitle: subtitle) { RowValue(text: value ?? "–") }
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var nutrition: some View {
        if let n = store.areas.first(where: { $0.config["targets"] != nil }) {
            NutritionSection(area: n)
        } else {
            Section {
                Button {
                    Task { _ = await store.nutritionArea() }
                } label: {
                    ListRow(title: "Track nutrition", subtitle: "Water, protein and calories against daily targets", symbol: "drop")
                }
                .buttonStyle(.plain)
            } header: { SectionHeader(title: "Nutrition today") }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

/// "Last synced" with a Sync now button, and a fix path when Apple Health has stopped sending data.
struct HealthSyncSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let signals: [HealthStatus.Signal]

    var body: some View {
        let stale = HealthStatus.staleLine(signals)
        Section {
            HStack {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("Apple Health").font(DS.Typo.body)
                    Text(lastSynced).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                Spacer()
                if model.isSyncing {
                    ProgressView()
                } else {
                    Button("Sync now") { Task { await model.refreshAll() } }
                }
            }
            if let e = model.errorMessage, e.hasPrefix("Health") {
                Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical)
            }
            if stale != nil {
                Button("Open the Health app") {
                    if let url = URL(string: "x-apple-health://") { openURL(url) }
                }
                NavigationLink("Health settings") { TrainingSettingsView() }
            }
        } header: { SectionHeader(title: "Sync") } footer: {
            if let stale {
                Text(stale + " Forge reads what the Health app has. If your watch should be recording these, check Health → Sharing → Apps → Forge and turn every category on.")
            }
        }
        .listRowBackground(DS.Palette.surface)
    }

    private var lastSynced: String {
        guard let d = model.health.lastUpdated else { return "Not synced yet" }
        return "Last synced " + d.formatted(.relative(presentation: .named))
    }
}

/// Values in the user's units: bodyweight in lb when `useLbs`.
enum HealthFormat {
    static func value(_ metric: String, _ v: Double, lbs: Bool) -> String {
        switch metric {
        case "steps": return Int(v.rounded()).formatted()
        case "active_energy", "calories_in": return "\(Int(v.rounded())) kcal"
        case "resting_hr": return "\(Int(v.rounded())) bpm"
        case "hrv": return "\(Int(v.rounded())) ms"
        case "sleep_hours": return String(format: "%.1f h", v)
        case "bodyweight": return Fmt.weight(v, lbs: lbs, decimals: 1)
        default: return Summaries.number(v)
        }
    }
}
