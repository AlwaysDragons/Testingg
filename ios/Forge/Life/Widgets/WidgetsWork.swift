import SwiftUI

// Lawn Bros, YMCA pay and Money widgets. Pure views over snapshots; `WidgetHost` wires data and intents.
// Texts and calls open prefilled; nothing is ever sent automatically.

// MARK: - Lawn Bros

struct LawnBrosWidgetBody: View {
    let snapshot: LawnBrosSnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.lawnBros.availableActions
    /// Lead first ("leads"), next job first ("jobs") or this month's earnings first ("earned").
    var metric: String? = nil
    let send: (WidgetIntent) -> Void

    private var urgencyText: String? { snapshot.leadsWaiting > 0 ? snapshot.waitText : nil }

    var body: some View {
        ForgeWidgetShell(kind: .lawnBros, accent: accent, size: size, urgency: snapshot.urgency, urgencyText: urgencyText) {
            switch size {
            case .small: small
            case .wide: wide
            case .large: large
            }
        } actions: {
            actionRow
        }
    }

    @ViewBuilder private var hero: some View {
        switch metric ?? "" {
        case "earned" where snapshot.earnedThisMonth != nil:
            DSNumber(value: WidgetFormat.money(snapshot.earnedThisMonth ?? 0), unit: "this month", size: .large, color: accent)
        case "jobs" where snapshot.nextJob != nil:
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(snapshot.nextJob?.customer ?? "").font(DS.Typo.bodyEmphasis).dsLineLimit(1)
                Text(snapshot.nextJob?.when ?? "").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
        default:
            if snapshot.leadsWaiting > 0 {
                DSNumber(value: "\(snapshot.leadsWaiting)", unit: snapshot.leadsWaiting == 1 ? "lead waiting" : "leads waiting",
                         size: .large, color: snapshot.urgency == .normal ? accent : snapshot.urgency.color)
            } else if let j = snapshot.nextJob {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text("Next job").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    Text(j.customer).font(DS.Typo.bodyEmphasis).dsLineLimit(1)
                    Text(j.when).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
            } else if let e = snapshot.earnedThisMonth {
                DSNumber(value: WidgetFormat.money(e), unit: "this month", size: .large, color: accent)
            }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            hero
            if snapshot.leadsWaiting > 0, let wait = snapshot.waitText {
                Text(wait).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            } else if snapshot.rebookDue > 0 {
                Text("\(snapshot.rebookDue) to rebook").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
        }
    }

    private var wide: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .top) {
                hero
                Spacer(minLength: DS.Space.s)
                if snapshot.rebookDue > 0 { WidgetStat(value: "\(snapshot.rebookDue)", label: "to rebook") }
            }
            if let j = snapshot.nextJob, metric != "jobs" {
                WidgetRowText(title: "Next: " + j.customer + (j.service.isEmpty ? "" : " · " + j.service), detail: j.when)
            }
            if let lead = snapshot.leads.first { leadRow(lead) }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .top, spacing: DS.Space.m) {
                WidgetStat(value: "\(snapshot.leadsWaiting)", label: "leads waiting",
                           color: snapshot.leadsWaiting > 0 ? snapshot.urgency.color : DS.Palette.primary)
                WidgetStat(value: "\(snapshot.rebookDue)", label: "to rebook")
                if let e = snapshot.earnedThisMonth { WidgetStat(value: WidgetFormat.money(e), label: "earned this month", color: accent) }
            }
            if let j = snapshot.nextJob {
                WidgetRowText(title: "Next: " + j.customer + (j.service.isEmpty ? "" : " · " + j.service),
                              detail: [j.when, j.address].filter { !$0.isEmpty }.joined(separator: " · "))
            }
            ForEach(snapshot.leads.prefix(3)) { leadRow($0) }
        }
    }

    private func leadRow(_ l: LawnBrosSnapshot.Lead) -> some View {
        let wait = l.hoursWaiting.map { $0 < 48 ? "\(Int($0.rounded()))h" : "\(Int(($0 / 24).rounded()))d" }
        let detail = [l.service.nilIfBlank, l.area.nilIfBlank, wait.map { "waiting " + $0 }].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: DS.Space.s) {
            WidgetRowText(title: l.name, detail: detail.nilIfBlank)
            // Nextdoor leads without a phone still get Text (copies the reply, opens the post); a quote needs a number.
            if actions.contains(.text), !l.isQuote || !l.phone.isEmpty {
                iconButton("message", "Text \(l.name)") { send(.action(.text, target: l.id)) }
            }
            if actions.contains(.call), !l.phone.isEmpty {
                iconButton("phone", "Call \(l.name)") { send(.action(.call, target: l.id)) }
            }
        }
        .contextMenu {
            if actions.contains(.markContacted) {
                Button("Mark contacted", systemImage: "checkmark.bubble") { send(.action(.markContacted, target: l.id)) }
            }
        }
    }

    private func iconButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button { DS.Haptics.tap(); action() } label: {
            Image(systemName: symbol)
                .font(DS.Typo.secondary.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                .background(accent.opacity(0.14), in: Circle().inset(by: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .padding(.vertical, -DS.Space.s)
        .accessibilityLabel(label)
    }

    @ViewBuilder private var actionRow: some View {
        let compact = size == .small
        HStack(spacing: DS.Space.s) {
            if actions.contains(.markContacted), let lead = snapshot.leads.first {
                WidgetActionButton(title: "Mark contacted", symbol: ForgeWidgetAction.markContacted.symbol, accent: accent, compact: compact) {
                    send(.action(.markContacted, target: lead.id))
                }
            }
            if actions.contains(.newQuote) {
                WidgetActionButton(title: "New quote", symbol: ForgeWidgetAction.newQuote.symbol, accent: accent, compact: compact) {
                    send(.action(.newQuote))
                }
            }
        }
    }
}

// MARK: - YMCA pay

struct PayWidgetBody: View {
    let snapshot: PaySnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.paycheck.availableActions
    var now = Date()
    let send: (WidgetIntent) -> Void

    private var payday: String { snapshot.payday.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
    /// Shifts still ahead or running: the total is a projection, not money already earned.
    private var isProjected: Bool { snapshot.inProgress + snapshot.scheduled > 0 }
    private var paydayLine: String { (isProjected ? "projected · " : "on ") + payday }

    var body: some View {
        ForgeWidgetShell(kind: .paycheck, title: snapshot.isNextPeriod ? "YMCA pay · next period" : nil, accent: accent, size: size) {
            switch size {
            case .small: small
            case .wide: wide
            case .large: large
            }
        } actions: {
            if actions.contains(.switchPeriod), size != .small {
                WidgetActionButton(title: snapshot.isNextPeriod ? "This period" : "Next period", symbol: ForgeWidgetAction.switchPeriod.symbol,
                                   accent: accent) { send(.action(.switchPeriod)) }
            }
        }
    }

    private var bar: some View {
        DSSplitBar(done: snapshot.earned, planned: snapshot.inProgress + snapshot.scheduled, color: accent,
                   doneLabel: "Earned", plannedLabel: "Scheduled", format: { WidgetFormat.money($0) }, showsLegend: size != .small)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            DSNumber(value: WidgetFormat.money(snapshot.gross), size: .large)
            Text(paydayLine.capitalizedFirst).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            bar
        }
        // Switching periods on small is in the long-press menu (a long-press here would block that menu).
    }

    private var wide: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .firstTextBaseline) {
                DSNumber(value: WidgetFormat.money(snapshot.gross), unit: paydayLine, size: .large)
                Spacer(minLength: 0)
            }
            bar
            shiftLine
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            wide
            HStack(spacing: DS.Space.m) {
                WidgetStat(value: Summaries.number(snapshot.hours), unit: "h", label: "\(snapshot.shiftCount) shift\(snapshot.shiftCount == 1 ? "" : "s")")
                WidgetStat(value: WidgetFormat.money(snapshot.earned), label: "earned so far", color: accent)
                if snapshot.inProgress > 0 { WidgetStat(value: WidgetFormat.money(snapshot.inProgress), label: "in progress") }
            }
            Text(snapshot.periodLabel).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
        }
    }

    @ViewBuilder private var shiftLine: some View {
        if let s = snapshot.shiftNow {
            WidgetRowText(title: "On shift until " + WidgetFormat.clock(s.end), detail: s.title + " · counts once it ends", detailColor: DS.Palette.secondary)
        } else if let s = snapshot.nextShift {
            WidgetRowText(title: "Next shift " + Overview.day(s.start, now: now, calendar: .current) + " " + WidgetFormat.clock(s.start),
                          detail: s.title + " · " + WidgetFormat.money(s.pay))
        }
    }
}

