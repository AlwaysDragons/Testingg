import Charts
import SwiftUI

// A small bar chart of YMCA paychecks: the last two paid, then the next two (projected until every
// shift in them has ended). Same calendar-based estimates as the rest of the pay screen; nothing new
// is computed beyond ordering and the average of the paid ones.

enum PayTrend {
    struct Bar: Identifiable, Equatable, Sendable {
        var payday: Date
        var gross: Double
        /// Still has shifts that haven't ended (drawn faded).
        var projected: Bool
        var id: Date { payday }
    }

    /// Paychecks in payday order, each period once. `next` and `following` are projected unless all their shifts ended.
    static func bars(recent: [PaycheckEstimate], next: PaycheckEstimate?, following: PaycheckEstimate?, now: Date) -> [Bar] {
        var seen: Set<PayPeriod> = []
        var out: [Bar] = []
        let paid = recent.map { ($0, false) }
        let ahead = [next, following].compactMap { $0 }.map { ($0, !PaycheckLogic.split($0, at: now).isFinal) }
        for (e, projected) in paid + ahead where !seen.contains(e.period) {
            seen.insert(e.period)
            out.append(Bar(payday: e.payday, gross: e.gross, projected: projected))
        }
        return out.sorted { $0.payday < $1.payday }
    }

    /// Average of the paychecks already final (nil with none).
    static func paidAverage(_ bars: [Bar]) -> Double? {
        let paid = bars.filter { !$0.projected }
        guard !paid.isEmpty else { return nil }
        return paid.reduce(0) { $0 + $1.gross } / Double(paid.count)
    }
}

/// "Paychecks" chart section for the YMCA pay screen. Tap a bar for its amount.
struct PayTrendSection: View {
    let bars: [PayTrend.Bar]
    @State private var selected: Date?

    var body: some View {
        if bars.count >= 2 && bars.contains(where: { $0.gross > 0 }) {
            let sel = selected.flatMap { d in bars.min { abs($0.payday.timeIntervalSince(d)) < abs($1.payday.timeIntervalSince(d)) } }
            Section {
                Text(sel.map { "\(PaycheckView.dayLabel($0.payday)): \(PaycheckLogic.money($0.gross))" + ($0.projected ? " projected" : "") }
                     ?? PayTrend.paidAverage(bars).map { "Average paid: " + PaycheckLogic.money($0) } ?? "Tap a bar for its amount")
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).monospacedDigit()
                Chart(bars) { b in
                    BarMark(x: .value("Payday", b.payday, unit: .day), y: .value("Gross", b.gross))
                        .foregroundStyle(DS.Palette.accent.opacity(b.projected ? 0.4 : (sel == nil || sel == b ? 1 : 0.6)))
                }
                .chartXSelection(value: $selected)
                .chartXAxis { AxisMarks(values: bars.map(\.payday)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in AxisGridLine().foregroundStyle(DS.Palette.secondary.opacity(0.15)); AxisValueLabel() } }
                .frame(height: 140)
                .accessibilityLabel("Paychecks: " + bars.map { "\(PaycheckView.dayLabel($0.payday)) \(PaycheckLogic.money($0.gross))\($0.projected ? " projected" : "")" }.joined(separator: ", "))
            } header: { SectionHeader(title: "Paychecks") } footer: {
                Text("Faded bars are projected from shifts still ahead.")
            }
            .listRowBackground(DS.Palette.surface)
        }
    }
}
