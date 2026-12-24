import SwiftUI
import Charts

/// The one range control on a Charts page. Remembered across launches (see `AreaDetailView`).
enum ChartRange: String, CaseIterable, Identifiable {
    case week = "7D", month = "30D", quarter = "90D", year = "1Y"
    var id: String { rawValue }
    var days: Int { switch self { case .week: return 7; case .month: return 30; case .quarter: return 90; case .year: return 365 } }
    var phrase: String { switch self { case .week: return "last 7 days"; case .month: return "last 30 days"; case .quarter: return "last 90 days"; case .year: return "last year" } }

    /// Start of the visible window: `days` calendar days back from the start of today.
    func start(now: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(-Double(days) * 86_400)
    }
}

/// Pure chart math, kept out of the view.
enum ChartSeries {
    struct Point: Identifiable, Hashable {
        var id: Date { date }
        let date: Date
        let value: Double
    }

    struct Summary: Equatable {
        let latest: Point
        let average: Double
        let change: Double?     // last minus first point in range; nil with one point
        let days: Int           // distinct days with data
    }

    /// Daily totals are summed per day (bars); readings stay as recorded (dots).
    static func points(_ metrics: [Metric], name: String, since start: Date, scale: Double = 1, calendar: Calendar = .current) -> [Point] {
        let inRange = metrics.filter { $0.recordedAt >= start }
        if MetricNames.isDailyTotal(name) {
            let byDay = Dictionary(grouping: inRange) { calendar.startOfDay(for: $0.recordedAt) }
            return byDay.map { Point(date: $0.key, value: $0.value.map(\.value).reduce(0, +) * scale) }.sorted { $0.date < $1.date }
        }
        return inRange.sorted { $0.recordedAt < $1.recordedAt }.map { Point(date: $0.recordedAt, value: $0.value * scale) }
    }

    static func summary(_ points: [Point], calendar: Calendar = .current) -> Summary? {
        guard let last = points.last, let first = points.first else { return nil }
        let avg = points.map(\.value).reduce(0, +) / Double(points.count)
        let days = Set(points.map { calendar.startOfDay(for: $0.date) }).count
        return Summary(latest: last, average: avg, change: points.count > 1 ? last.value - first.value : nil, days: days)
    }

    /// Display unit and multiplier for the user's units (kg → lb, cm → in when `lbs`).
    static func displayUnit(_ unit: String?, lbs: Bool) -> (unit: String?, scale: Double) {
        guard lbs, let unit else { return (unit, 1) }
        switch unit.lowercased() {
        case "kg": return ("lb", Fmt.kgToLb)
        case "cm": return ("in", 1 / 2.54)
        case "ml": return (WaterUnits.unit(imperial: true), 1 / WaterUnits.mlPerFlOz)   // water in fl oz
        default: return (unit, 1)
        }
    }
}

/// One metric on a Charts page: "Latest" value with its date, average and change over the range,
/// bars for daily totals and dots for readings (no smoothing), a real time axis for the whole range.
/// With nothing in range it collapses to one line.
struct MetricChart: View {
    @Environment(AppModel.self) private var model
    let name: String
    let metrics: [Metric]
    let range: ChartRange
    var accent: Color = DS.Palette.accent
    @State private var selected: Date?

    private var display: (unit: String?, scale: Double) {
        ChartSeries.displayUnit(metrics.max { $0.recordedAt < $1.recordedAt }?.unit, lbs: model.useLbs)
    }
    private var start: Date { range.start() }
    private var points: [ChartSeries.Point] { ChartSeries.points(metrics, name: name, since: start, scale: display.scale) }
    private var isTotal: Bool { MetricNames.isDailyTotal(name) }

    private func format(_ v: Double) -> String {
        Summaries.number(v) + (display.unit.map { $0 == "count" ? "" : Summaries.unitSuffix($0) } ?? "")
    }

