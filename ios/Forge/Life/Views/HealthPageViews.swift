import SwiftUI

/// Health → Overview, first section: what Apple Health has now. Steps today with the last 7 days,
/// then any other signal with a current reading. Hidden when nothing is current.
struct HealthTodaySection: View {
    @Environment(AppModel.self) private var model
    let signals: [HealthStatus.Signal]
    let accent: Color

    var body: some View {
        let week = HealthPage.stepsWeek(model.health.steps)
        let others = HealthPage.fresh(signals).filter { $0.metric != "steps" || !week.hasData }
        if week.hasData || !others.isEmpty {
            Section {
                if week.hasData {
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        StatView(value: week.today.map { Int($0.rounded()).formatted() } ?? "–", label: "steps today",
                                 secondary: week.average.map { "7-day average \(Int($0.rounded()).formatted())" })
                        StepsWeekBars(week: week, accent: accent)
                    }
                    .padding(.vertical, DS.Space.s)
                }
                ForEach(others) { s in
                    ListRow(title: s.name, subtitle: s.latestDate.map { Summaries.relative($0, now: Date()).capitalizedFirst }) {
                        RowValue(text: s.latestValue.map { HealthFormat.value(s.metric, $0, lbs: model.useLbs) } ?? "–")
                    }
                }
            } header: { SectionHeader(title: "Today", prominent: true) }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

/// Seven slim bars, oldest to today. A day with no reading is a faint dot, never a zero bar.
struct StepsWeekBars: View {
    let week: HealthPage.StepsWeek
    let accent: Color

    var body: some View {
        let peak = max(1, week.days.compactMap { $0.steps }.max() ?? 1)
        HStack(alignment: .bottom, spacing: DS.Space.s) {
            ForEach(Array(week.days.enumerated()), id: \.offset) { i, day in
                VStack(spacing: DS.Space.xs) {
                    if let v = day.steps {
                        Capsule()
                            .fill(i == week.days.count - 1 ? accent : accent.opacity(0.45))
                            .frame(height: max(4, CGFloat(v / peak) * 40))
                    } else {
                        Circle().fill(DS.Palette.secondary.opacity(0.4)).frame(width: 4, height: 4)
                    }
                    Text(day.date.formatted(.dateTime.weekday(.narrow))).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .bottom)
            }
        }
        .frame(height: 64, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(week.days.map { d in
            d.date.formatted(.dateTime.weekday(.wide)) + ": " + (d.steps.map { "\(Int($0.rounded())) steps" } ?? "no data")
        }.joined(separator: ", "))
    }
}

/// Every signal Apple Health has stopped sending (or never sent), in one card with the ways to fix it.
struct FixAppleHealthSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let missing: [HealthStatus.Signal]

    var body: some View {
        if !missing.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(HealthPage.missingTitle(missing)).font(DS.Typo.bodyEmphasis)
                    ForEach(missing) { s in
                        Text("\(s.name) · \(HealthPage.lastSeen(s))").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                }
                .padding(.vertical, DS.Space.xs)
                .accessibilityElement(children: .combine)
                Button {
                    // Each sync asks HealthKit for access first, then reads again.
                    Task { await model.refreshAll() }
                } label: {
                    HStack {
                        Label("Ask for Health access again", systemImage: "heart.text.square")
                        Spacer()
                        if model.isSyncing { ProgressView() }
                    }
                }
                .disabled(model.isSyncing)
                Button("Open the Health app", systemImage: "arrow.up.forward.app") {
                    if let url = URL(string: "x-apple-health://") { openURL(url) }
                }
            } header: { SectionHeader(title: "Fix Apple Health") } footer: {
                Text("iOS asks only once. If nothing changes, open Health → Sharing → Apps → Forge and turn every category on. HRV and resting heart rate need Apple Watch, worn to sleep.")
            }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

/// Readiness in one line, outside Health. The full explanation lives on the Health page.
struct ReadinessLinkRow: View {
    @Environment(AppModel.self) private var model
    @Environment(LifeStore.self) private var store

    var body: some View {
        if model.trustedReadiness != nil || !model.health.isEmpty || model.hasHevy {
            Section {
                NavigationLink {
                    if let h = store.areas.first(where: Summaries.isHealthArea) { AreaDetailView(area: h) } else { TrainingSettingsView() }
                } label: {
                    if let r = model.trustedReadiness {
                        ListRow(title: "Readiness \(r.score) · \(ReadinessTone(score: r.score).word)",
                                subtitle: SkipOrPush.verdict(r.score)?.label, symbol: "heart.text.square")
                    } else {
                        ListRow(title: "Readiness: not enough data", subtitle: "See what's missing in Health", symbol: "heart.text.square")
                    }
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
    }
}
