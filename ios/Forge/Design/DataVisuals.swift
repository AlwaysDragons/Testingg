import SwiftUI

// Data visuals with one shared style (`DS.Chart`): single series, area color, faint track,
// no gridlines or legends. Each one has a VoiceOver label with the real values.

// MARK: - Ring

/// A progress ring with optional center content. Fills with `DS.Motion.fill`.
///
///     DSRing(progress: 0.6, color: DS.Palette.area(.nutrition))
///     DSRing(progress: 3/4, color: DS.Palette.area(.gym), size: 64) { DSNumber(value: "3", unit: "/4", size: .small) }
struct DSRing<Center: View>: View {
    /// 0...1 (values above 1 show a full ring).
    let progress: Double
    var color: Color = DS.Palette.accent
    var size: CGFloat = 44
    var lineWidth: CGFloat = DS.Chart.ringWidth
    /// VoiceOver label; defaults to "N percent".
    var accessibilityText: String? = nil
    @ViewBuilder var center: Center

    var body: some View {
        let p = min(1, max(0, progress.isFinite ? progress : 0))
        ZStack {
            Circle().stroke(color.opacity(DS.Chart.trackOpacity), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: p)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            center
        }
        .frame(width: size, height: size)
        .animation(DS.Motion.fill, value: p)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText ?? "\(Int((p * 100).rounded())) percent")
    }
}

extension DSRing where Center == EmptyView {
    init(progress: Double, color: Color = DS.Palette.accent, size: CGFloat = 44, lineWidth: CGFloat = DS.Chart.ringWidth, accessibilityText: String? = nil) {
        self.init(progress: progress, color: color, size: size, lineWidth: lineWidth, accessibilityText: accessibilityText) { EmptyView() }
    }
}

// MARK: - Progress bar

/// A slim horizontal progress bar.
///
///     DSProgressBar(progress: 40.0 / 64, color: DS.Palette.area(.nutrition))
struct DSProgressBar: View {
    let progress: Double
    var color: Color = DS.Palette.accent
    var height: CGFloat = DS.Chart.barHeight
    var accessibilityText: String? = nil

    var body: some View {
        let p = min(1, max(0, progress.isFinite ? progress : 0))
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(DS.Chart.trackOpacity))
                Capsule().fill(color).frame(width: p == 0 ? 0 : max(height, geo.size.width * p))
            }
        }
        .frame(height: height)
        .animation(DS.Motion.fill, value: p)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText ?? "\(Int((p * 100).rounded())) percent")
    }
}

// MARK: - Earned vs scheduled

/// Two-part bar: what's done (solid) and what's planned (lighter), out of an optional goal.
/// For pay: earned vs scheduled; for workouts: done vs planned this week.
///
///     DSSplitBar(done: 212.85, planned: 243.19, color: DS.Palette.area(.money),
///                doneLabel: "Earned", plannedLabel: "Scheduled", format: { $0.formatted(.currency(code: "USD")) })
struct DSSplitBar: View {
    let done: Double
    let planned: Double
    /// The bar's full width in the same unit. Nil = done + planned.
    var total: Double? = nil
    var color: Color = DS.Palette.accent
    var height: CGFloat = DS.Chart.barHeight + 2
    var doneLabel: String = "Done"
    var plannedLabel: String = "Planned"
    /// Value formatter for the legend and VoiceOver.
    var format: (Double) -> String = { $0.formatted(.number.precision(.fractionLength(0...1))) }
    /// Show the two-item legend under the bar.
    var showsLegend = true