// MARK: - Money

struct MoneyWidgetBody: View {
    let snapshot: MoneySnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.money.availableActions
    var metric: String? = nil
    let send: (WidgetIntent) -> Void

    var body: some View {
        ForgeWidgetShell(kind: .money, title: "Money this month", accent: accent, size: size, urgency: snapshot.urgency,
                         urgencyText: snapshot.urgency == .normal ? nil : "Spending more than income") {
            switch size {
            case .small: small
            case .wide: stats
            case .large: large
            }
        } actions: {
            if actions.contains(.addExpense) {
                WidgetActionButton(title: "Add expense", symbol: ForgeWidgetAction.addExpense.symbol, accent: accent, compact: size == .small) {
                    send(.action(.addExpense))
                }
            }
        }
    }

    private func signed(_ v: Double) -> String { (v < 0 ? "−" : "") + snapshot.format(abs(v)) }

    @ViewBuilder private var small: some View {
        switch metric ?? "" {
        case "income" where snapshot.income != nil:
            DSNumber(value: snapshot.format(snapshot.income ?? 0), unit: "in", size: .large, color: DS.Palette.positive)
        case "expenses" where snapshot.expenses != nil:
            DSNumber(value: snapshot.format(snapshot.expenses ?? 0), unit: "spent", size: .large)
        default:
            if let net = snapshot.net {
                DSNumber(value: signed(net), unit: "net", size: .large, color: net >= 0 ? DS.Palette.positive : DS.Palette.primary)
            }
        }
    }

