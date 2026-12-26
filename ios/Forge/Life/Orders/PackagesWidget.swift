import SwiftUI

// The Home "Packages" widget (gallery only): one hero number (arriving today, else on the way) and the
// nearest package with its status. Tap opens the Orders page.

extension WidgetSources {
    var ordersArea: Area? { OrdersStore.shared.area(store) }
    var ordersLocked: Bool { ordersArea.map { !areaLock.isOpen($0) } ?? false }

    func packagesSummary() -> PackagesSummary {
        PackagesSummary.build(OrdersStore.shared.orders(store), now: now, calendar: cal)
    }

    /// Locked, nothing tracked yet, or nothing on the way.
    func packagesChoice() -> WidgetEmptyChoice {
        if ordersLocked { return .shrink("Locked with Face ID") }
        let s = packagesSummary()
        if s.hasContent { return .content }
        if OrdersStore.shared.orders(store).isEmpty {
            return .shrink(GmailAuth.shared.isConnected ? "No packages tracked yet" : "Tap to add a tracking number")
        }
        return .shrink("No packages on the way")
    }
}

@MainActor
struct PackagesWidgetBody: View {
    let summary: PackagesSummary
    let size: ForgeWidgetSize
    let accent: Color
    var now = Date()

    var body: some View {
        ForgeWidgetShell(kind: .packages, accent: accent, size: size,
                         urgency: hasException ? .attention : .normal, urgencyText: hasException ? "Needs attention" : nil) {
            VStack(alignment: .leading, spacing: size == .small ? DS.Space.xs : DS.Space.s) {
                let hero = summary.hero
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    DSNumber(value: "\(hero.value)", size: .large)
                    Text(hero.label).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                }
                .accessibilityElement(children: .combine)
                if let n = summary.nearest {
                    if size == .large {
                        ForEach(rows) { o in
                            WidgetRowText(title: PackagesSummary.name(o), detail: PackagesSummary.statusLine(o, now: now),
                                          detailColor: o.status == .exception ? DS.Palette.warning : DS.Palette.secondary)
                        }
                    } else {
                        WidgetRowText(title: PackagesSummary.name(n), detail: size == .small ? nil : PackagesSummary.statusLine(n, now: now))
                    }
                }
            }
        }
    }

    private var hasException: Bool { (summary.arrivingToday + summary.inTransit).contains { $0.status == .exception } }

    private var rows: [TrackedOrder] { Array((summary.arrivingToday + summary.inTransit + summary.processing).prefix(4)) }
}
