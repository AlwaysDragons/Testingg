import SwiftUI
import WidgetKit

// MARK: - Budget (Home Screen small/medium + Lock Screen)
// This month's spending against the Money area's budget, from the numbers the app loaded
// (`WidgetSnapshot.money`). Amounts are privacySensitive, so they're hidden on a locked phone.

struct BudgetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeBudget", provider: Phase3Provider()) { entry in
            BudgetWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://money"))
        }
        .configurationDisplayName("Budget")
        .description("What's left of this month's budget, and per day.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct BudgetWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date

    /// This month's numbers, or nil with an honest status line (no made-up numbers).
    private var state: (money: WidgetSnapshot.Money?, status: String) {
        if snapshot.isBlank3 { return (nil, snapshot.blankStatus3) }
        guard let m = snapshot.money else { return (nil, "Open Money in Forge") }
        guard m.isCurrent(at: now) else { return (nil, "Open Forge to refresh") }
        return (m, "")
    }

    private func tint(_ m: WidgetSnapshot.Money) -> Color {
        guard let used = m.used else { return .accentColor }
        return m.isOver ? .red : used >= 0.9 ? .orange : .accentColor
    }

    var body: some View {
        let s = state
        switch family {
        case .accessoryInline:
            if let m = s.money {
                Text(MoneyGlanceText.headline(m)).privacySensitive()
            } else {
                Text("Budget: \(s.status)")
            }
        case .accessoryCircular:
            circular(s.money)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label("Budget", systemImage: "creditcard").font(.caption).widgetAccentable().lineLimit(1)
                if let m = s.money {
                    Text(MoneyGlanceText.headline(m)).font(.headline).lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
                    if let used = m.used {
                        ProgressView(value: used).privacySensitive()
                    } else {
                        Text("this month").font(.caption2).foregroundStyle(.secondary)
                    }
                } else {
                    Text(s.status).font(.caption).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        case .systemMedium:
            HStack(alignment: .center, spacing: 16) {
                small(s)
                if let m = s.money, let used = m.used {
                    Gauge(value: used) { EmptyView() } currentValueLabel: {
                        Text("\(Int((used * 100).rounded()))%").font(.caption.weight(.semibold)).monospacedDigit()
                    }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(tint(m))
                    .scaleEffect(1.4)
                    .frame(width: 80)
                    .privacySensitive()
                    .accessibilityLabel("\(Int((used * 100).rounded())) percent of the budget used")
                }
            }
        default:
            small(s)
        }
    }

    private func small(_ s: (money: WidgetSnapshot.Money?, status: String)) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Budget", systemImage: "creditcard").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if let m = s.money {
                Text(MoneyGlanceText.headline(m))
                    .font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(m.isOver ? Color.red : Color.primary)
                    .lineLimit(1).minimumScaleFactor(0.6).privacySensitive()
                if let used = m.used {
                    ProgressView(value: used).tint(tint(m)).privacySensitive()
                }
                Text(MoneyGlanceText.detail(m, at: now))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2).privacySensitive()
            } else {
                Text(s.status).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func circular(_ m: WidgetSnapshot.Money?) -> some View {
        if let m, let used = m.used {
            Gauge(value: used) {
                Image(systemName: "creditcard")
            } currentValueLabel: {
                Text("\(Int((used * 100).rounded()))").monospacedDigit().privacySensitive()
            }
            .gaugeStyle(.accessoryCircular)
            .privacySensitive()
            .accessibilityLabel("Budget \(Int((used * 100).rounded())) percent used. " + MoneyGlanceText.headline(m))
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "creditcard").font(.title3).widgetAccentable()
            }
            .accessibilityLabel(m == nil ? "Budget not loaded" : "No monthly budget set")
        }
    }
}

// MARK: - Next paycheck, round Lock Screen size

/// The amount in a circle: "$412" under a dollar sign, with the payday's weekday.
struct PaycheckCircularView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        let cal = Calendar.current
        if !snapshot.isBlank3, let p = snapshot.paycheck, p.date >= cal.startOfDay(for: now), !snapshot.isStale(at: now) {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Text(cal.isDate(p.date, inSameDayAs: now) ? "Today" : p.date.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.caption2).widgetAccentable()
                    Text(p.gross.formatted(.currency(code: "USD").precision(.fractionLength(0))))
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .privacySensitive()
                }
                .padding(.horizontal, 2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Next paycheck about \(p.gross.formatted(.currency(code: "USD").precision(.fractionLength(0)))), \(p.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))")
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "dollarsign.circle").font(.title3).widgetAccentable()
            }
            .accessibilityLabel("Next paycheck: open Forge")
        }
    }
}
