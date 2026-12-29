import SwiftUI
import Charts

/// A chart the assistant attached to a reply (`charts` in the ai-agent reply, from its `show_chart` tool).
/// The numbers come from the assistant's own tool results; the app only draws them. Tolerant decoding:
/// an unknown kind draws as a line, points without a number are skipped.
struct ChatChartSpec: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Hashable, Sendable { case line, bar, area, ring, stat }

    struct Point: Codable, Hashable, Sendable {
        var x: String
        var y: Double

        init(x: String, y: Double) { self.x = x; self.y = y }

        enum CodingKeys: String, CodingKey { case x, y }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let s = try? c.decode(String.self, forKey: .x) { x = s }
            else if let n = try? c.decode(Double.self, forKey: .x) { x = ChatChartMath.format(n) }
            else { x = "" }
            y = try c.decode(Double.self, forKey: .y)
        }
    }

    struct Series: Codable, Hashable, Sendable {
        var name: String
        var points: [Point]

        init(name: String, points: [Point]) { self.name = name; self.points = points }

        enum CodingKeys: String, CodingKey { case name, points }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? c.decode(String.self, forKey: .name)) ?? ""
            // One bad point doesn't lose the chart.
            let raw = (try? c.decode([LossyPoint].self, forKey: .points)) ?? []
            points = raw.compactMap(\.point).filter { $0.y.isFinite }
        }
    }

    private struct LossyPoint: Decodable {
        let point: Point?
        init(from decoder: Decoder) throws { point = try? Point(from: decoder) }
    }

    var title: String
    var kind: Kind
    var unit: String?
    var series: [Series]
    var yLabel: String?
    var goal: Double?
    var note: String?

    init(title: String, kind: Kind, unit: String? = nil, series: [Series], yLabel: String? = nil, goal: Double? = nil, note: String? = nil) {
        self.title = title; self.kind = kind; self.unit = unit; self.series = series; self.yLabel = yLabel; self.goal = goal; self.note = note
    }

    /// `yLabel` matches "y_label" through the agent decoder's convertFromSnakeCase.
    enum CodingKeys: String, CodingKey { case title, kind, unit, series, yLabel, goal, note }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        kind = (try? c.decode(String.self, forKey: .kind)).flatMap(Kind.init(rawValue:)) ?? .line
        unit = (try? c.decodeIfPresent(String.self, forKey: .unit))?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        series = ((try? c.decode([Series].self, forKey: .series)) ?? []).filter { !$0.points.isEmpty }
        yLabel = (try? c.decodeIfPresent(String.self, forKey: .yLabel))?.nilIfEmpty
        goal = try? c.decodeIfPresent(Double.self, forKey: .goal)
        note = (try? c.decodeIfPresent(String.self, forKey: .note))?.nilIfEmpty
    }

    /// Worth drawing: at least one point (a line, bar or area needs two somewhere; a ring needs a goal).
    var isDrawable: Bool {
        guard !series.isEmpty else { return false }
        switch kind {
        case .stat: return true
        case .ring: return (goal ?? 0) > 0
        case .line, .bar, .area: return series.contains { $0.points.count >= 2 }
        }
    }

    /// Charts from a reply: drawable ones only, at most 3 (same cap as the server).
    static func cleaned(_ charts: [ChatChartSpec]?) -> [ChatChartSpec] {
        Array((charts ?? []).filter(\.isDrawable).prefix(3))
    }
}

/// Pure helpers for chat charts (tested in ChatChartsTests).
enum ChatChartMath {
    /// x values as dates when every point of every series is an ISO date or time; nil when any is a label.
    static func dates(_ spec: ChatChartSpec) -> [String: Date]? {
        var out: [String: Date] = [:]
        for s in spec.series {
            for p in s.points {
                guard p.x.count >= 10, let d = LifeCoding.parse(p.x) else { return nil }
                out[p.x] = d
            }
        }
        return out.isEmpty ? nil : out
    }

