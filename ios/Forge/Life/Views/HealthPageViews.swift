import SwiftUI
import UIKit

/// Health → Overview, first section: what Apple Health has now. Steps today with the last 7 days,
/// then any other signal with a current reading. Hidden when nothing is current.
struct HealthTodaySection: View {
    @Environment(AppModel.self) private var model
    let signals: [HealthStatus.Signal]
    let accent: Color
    /// Sleep nights that are time in bed only (see SleepInBed): their row says so.
    var inBedFallback: [DailyMetric] = []

    var body: some View {
        let week = HealthPage.stepsWeek(model.health.steps)
        let nights = SleepWeek.nights(SleepInBed.displayHealth(model.health, fallback: inBedFallback).sleepHours)
        let sleepAverage = SleepWeek.average(nights)
        let others = HealthPage.fresh(signals).filter {
            ($0.metric != "steps" || !week.hasData) && ($0.metric != "sleep_hours" || sleepAverage == nil
             || SleepInBed.isTimeInBed($0, health: model.health, fallback: inBedFallback))
        }
        if week.hasData || sleepAverage != nil || !others.isEmpty {
            Section {
                if week.hasData {
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        StatView(value: week.today.map { Int($0.rounded()).formatted() } ?? "–", label: "steps today",
                                 secondary: week.average.map { "7-day average \(Int($0.rounded()).formatted())" })
                        StepsWeekBars(week: week, accent: accent)
                    }
                    .padding(.vertical, DS.Space.s)
                }
                // Last 7 nights next to steps, so a short-sleep streak is visible before readiness drops.
                if let avg = sleepAverage {
                    SleepWeekCard(nights: nights, average: avg, need: RestDayReadiness.defaultSleepNeed, accent: accent)
                        .padding(.vertical, DS.Space.s)
                }
                ForEach(others) { s in
                    let inBed = SleepInBed.isTimeInBed(s, health: model.health, fallback: inBedFallback)
                    ListRow(title: inBed ? "\(s.name) \(SleepInBed.label)" : s.name, subtitle: s.latestDate.map { Summaries.relative($0, now: Date()).capitalizedFirst }) {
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

/// "Sleep · 7-day average 7h 05m" with one bar per night; nights at the sleep need are full accent.
struct SleepWeekCard: View {
    let nights: [SleepWeek.Night]
    let average: Double
    let need: Double
    let accent: Color

    var body: some View {
        let peak = max(need, nights.compactMap(\.hours).max() ?? need)
        VStack(alignment: .leading, spacing: DS.Space.m) {
            StatView(value: SleepWeek.hm(average), label: "sleep, 7-night average",
                     secondary: "\(SleepWeek.metNeed(nights, need: need)) of \(nights.count) nights at \(SleepWeek.hm(need))")
            HStack(alignment: .bottom, spacing: DS.Space.s) {
                ForEach(Array(nights.enumerated()), id: \.offset) { _, n in
                    VStack(spacing: DS.Space.xs) {
                        if let h = n.hours {
                            Capsule()
                                .fill(h >= need - 0.05 ? accent : accent.opacity(0.45))
                                .frame(height: max(4, CGFloat(h / peak) * 40))
                        } else {
                            Circle().fill(DS.Palette.secondary.opacity(0.4)).frame(width: 4, height: 4)
                        }
                        Text(n.date.formatted(.dateTime.weekday(.narrow))).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .bottom)
                }
            }
            .frame(height: 64, alignment: .bottom)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(nights.map { n in
                n.date.formatted(.dateTime.weekday(.wide)) + ": " + (n.hours.map { SleepWeek.hm($0) } ?? "no data")
            }.joined(separator: ", "))
        }
    }
}

/// Every signal Apple Health has stopped sending (or never sent), in one card: each with its last value
/// greyed and dated ("as of Oct 29"), the likely fix, and a button for it.
struct FixAppleHealthSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let missing: [HealthStatus.Signal]
    @State private var showWeighIn = false
    @State private var photos = PhysiquePhotoStore()

    var body: some View {
        if !missing.isEmpty {
            Section {
                Text(HealthPage.missingTitle(missing)).font(DS.Typo.bodyEmphasis)
                ForEach(HealthSignalAdvice.groups(missing)) { group in
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        ForEach(group.signals) { s in
                            HStack {
                                Text(s.name).font(DS.Typo.body)
                                Spacer()
                                Text(staleValue(s)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            }
                        }
                        Text(group.advice.message).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                    .padding(.vertical, DS.Space.xs)
                    .accessibilityElement(children: .combine)
                    ForEach(group.advice.actions, id: \.self) { action in
                        actionButton(action)
                    }
                }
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
            } header: { SectionHeader(title: "Fix Apple Health") } footer: {
                Text("iOS asks only once. If nothing changes, open Health → Sharing → Apps → Forge and turn every category on.")
            }
            .listRowBackground(DS.Palette.surface)
            .sheet(isPresented: $showWeighIn) {
                WeighInSheet(lastKg: missing.first { $0.metric == "bodyweight" }?.latestValue, lbs: model.useLbs, photos: photos)
            }
        }
    }

    /// "80.4 kg · as of Jul 27" (old value, greyed), or "No data". Never shown as current.
    private func staleValue(_ s: HealthStatus.Signal) -> String {
        let age = HealthSignalAdvice.ageLabel(s) ?? ""
        guard let v = s.latestValue, s.latestDate != nil else { return age }
        return HealthFormat.value(s.metric, v, lbs: model.useLbs) + " · " + age
    }

    @ViewBuilder
    private func actionButton(_ action: HealthSignalAdvice.Action) -> some View {
        switch action {
        case .openHealth:
            Button("Open the Health app", systemImage: "arrow.up.forward.app") {
                if let url = URL(string: "x-apple-health://") { openURL(url) }
            }
        case .openSettings:
            Button("Open Settings", systemImage: "gearshape") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .logWeighIn:
            Button("Log a weigh-in", systemImage: "scalemass") { showWeighIn = true }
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