    private var selectedPoint: ChartSeries.Point? {
        guard let selected else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }
    }

    var body: some View {
        let pts = points
        if let s = ChartSeries.summary(pts) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                header(s)
                chart(pts)
                Text(daysLine(s.days)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
            .padding(.vertical, DS.Space.s)
        } else {
            let last = metrics.map(\.recordedAt).max()
            ListRow(title: MetricNames.name(name),
                    subtitle: "No data in the \(range.phrase)" + (last.map { " · last \($0.formatted(.dateTime.month(.abbreviated).day().year()))" } ?? ""))
        }
    }

    @ViewBuilder
    private func header(_ s: ChartSeries.Summary) -> some View {
        let p = selectedPoint ?? s.latest
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                Text(selectedPoint == nil ? "Latest" : "Selected").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                Text(format(p.value)).font(DS.Typo.bodyEmphasis).monospacedDigit()
                Text(p.date.formatted(.dateTime.month(.abbreviated).day())).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                Spacer(minLength: 0)
            }
            Text(statsLine(s)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func statsLine(_ s: ChartSeries.Summary) -> String {
        var parts = [(isTotal ? "Daily average " : "Average ") + format(s.average)]
        if let c = s.change { parts.append("change " + (c >= 0 ? "+" : "−") + format(abs(c))) }
        return parts.joined(separator: " · ")
    }

    private func daysLine(_ days: Int) -> String {
        days == 1 ? "1 day of data in the \(range.phrase)" : "\(days) days of data in the \(range.phrase)"
    }

    private func chart(_ pts: [ChartSeries.Point]) -> some View {
        let sel = selectedPoint
        return Chart(pts) { p in
            if isTotal {
                BarMark(x: .value("Day", p.date, unit: .day), y: .value(MetricNames.name(name), p.value))
                    .foregroundStyle(accent.opacity(sel == nil || sel == p ? 1 : 0.4))
            } else {
                PointMark(x: .value("Date", p.date), y: .value(MetricNames.name(name), p.value))
                    .foregroundStyle(accent.opacity(sel == nil || sel == p ? 1 : 0.4))
                    .symbolSize(sel == p ? 60 : 30)
            }
        }
        // The whole range on the axis, so five days of data never looks like a full year.
        .chartXScale(domain: start...Date())
        .chartXSelection(value: $selected)
        .chartYScale(domain: .automatic(includesZero: isTotal))
        .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in AxisGridLine().foregroundStyle(DS.Palette.secondary.opacity(0.15)); AxisValueLabel() } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel() } }
        .frame(height: 140)
        .accessibilityLabel("\(MetricNames.name(name)) chart")
    }
}

/// The one segmented range control for a Charts page.
struct ChartRangePicker: View {
    @Binding var range: ChartRange
    var body: some View {
        Picker("Range", selection: $range) {
            ForEach(ChartRange.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// Hevy weekly volume in the user's unit: value on tap, weeks with no training shown as a dot on zero.
struct WeeklyVolumeChart: View {
    @Environment(AppModel.self) private var model
    let weeks: [WeekPoint]
    var accent: Color = DS.Palette.accent
    @State private var selected: Date?

    private var unit: String { model.useLbs ? "lb" : "kg" }
    private func volume(_ w: WeekPoint) -> Double { Fmt.weightValue(w.tonnageKg, lbs: model.useLbs) }

    private var selectedWeek: WeekPoint? {
        guard let selected else { return nil }
        return weeks.min { abs($0.weekStart.addingTimeInterval(3.5 * 86_400).timeIntervalSince(selected)) < abs($1.weekStart.addingTimeInterval(3.5 * 86_400).timeIntervalSince(selected)) }
    }

    /// Reference line: the average of weeks you trained, leaving out the current (unfinished) week.
    /// There is no stored volume goal, so the line is your own typical week, never an invented target.
    /// Nil with fewer than 2 such weeks.
    nonisolated static func typicalVolumeKg(_ weeks: [WeekPoint], now: Date = Date(), calendar: Calendar = .current) -> Double? {
        let done = weeks.filter { $0.sessions > 0 && !calendar.isDate($0.weekStart, equalTo: now, toGranularity: .weekOfYear) }
        guard done.count >= 2 else { return nil }
        return done.map(\.tonnageKg).reduce(0, +) / Double(done.count)
    }

    private func line(_ w: WeekPoint) -> String {
        let label = Calendar.current.isDate(w.weekStart, equalTo: Date(), toGranularity: .weekOfYear) ? "This week" : "Week of " + w.weekStart.formatted(.dateTime.month(.abbreviated).day())
        guard w.sessions > 0 else { return label + ": no training" }
        return "\(label): \(Int(volume(w).rounded()).formatted()) \(unit) · \(w.sessions) workout\(w.sessions == 1 ? "" : "s")"
    }

    var body: some View {
        let sel = selectedWeek
        let typical = Self.typicalVolumeKg(weeks).map { Fmt.weightValue($0, lbs: model.useLbs) }
        VStack(alignment: .leading, spacing: DS.Space.s) {
            if let w = sel ?? weeks.last {
                Text(line(w)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).monospacedDigit()
            }
            Chart {
                ForEach(weeks) { w in
                    if w.sessions == 0 {
                        PointMark(x: .value("Week", w.weekStart, unit: .weekOfYear), y: .value("Volume", 0.0))
                            .foregroundStyle(DS.Palette.secondary.opacity(0.5))
                            .symbolSize(20)
                    } else {
                        BarMark(x: .value("Week", w.weekStart, unit: .weekOfYear), y: .value("Volume", volume(w)))
                            .foregroundStyle(accent.opacity(sel == nil || sel == w ? 1 : 0.4))
                            .cornerRadius(4)
                    }
                }
                if let typical {
                    RuleMark(y: .value("Typical week", typical))
                        .foregroundStyle(DS.Palette.secondary.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .chartXSelection(value: $selected)
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in AxisGridLine().foregroundStyle(DS.Palette.secondary.opacity(0.15)); AxisValueLabel() } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
            .frame(height: 140)
            .accessibilityLabel("Weekly volume in \(unit)")
            if let typical {
                Text("Dashed line: your typical training week, \(Int(typical.rounded()).formatted()) \(unit). Dots are weeks with no training.")
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
        }
        .padding(.vertical, DS.Space.s)
    }
}