    /// "1,250", "82.5", "-3": whole numbers without decimals, others to one decimal (two below 1).
    static func format(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = abs(v) >= 10_000
        let whole = (v * 10).rounded() / 10 == v.rounded()
        f.maximumFractionDigits = whole ? 0 : (abs(v) < 1 ? 2 : 1)
        f.minimumFractionDigits = 0
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    /// "$1,250", "185 lb", "8 h", "42%".
    static func value(_ v: Double, unit: String?) -> String {
        let n = format(v)
        guard let unit, !unit.isEmpty else { return n }
        if unit == "$" || unit == "€" || unit == "£" { return v < 0 ? "-\(unit)\(format(-v))" : unit + n }
        if unit == "%" { return n + "%" }
        return "\(n) \(unit)"
    }

    /// The newest value of the first series.
    static func latest(_ spec: ChatChartSpec) -> Double? { spec.series.first?.points.last?.y }

    /// Last minus first of the first series (nil with fewer than 2 points).
    static func change(_ spec: ChatChartSpec) -> Double? {
        guard let pts = spec.series.first?.points, pts.count >= 2, let a = pts.first?.y, let b = pts.last?.y else { return nil }
        return b - a
    }

    /// "Up 10 lb", "Down 2.5 kg", "No change".
    static func changeText(_ spec: ChatChartSpec) -> String? {
        guard let d = change(spec) else { return nil }
        if abs(d) < 0.0001 { return "No change" }
        return (d > 0 ? "Up " : "Down ") + value(abs(d), unit: spec.unit)
    }

    /// Ring fill 0...1 (value of the first point over the goal).
    static func ringProgress(_ spec: ChatChartSpec) -> Double {
        guard let goal = spec.goal, goal > 0, let v = spec.series.first?.points.first?.y else { return 0 }
        return min(1, max(0, v / goal))
    }

    /// Index in `points` nearest to `date`.
    static func nearest(_ points: [ChatChartSpec.Point], to date: Date, dates: [String: Date]) -> Int? {
        points.indices.min { a, b in
            abs((dates[points[a].x] ?? .distantPast).timeIntervalSince(date)) < abs((dates[points[b].x] ?? .distantPast).timeIntervalSince(date))
        }
    }

    /// "Dec 4" for dates, the label itself otherwise.
    static func xText(_ x: String, dates: [String: Date]?) -> String {
        guard let d = dates?[x] else { return x }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = x.count > 10 ? "MMM d, h:mm a" : "MMM d"
        return f.string(from: d)
    }

    /// What VoiceOver reads: kind, each series from first to last with its range, and the goal.
    static func summary(_ spec: ChatChartSpec) -> String {
        let d = dates(spec)
        var parts: [String] = []
        switch spec.kind {
        case .stat:
            if let v = latest(spec) { parts.append(value(v, unit: spec.unit)) }
            if let c = changeText(spec) { parts.append(c.lowercased().hasPrefix("no") ? c : c + " since " + xText(spec.series[0].points[0].x, dates: d)) }
        case .ring:
            if let v = spec.series.first?.points.first?.y, let g = spec.goal {
                parts.append("\(value(v, unit: spec.unit)) of \(value(g, unit: spec.unit)), \(Int((ringProgress(spec) * 100).rounded())) percent")
            }
        case .line, .bar, .area:
            parts.append("\(spec.kind.rawValue) chart")
            for s in spec.series {
                guard let first = s.points.first, let last = s.points.last, let hi = s.points.map(\.y).max(), let lo = s.points.map(\.y).min() else { continue }
                let name = s.name.isEmpty ? "" : s.name + ": "
                parts.append(name + "from \(value(first.y, unit: spec.unit)) (\(xText(first.x, dates: d))) to \(value(last.y, unit: spec.unit)) (\(xText(last.x, dates: d))), "
                             + SiriSpeech.count(s.points.count, "point") + ", high \(value(hi, unit: spec.unit)), low \(value(lo, unit: spec.unit))")
            }
            if let g = spec.goal { parts.append("goal \(value(g, unit: spec.unit))") }
        }
        if let n = spec.note { parts.append(n) }
        return parts.joined(separator: ". ")
    }
}

/// One chart under a reply: single accent (extra series in lighter shades of it), faint gridlines, no legend
/// for one series. Tap (or slide sideways) to read a value; the readout replaces the latest value.
struct ChatChartView: View {
    let spec: ChatChartSpec
    @State private var selectedX: String?