    private var stats: some View {
        HStack(alignment: .top, spacing: DS.Space.m) {
            if let i = snapshot.income { WidgetStat(value: snapshot.format(i), label: "income", color: DS.Palette.positive) }
            if let e = snapshot.expenses { WidgetStat(value: snapshot.format(e), label: "expenses") }
            if let n = snapshot.net { WidgetStat(value: signed(n), label: "net") }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            stats
            if let y = snapshot.ymca, let l = snapshot.lawnBros, y + l > 0 {
                DSSplitBar(done: y, planned: l, color: accent, doneLabel: "YMCA", plannedLabel: "Lawn Bros", format: { snapshot.format($0) })
            } else {
                if let y = snapshot.ymca { WidgetRowText(title: "YMCA", detail: snapshot.format(y) + " paid this month") }
                if let l = snapshot.lawnBros { WidgetRowText(title: "Lawn Bros", detail: snapshot.format(l) + " from completed jobs") }
            }
            if snapshot.ymca == nil { Text("YMCA pay needs Calendar access").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
            if snapshot.lawnBros == nil { Text("Lawn Bros is signed out").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
        }
    }
}

// MARK: - Previews

extension WidgetPreviewData {
    static let lawnBros = LawnBrosSnapshot(
        leads: [
            .init(id: "a", name: "Dana P.", service: "Leaf cleanup", area: "Bluff Park", phone: "2055550100", hoursWaiting: 52, isQuote: false, draft: "Hey Dana"),
            .init(id: "b", name: "Chris W.", service: "Mowing", area: "Ross Bridge", phone: "", hoursWaiting: 20, isQuote: false, draft: "Hey Chris"),
            .init(id: "c", name: "Website quote", service: "Gutters", area: "Riverchase", phone: "2055550101", hoursWaiting: 3, isQuote: true, draft: "Hi"),
        ],
        leadsWaiting: 29, oldestWaitHours: 52,
        nextJob: .init(id: "j", customer: "Mrs. Allen", service: "Mowing", when: "Tomorrow 9 AM", address: "1420 Paxton Dr", phone: "2055550102"),
        rebookDue: 4, earnedThisMonth: 640)

    static let pay = PaySnapshot(payday: at(60 * 24 * 7), periodLabel: "Dec 16–31", gross: 456.04, earned: 182.4, inProgress: 0, scheduled: 273.64,
                                 shiftCount: 7, hours: 32.5,
                                 nextShift: PayShift(id: "s", title: "Lifeguard", start: at(60 * 20), end: at(60 * 23), jobId: "lg", hours: 3, pay: 41.25),
                                 shiftNow: nil, isNextPeriod: false)

    static let money = MoneySnapshot(ymca: 520, lawnBros: 640, expenses: 412.5, currency: "USD")
}

#Preview("Lawn Bros light") {
    WidgetSizesPreview { LawnBrosWidgetBody(snapshot: WidgetPreviewData.lawnBros, size: $0, accent: DSArea.lawnBros.color) { _ in } }
        .preferredColorScheme(.light)
}

#Preview("Lawn Bros dark") {
    WidgetSizesPreview { LawnBrosWidgetBody(snapshot: WidgetPreviewData.lawnBros, size: $0, accent: DSArea.lawnBros.color) { _ in } }
        .preferredColorScheme(.dark)
}

#Preview("YMCA pay light") {
    WidgetSizesPreview { PayWidgetBody(snapshot: WidgetPreviewData.pay, size: $0, accent: DSArea.money.color) { _ in } }
        .preferredColorScheme(.light)
}

#Preview("YMCA pay dark") {
    WidgetSizesPreview { PayWidgetBody(snapshot: WidgetPreviewData.pay, size: $0, accent: DSArea.money.color) { _ in } }
        .preferredColorScheme(.dark)
}

#Preview("Money light") {
    WidgetSizesPreview { MoneyWidgetBody(snapshot: WidgetPreviewData.money, size: $0, accent: DSArea.money.color) { _ in } }
        .preferredColorScheme(.light)
}

#Preview("Money dark") {
    WidgetSizesPreview { MoneyWidgetBody(snapshot: WidgetPreviewData.money, size: $0, accent: DSArea.money.color) { _ in } }
        .preferredColorScheme(.dark)
}