    var body: some View {
        let d = max(0, done), pl = max(0, planned)
        let full = max(total ?? (d + pl), d + pl, 0.0001)
        VStack(alignment: .leading, spacing: DS.Space.s) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(DS.Chart.trackOpacity * 0.6))
                    Capsule().fill(color.opacity(DS.Chart.scheduledOpacity))
                        .frame(width: w * CGFloat((d + pl) / full))
                    Capsule().fill(color)
                        .frame(width: d == 0 ? 0 : max(height, w * CGFloat(d / full)))
                }
            }
            .frame(height: height)
            if showsLegend {
                HStack(spacing: DS.Space.m) {
                    legend(doneLabel, format(d), color)
                    legend(plannedLabel, format(pl), color.opacity(DS.Chart.scheduledOpacity))
                    Spacer(minLength: 0)
                }
            }
        }
        .animation(DS.Motion.fill, value: d)
        .animation(DS.Motion.fill, value: pl)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(doneLabel) \(format(d)), \(plannedLabel) \(format(pl))")
    }

    private func legend(_ title: String, _ value: String, _ swatch: Color) -> some View {
        HStack(spacing: DS.Space.xs) {
            Circle().fill(swatch).frame(width: 8, height: 8)
            Text(title).foregroundStyle(DS.Palette.secondary)
            Text(value).foregroundStyle(DS.Palette.primary).monospacedDigit()
        }
        .font(DS.Typo.caption)
        .lineLimit(1)
    }
}

// MARK: - Sparkline

/// A small line of recent values, with a faint fill and a dot on the latest value.
///
///     DSSparkline(values: [185, 190, 190, 195, 200], color: DS.Palette.area(.gym))
struct DSSparkline: View {
    let values: [Double]
    var color: Color = DS.Palette.accent
    var height: CGFloat = 32
    var showsFill = true
    var showsLastDot = true
    var accessibilityText: String? = nil

