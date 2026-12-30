import SwiftUI

/// Health area → Overview: current signals first (steps today + 7 days), readiness with its reasons,
/// one "Fix Apple Health" card for everything stale, nutrition today, and when Apple Health last synced.
/// Old readings are never shown as current.
struct HealthOverviewSections: View {
    @Environment(AppModel.self) private var model
    @Environment(LifeStore.self) private var store
    let area: Area
    let accent: Color
    /// "Track nutrition" is running: a double tap must not create two Nutrition areas.
    @State private var creatingNutrition = false

    var body: some View {
        // Nights with only "in bed" data fill in sleep here (labelled "(time in bed)"), never in readiness.
        let inBed = SleepInBedStore.shared.nights
        let signals = HealthStatus.signals(health: SleepInBed.displayHealth(model.health, fallback: inBed), stored: store.metrics(in: area))
        // Lead with what Apple Health has now; everything it stopped sending is one "Fix Apple Health" card.
        HealthTodaySection(signals: signals, accent: accent, inBedFallback: inBed)
        RestDayReadinessCard(accent: accent)
        RecoverySection(accent: accent)   // the one place readiness is explained in full; elsewhere it's ReadinessLinkRow
        HealthTrendsSection(accent: accent)   // this week vs last; hidden until both weeks have readings
        FixAppleHealthSection(missing: HealthPage.missing(signals))
        Section {
            NavigationLink { MeasurementsView() } label: { ListRow(title: "Measurements", symbol: "ruler") }
            PhysiqueLinkRow(accent: accent)
        } header: { SectionHeader(title: "Body") }
        .listRowBackground(DS.Palette.surface)
        nutrition
        HealthSyncSection(signals: signals, includeFix: false)
    }

    @ViewBuilder
    private var nutrition: some View {
        if let n = store.areas.first(where: { $0.config["targets"] != nil }) {
            NutritionSection(area: n)
        } else {
            Section {
                Button {
                    guard !creatingNutrition else { return }
                    creatingNutrition = true
                    Task { _ = await store.nutritionArea(); creatingNutrition = false }
                } label: {
                    ListRow(title: "Track nutrition", subtitle: "Water, protein and calories against daily targets", symbol: "drop") {
                        if creatingNutrition { ProgressView() }
                    }
                }
                .buttonStyle(.plain)
                .disabled(creatingNutrition)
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
    /// False where a `FixAppleHealthSection` already shows the fix (no second set of the same buttons).
    var includeFix = true

    var body: some View {
        let stale = includeFix ? HealthStatus.staleLine(signals) : nil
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
