import SwiftUI
import Charts

/// Health → Overview: "This week vs last" — one row per signal with a full week of data on both sides
/// (7-day average, change). Improvements are green, everything else neutral. Tap a row for its chart.
/// Hidden when no signal has enough readings.
struct HealthTrendsSection: View {
    @Environment(AppModel.self) private var model
    let accent: Color

    var body: some View {
        let trends = HealthTrends.all(model.health)
        if !trends.isEmpty {
            Section {
                ForEach(trends) { t in
                    NavigationLink { HealthTrendDetailView(kind: t.kind, accent: accent) } label: {
                        ListRow(title: t.kind.name, subtitle: "7-day average " + HealthFormat.value(t.kind.metric, t.thisWeek, lbs: model.useLbs)) {
                            RowValue(text: HealthTrends.changeText(t, lbs: model.useLbs),
                                     color: t.isBetter ? DS.Palette.positive : DS.Palette.secondary)
                        }
                    }
                    .accessibilityHint("Shows the chart")
                }
            } header: { SectionHeader(title: "This week vs last") } footer: {
                Text("Averages of the last 7 days against the 7 before. Shown when both weeks have 3 or more readings.")
            }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

/// One signal over 14, 30 or 60 days: a single line, faint grid, the range average as a dashed rule,
/// tap a day to read it.
struct HealthTrendDetailView: View {
    @Environment(AppModel.self) private var model
    let kind: HealthTrends.Kind
    let accent: Color
    @AppStorage("health.trendRange") private var range: HealthTrendRange = .month
    @State private var selected: DailyMetric?

    var body: some View {
        let lbs = model.useLbs
        let all = HealthTrends.series(kind.metric, in: model.health)
        let points = range.points(all)
        let scale = kind.metric == "bodyweight" && lbs ? Fmt.kgToLb : 1
        let average = points.isEmpty ? nil : points.map(\.value).reduce(0, +) / Double(points.count)
        let trend = HealthTrends.weekOverWeek(all, kind: kind)
        List {
            Section {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    StatView(value: average.map { HealthFormat.value(kind.metric, $0, lbs: lbs) } ?? "–",
                             label: "Average, last \(range.days) days",
                             secondary: trend.map { "This week " + HealthTrends.changeText($0, lbs: lbs) + " vs last" })
                    Picker("Range", selection: $range) {
                        ForEach(HealthTrendRange.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if points.isEmpty {
                        Text("No readings in this range.").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            .frame(minHeight: 60)
                    } else {
                        readout(lbs: lbs)
                        chart(points, average: average, scale: scale)
                    }
                }
                .padding(.vertical, DS.Space.s)
            }
            .listRowBackground(DS.Palette.surface)
            if !points.isEmpty {
                Section {
                    ForEach(points.reversed().prefix(14)) { p in
                        ListRow(title: p.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), subtitle: nil) {
                            RowValue(text: HealthFormat.value(kind.metric, p.value, lbs: lbs), color: DS.Palette.primary)
                        }
                    }
                } header: { SectionHeader(title: "Recent days") }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(kind.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: range) { _, _ in selected = nil }
    }

    @ViewBuilder
    private func readout(lbs: Bool) -> some View {
        if let s = selected {
            HStack(spacing: DS.Space.s) {
                Text(HealthFormat.value(kind.metric, s.value, lbs: lbs)).font(DS.Typo.bodyEmphasis).monospacedDigit()
                Text(s.date.formatted(date: .abbreviated, time: .omitted)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                Spacer()
                Button { selected = nil } label: { Image(systemName: "xmark").font(DS.Typo.caption) }
                    .buttonStyle(.plain)
                    .foregroundStyle(DS.Palette.secondary)
                    .frame(minWidth: 44, minHeight: 32)
                    .accessibilityLabel("Clear selection")
            }
        } else {
            Text("Tap a day to read it").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                .frame(minHeight: 32, alignment: .leading)
        }
    }

    private func chart(_ points: [DailyMetric], average: Double?, scale: Double) -> some View {
        Chart {
            ForEach(points) { p in
                LineMark(x: .value("Date", p.date), y: .value(kind.name, p.value * scale))
                    .foregroundStyle(accent)
                    .interpolationMethod(.monotone)
            }
            if points.count < 2 {
                ForEach(points) { p in
                    PointMark(x: .value("Date", p.date), y: .value(kind.name, p.value * scale))
                        .foregroundStyle(accent)
                }
            }
            if let average {
                RuleMark(y: .value("Average", average * scale))
                    .foregroundStyle(DS.Palette.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            if let s = selected {
                RuleMark(x: .value("Date", s.date)).foregroundStyle(DS.Palette.secondary.opacity(0.3))
                PointMark(x: .value("Date", s.date), y: .value(kind.name, s.value * scale))
                    .foregroundStyle(accent)
                    .symbolSize(80)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(DS.Palette.secondary.opacity(0.12))
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(DS.Palette.secondary.opacity(0.12))
                AxisValueLabel()
            }
        }
        .frame(height: 180)
        .chartOverlay { proxy in
            GeometryReader { geo in
                // Tap, not drag, so the page still scrolls over the chart.
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { v in
                        guard let frame = proxy.plotFrame else { return }
                        let x = v.location.x - geo[frame].origin.x
                        if let d: Date = proxy.value(atX: x) {
                            selected = points.min { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) }
                            DS.Haptics.selection()
                        }
                    })
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.name) over the last \(range.days) days")
        .accessibilityValue(average.map { "Average " + HealthFormat.value(kind.metric, $0, lbs: model.useLbs) } ?? "No data")
    }
}