    var body: some View {
        GeometryReader { geo in
            let inset: CGFloat = showsLastDot ? 3 : 1
            let area = CGSize(width: max(0, geo.size.width - inset * 2), height: max(0, geo.size.height - inset * 2))
            let pts = TrendLine.points(values, in: area).map { CGPoint(x: $0.x + inset, y: $0.y + inset) }
            ZStack {
                if showsFill, let first = pts.first, let last = pts.last {
                    Path { p in
                        p.move(to: CGPoint(x: first.x, y: geo.size.height))
                        for pt in pts { p.addLine(to: pt) }
                        p.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                        p.closeSubpath()
                    }
                    .fill(color.opacity(DS.Chart.fillOpacity))
                }
                Path { p in
                    guard let first = pts.first else { return }
                    p.move(to: first)
                    for pt in pts.dropFirst() { p.addLine(to: pt) }
                }
                .stroke(color, style: StrokeStyle(lineWidth: DS.Chart.lineWidth, lineCap: .round, lineJoin: .round))
                if showsLastDot, let last = pts.last {
                    Circle().fill(color).frame(width: 6, height: 6).position(last)
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText ?? defaultLabel)
    }

    private var defaultLabel: String {
        guard let first = values.first, let last = values.last else { return "No data" }
        let f: (Double) -> String = { $0.formatted(.number.precision(.fractionLength(0...1))) }
        return "Trend from \(f(first)) to \(f(last)), \(values.count) points"
    }
}

// MARK: - Week dots

/// Seven dots for a week: done, partial, missed, upcoming or rest, with today outlined.
///
///     DSWeekDots(days: DSWeekDots.week(done: [0, 2], today: 3), color: DS.Palette.area(.gym))
struct DSWeekDots: View {
    enum DayState: Sendable { case done, partial, missed, upcoming, rest }

    struct Day: Identifiable, Sendable {
        var id: Int
        /// Short label ("M"); empty hides the label.
        var label: String
        var state: DayState
        var isToday = false
    }

    let days: [Day]
    var color: Color = DS.Palette.accent
    var showsLabels = true

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days) { day in
                VStack(spacing: DS.Space.xs) {
                    dot(day)
                    if showsLabels, !day.label.isEmpty {
                        Text(day.label)
                            .font(DS.Typo.micro)
                            .foregroundStyle(day.isToday ? DS.Palette.primary : DS.Palette.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder private func dot(_ day: Day) -> some View {
        let s = DS.Chart.dotSize
        ZStack {
            switch day.state {
            case .done: Circle().fill(color)
            case .partial: Circle().fill(color.opacity(0.45))
            case .missed: Circle().fill(DS.Palette.raised)
            case .upcoming: Circle().strokeBorder(DS.Palette.hairlineStrong, lineWidth: 1.5)
            case .rest: Capsule().fill(DS.Palette.raised).frame(width: s, height: 3)
            }
        }
        .frame(width: s, height: s)
        .padding(3)
        .overlay(Circle().strokeBorder(day.isToday ? DS.Palette.primary.opacity(0.7) : .clear, lineWidth: 1.5))
    }

    private var accessibilityText: String {
        let done = days.filter { $0.state == .done }.count
        let partial = days.filter { $0.state == .partial }.count
        return "\(done) of \(days.count) days done" + (partial > 0 ? ", \(partial) partly" : "")
    }

    /// A Monday-first week (follows the locale's first weekday) with `done` day indexes (0 = first day)
    /// and today's index. Days before today that aren't done are missed; after today, upcoming.
    static func week(done: Set<Int>, today: Int, partial: Set<Int> = [], rest: Set<Int> = [], calendar: Calendar = .current) -> [Day] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return (0..<7).map { i in
            let state: DayState = done.contains(i) ? .done : partial.contains(i) ? .partial : rest.contains(i) ? .rest : (i < today ? .missed : .upcoming)
            return Day(id: i, label: symbols[(first + i) % 7], state: state, isToday: i == today)
        }
    }
}

// MARK: - Mini timeline

/// A horizontal day/period timeline: colored segments for events or shifts, and a "now" marker.
///
///     DSMiniTimeline(segments: [.init(start: s, end: e, color: DS.Palette.area(.money), title: "Lifeguard")],
///                    range: dayStart...dayEnd, now: .now)
struct DSMiniTimeline: View {
    struct Segment: Identifiable {
        var id = UUID()
        var start: Date
        var end: Date
        var color: Color = DS.Palette.accent
        var title: String = ""
        /// Lighter fill for planned/tentative segments.
        var isTentative = false
    }

    let segments: [Segment]
    let range: ClosedRange<Date>
    var now: Date? = nil
    var height: CGFloat = 14
    /// Hour labels at the start and end of the range.
    var showsEndLabels = true

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            GeometryReader { geo in
                let w = geo.size.width
                let span = max(1, range.upperBound.timeIntervalSince(range.lowerBound))
                let lower = range.lowerBound
                let x: (Date) -> CGFloat = { d in CGFloat(min(max(0, d.timeIntervalSince(lower) / span), 1)) * w }
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(DS.Palette.raised)
                    ForEach(segments) { seg in
                        let x0 = x(seg.start), x1 = x(seg.end)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(seg.color.opacity(seg.isTentative ? DS.Chart.scheduledOpacity : 1))
                            .frame(width: max(3, x1 - x0))
                            .offset(x: x0)
                    }
                    if let now, range.contains(now) {
                        Capsule().fill(DS.Palette.primary)
                            .frame(width: 2, height: height + 6)
                            .offset(x: x(now) - 1)
                    }
                }
            }
            .frame(height: height)
            if showsEndLabels {
                HStack {
                    Text(range.lowerBound, format: .dateTime.hour())
                    Spacer()
                    Text(range.upperBound, format: .dateTime.hour())
                }
                .font(DS.Typo.micro)
                .foregroundStyle(DS.Palette.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard !segments.isEmpty else { return "Nothing scheduled" }
        return segments.map { seg in
            let t = seg.start.formatted(date: .omitted, time: .shortened) + " to " + seg.end.formatted(date: .omitted, time: .shortened)
            return seg.title.isEmpty ? t : "\(seg.title), \(t)"
        }.joined(separator: "; ")
    }
}
