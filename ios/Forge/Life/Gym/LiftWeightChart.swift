import SwiftUI
import Charts

/// Top-set weight per session for one lift. Pure.
enum LiftWeightSeries {
    struct Point: Identifiable, Equatable {
        var id: Date { date }
        let date: Date
        /// Top set weight in display units.
        let weight: Double
        let reps: Int?
        /// Heavier than every earlier session's top set.
        let isPR: Bool
    }

    /// Sessions with a weighted top set, oldest first. The first session is not a PR (nothing to beat).
    static func points(_ lift: [LiftPoint], lbs: Bool) -> [Point] {
        var best = 0.0
        return lift.sorted { $0.date < $1.date }.compactMap { p in
            guard let kg = p.topSet.weightKg, kg > 0 else { return nil }
            let isPR = best > 0 && kg > best + 0.01
            best = max(best, kg)
            return Point(date: p.date, weight: Progression.clean(Progression.display(kg, lbs: lbs), lbs: lbs), reps: p.topSet.reps, isPR: isPR)
        }
    }

    /// Points spanning under 70 days: the axis shows days, not just months (which would repeat).
    static func shortSpan(_ points: [Point]) -> Bool {
        guard let first = points.map(\.date).min(), let last = points.map(\.date).max() else { return false }
        return last.timeIntervalSince(first) < 70 * 86_400
    }

    /// The session closest to a tapped date (nil with no points).
    static func nearest(_ points: [Point], to date: Date) -> Point? {
        points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }
}

/// Single-series line of top-set weight over time, faint grid, PR sessions marked green.
/// Tap or drag to inspect a session; the readout stays until you tap ×.
struct LiftWeightChart: View {
    let points: [LiftWeightSeries.Point]
    let unit: String
    let accent: Color
    @State private var selected: LiftWeightSeries.Point?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            readout
            Chart {
                ForEach(points) { p in
                    LineMark(x: .value("Date", p.date), y: .value("Weight", p.weight))
                        .foregroundStyle(accent)
                        .interpolationMethod(.monotone)
                }
                // A line needs two sessions: with fewer, show the dot so the chart is never blank.
                if points.count < 2 {
                    ForEach(points) { p in
                        PointMark(x: .value("Date", p.date), y: .value("Weight", p.weight))
                            .foregroundStyle(accent)
                            .symbolSize(60)
                    }
                }
                ForEach(points.filter(\.isPR)) { p in
                    PointMark(x: .value("Date", p.date), y: .value("Weight", p.weight))
                        .foregroundStyle(DS.Palette.positive)
                        .symbolSize(40)
                }
                if let s = selected {
                    RuleMark(x: .value("Date", s.date))
                        .foregroundStyle(DS.Palette.secondary.opacity(0.3))
                    PointMark(x: .value("Date", s.date), y: .value("Weight", s.weight))
                        .foregroundStyle(s.isPR ? DS.Palette.positive : accent)
                        .symbolSize(80)
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine().foregroundStyle(DS.Palette.secondary.opacity(0.12))
                    AxisValueLabel(format: axisFormat)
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
                    // A tap (not a drag) inspects a session, so scrolling the page over the chart still scrolls.
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { v in
                            guard let frame = proxy.plotFrame else { return }
                            let x = v.location.x - geo[frame].origin.x
                            if let d: Date = proxy.value(atX: x) {
                                selected = LiftWeightSeries.nearest(points, to: d)
                                DS.Haptics.selection()
                            }
                        })
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Top set weight over time")
            .accessibilityValue(accessibilitySummary)
        }
    }

    @ViewBuilder
    private var readout: some View {
        if let s = selected {
            HStack(spacing: DS.Space.s) {
                Text("\(Progression.format(s.weight)) \(unit)" + (s.reps.map { " × \($0)" } ?? ""))
                    .font(DS.Typo.bodyEmphasis).monospacedDigit()
                Text(s.date.formatted(date: .abbreviated, time: .omitted)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                if s.isPR { Text("PR").font(DS.Typo.caption).foregroundStyle(DS.Palette.positive) }
                Spacer()
                Button { selected = nil } label: { Image(systemName: "xmark").font(DS.Typo.caption) }
                    .buttonStyle(.plain)
                    .foregroundStyle(DS.Palette.secondary)
                    .frame(minWidth: 44, minHeight: 32)
                    .accessibilityLabel("Clear selection")
            }
        } else {
            Text("Top set weight (\(unit)) · tap a session").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                .frame(minHeight: 32, alignment: .leading)
        }
    }

    /// Month labels for long spans; "Dec 3" style when the points cover under about 10 weeks.
    private var axisFormat: Date.FormatStyle {
        LiftWeightSeries.shortSpan(points) ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated)
    }

    private var accessibilitySummary: String {
        guard let first = points.first, let last = points.last else { return "No data" }
        let prs = points.filter(\.isPR).count
        return "From \(Progression.format(first.weight)) to \(Progression.format(last.weight)) \(unit) over \(points.count) sessions, \(prs) PRs"
    }
}