    private var accent: Color { DS.Palette.accent }
    private var shades: [Color] { [accent, accent.opacity(0.55), accent.opacity(0.3)] }
    private var names: [String] { spec.series.enumerated().map { $0.element.name.isEmpty ? "Series \($0.offset + 1)" : $0.element.name } }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            switch spec.kind {
            case .stat: stat
            case .ring: ring
            case .line, .bar, .area:
                header
                plot
                    .frame(height: 170)
            }
            if let note = spec.note {
                Text(note).font(DS.Typo.micro).foregroundStyle(DS.Palette.tertiary)
            }
        }
        .padding(DS.Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spec.title.isEmpty ? "Chart" : spec.title)
        .accessibilityValue(ChatChartMath.summary(spec))
    }

    // MARK: Header and readout

    private var header: some View {
        let d = ChatChartMath.dates(spec)
        return HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
            Text(spec.title).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).lineLimit(1)
            Spacer(minLength: DS.Space.s)
            if let x = selectedX {
                Text(readout(at: x) + " · " + ChatChartMath.xText(x, dates: d))
                    .font(DS.Typo.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(DS.Palette.primary)
                    .lineLimit(1)
                    .transition(.opacity)
            } else if let v = ChatChartMath.latest(spec) {
                Text(ChatChartMath.value(v, unit: spec.unit))
                    .font(DS.Typo.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(DS.Palette.primary)
            }
        }
        .frame(minHeight: 20)
        .animation(DS.Motion.quick, value: selectedX)
    }

    /// Values of every series at x ("195 lb", or "Top set 195 lb · Volume 3,200 lb").
    private func readout(at x: String) -> String {
        let values = spec.series.enumerated().compactMap { i, s -> String? in
            guard let p = s.points.first(where: { $0.x == x }) else { return nil }
            let v = ChatChartMath.value(p.y, unit: spec.unit)
            return spec.series.count > 1 ? "\(names[i]) \(v)" : v
        }
        return values.joined(separator: " · ")
    }

    // MARK: Plots

    @ViewBuilder private var plot: some View {
        if let d = ChatChartMath.dates(spec) {
            dateChart(d)
        } else {
            labelChart
        }
    }

    private func dateChart(_ d: [String: Date]) -> some View {
        let all = d.values.sorted()
        let span = (all.last ?? Date()).timeIntervalSince(all.first ?? Date())
        let axisFormat: Date.FormatStyle = span > 75 * 86_400 ? .dateTime.month(.abbreviated) : .dateTime.month(.abbreviated).day()
        return Chart {
            ForEach(Array(spec.series.enumerated()), id: \.offset) { i, s in
                ForEach(Array(s.points.enumerated()), id: \.offset) { _, p in
                    if let date = d[p.x] { mark(x: .value("Date", date), y: p.y, series: names[i]) }
                }
            }
            goalMark
            if let x = selectedX, let date = d[x] {
                RuleMark(x: .value("Date", date)).foregroundStyle(DS.Palette.secondary.opacity(0.35))
            }
        }
        .chartForegroundStyleScale(domain: names, range: Array(shades.prefix(max(1, names.count))))
        .chartLegend(spec.series.count > 1 ? .visible : .hidden)
        .chartYScale(domain: .automatic(includesZero: spec.kind == .bar))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(DS.Palette.secondary.opacity(0.12))
                AxisValueLabel(format: axisFormat)
            }
        }
        .chartYAxis { yAxis }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { v in select(at: v.location.x, proxy: proxy, geo: geo, dates: d) })
                    .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { v in
                        guard abs(v.translation.width) > abs(v.translation.height) else { return }
                        select(at: v.location.x, proxy: proxy, geo: geo, dates: d)
                    })
            }
        }
    }

    private var labelChart: some View {
        let labels = spec.series.flatMap { $0.points.map(\.x) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return Chart {
            ForEach(Array(spec.series.enumerated()), id: \.offset) { i, s in
                ForEach(Array(s.points.enumerated()), id: \.offset) { _, p in
                    mark(x: .value("Label", p.x), y: p.y, series: names[i])
                }
            }
            goalMark
            if let x = selectedX {
                RuleMark(x: .value("Label", x)).foregroundStyle(DS.Palette.secondary.opacity(0.35))
            }
        }
        .chartForegroundStyleScale(domain: names, range: Array(shades.prefix(max(1, names.count))))
        .chartLegend(spec.series.count > 1 ? .visible : .hidden)
        .chartYScale(domain: .automatic(includesZero: spec.kind == .bar))
        .chartXScale(domain: labels)
        .chartXAxis {
            AxisMarks { _ in AxisValueLabel() }
        }
        .chartYAxis { yAxis }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { v in selectLabel(at: v.location.x, proxy: proxy, geo: geo) })
                    .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { v in
                        guard abs(v.translation.width) > abs(v.translation.height) else { return }
                        selectLabel(at: v.location.x, proxy: proxy, geo: geo)
                    })
            }
        }
    }

    private var yAxis: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
            AxisGridLine().foregroundStyle(DS.Palette.secondary.opacity(0.12))
            AxisValueLabel()
        }
    }

    @ChartContentBuilder
    private func mark<X: Plottable>(x: PlottableValue<X>, y: Double, series: String) -> some ChartContent {
        switch spec.kind {
        case .bar:
            BarMark(x: x, y: .value("Value", y))
                .foregroundStyle(by: .value("Series", series))
                .position(by: .value("Series", series))
                .cornerRadius(4)
        case .area:
            AreaMark(x: x, y: .value("Value", y), series: .value("Series", series))
                .foregroundStyle(by: .value("Series", series))
                .opacity(0.35)
                .interpolationMethod(.monotone)
            LineMark(x: x, y: .value("Value", y), series: .value("Series", series))
                .foregroundStyle(by: .value("Series", series))
                .lineStyle(StrokeStyle(lineWidth: DS.Chart.lineWidth))
                .interpolationMethod(.monotone)
        default:
            LineMark(x: x, y: .value("Value", y), series: .value("Series", series))
                .foregroundStyle(by: .value("Series", series))
                .lineStyle(StrokeStyle(lineWidth: DS.Chart.lineWidth, lineCap: .round))
                .interpolationMethod(.monotone)
            PointMark(x: x, y: .value("Value", y))
                .foregroundStyle(by: .value("Series", series))
                .symbolSize(18)
        }
    }

    @ChartContentBuilder
    private var goalMark: some ChartContent {
        if let g = spec.goal {
            RuleMark(y: .value("Goal", g))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(DS.Palette.secondary.opacity(0.5))
        }
    }

    private func select(at x: CGFloat, proxy: ChartProxy, geo: GeometryProxy, dates: [String: Date]) {
        guard let frame = proxy.plotFrame, let first = spec.series.first else { return }
        let local = x - geo[frame].origin.x
        guard let date: Date = proxy.value(atX: local), let i = ChatChartMath.nearest(first.points, to: date, dates: dates) else { return }
        setSelected(first.points[i].x)
    }

    private func selectLabel(at x: CGFloat, proxy: ChartProxy, geo: GeometryProxy) {
        guard let frame = proxy.plotFrame else { return }
        let local = x - geo[frame].origin.x
        guard let label: String = proxy.value(atX: local) else { return }
        setSelected(label)
    }

    private func setSelected(_ x: String) {
        // A second tap on the same point clears the readout.
        let next: String? = selectedX == x ? nil : x
        if next != selectedX { DS.Haptics.selection() }
        selectedX = next
    }

    // MARK: Stat and ring

    private var stat: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(spec.title).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            if let v = ChatChartMath.latest(spec) {
                Text(ChatChartMath.value(v, unit: spec.unit)).font(DS.Typo.largeNumber).foregroundStyle(DS.Palette.primary)
            }
            if let c = ChatChartMath.changeText(spec) {
                Text(c).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
        }
    }

    private var ring: some View {
        HStack(spacing: DS.Space.m) {
            ProgressRing(progress: ChatChartMath.ringProgress(spec), accent: accent, lineWidth: DS.Chart.ringWidth, size: 56)
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(spec.title).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                if let v = spec.series.first?.points.first?.y, let g = spec.goal {
                    Text("\(ChatChartMath.value(v, unit: spec.unit)) of \(ChatChartMath.value(g, unit: spec.unit))")
                        .font(DS.Typo.number).foregroundStyle(DS.Palette.primary)
                }
            }
        }
    }
}
