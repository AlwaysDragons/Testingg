import SwiftUI

// Every "New look" component, light and dark. Open the canvas on this file to review the system.
// Sample values only (previews never ship to Home).

struct DSComponentGallery: View {
    private let now = Date()
    private var dayStart: Date { Calendar.current.date(bySettingHour: 6, minute: 0, second: 0, of: now) ?? now }
    private var dayEnd: Date { Calendar.current.date(bySettingHour: 22, minute: 0, second: 0, of: now) ?? now }
    private func at(_ h: Int, _ m: Int = 0) -> Date { Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: now) ?? now }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.group) {
                surfaces
                typeScale
                areas
                controls
                dataVisuals
                states
            }
            .padding(DS.Space.m)
        }
        .dsScreen()
        .dsBottomDock {
            HStack(spacing: DS.Space.s) {
                Image(systemName: "sparkle")
                Text("Ask or tell me anything")
                Spacer()
            }
            .font(DS.Typo.body)
            .foregroundStyle(DS.Palette.secondary)
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, DS.Space.m - 2)
            .dsGlass(in: Capsule())
            .padding(.horizontal, DS.Space.m)
            .padding(.bottom, DS.Space.s)
        }
    }

    // MARK: Sections

    private var surfaces: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            SectionHeader(title: "Surfaces", prominent: true)
            Text("Background").font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary)
                .dsCard(level: .background)
            Text("Card").font(DS.Typo.body)
                .dsCard()
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text("Card").font(DS.Typo.body)
                Text("Raised inside a card").font(DS.Typo.body)
                    .dsCard(level: .raised, padding: DS.Space.sm)
            }
            .dsCard()
        }
    }

    private var typeScale: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            SectionHeader(title: "Type")
            VStack(alignment: .leading, spacing: DS.Space.s) {
                DSNumber(value: "456", unit: "earned", prefix: "$")
                DSNumber(value: 7.4, fractionDigits: 1, unit: "h", size: .large)
                DSNumber(value: "64", unit: "oz", size: .medium, color: DS.Palette.area(.nutrition))
                DSNumber(value: "3", unit: "of 4", size: .small)
                Text("Title").font(DS.Typo.title)
                Text("Headline").font(DS.Typo.headline)
                Text("Body text reads at full contrast.").font(DS.Typo.body)
                Text("Secondary detail line, higher contrast than before").font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary)
                Text("Caption").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
            .dsCard()
        }
    }

    private var areas: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            SectionHeader(title: "Areas")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: DS.Space.s), count: 3), spacing: DS.Space.s) {
                ForEach(DSArea.allCases.filter { $0 != .custom }) { area in
                    HStack(spacing: DS.Space.s) {
                        DSIconBadge(area: area, size: .small)
                        Text(area.title).font(DS.Typo.caption).dsLineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(DS.Space.s)
                    .dsSurface(.card, radius: DS.Radius.control)
                }
            }
            HStack(spacing: DS.Space.s) {
                DSIconBadge(symbol: "leaf", color: DS.Palette.area(.lawnBros), size: .large, filled: true)
                DSIconBadge(symbol: "heart", color: DS.Palette.area(name: "Health", kind: "custom", hex: AreaPalette.neutralHex), size: .large)
                DSIconBadge(symbol: "square.grid.2x2", size: .large)
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            SectionHeader(title: "Buttons and chips")
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                Button("Send a quote") {}.buttonStyle(.dsPrimary(DS.Palette.area(.lawnBros)))
                HStack(spacing: DS.Space.s) {
                    Button("New job") {}.buttonStyle(.dsSecondary(DS.Palette.area(.lawnBros)))
                    Button("Later") {}.buttonStyle(.dsQuiet)
                    Button("Disabled") {}.buttonStyle(.dsSecondary).disabled(true)
                }
                HStack(spacing: DS.Space.s) {
                    DSButton("Sync now", symbol: "arrow.clockwise", kind: .secondary, size: .small, isLoading: true) {}
                    DSButton("+16 oz", kind: .primary, color: DS.Palette.area(.nutrition), size: .small) {}
                }
                HStack(spacing: DS.Space.s) {
                    DSChip("Quoted", color: DS.Palette.area(.lawnBros))
                    DSChip("PR", symbol: "arrow.up.right", color: DS.Palette.good)
                    DSChip("New", style: .outline)
                    DSChip("Live", style: .solid)
                }
                HStack(spacing: DS.Space.s) {
                    DSChip(urgency: .normal)
                    DSChip(urgency: .attention, text: "Due today")
                    DSChip(urgency: .urgent, text: "3 overdue")
                }
                HStack(spacing: DS.Space.m) {
                    DSUrgencyLabel(urgency: .urgent, text: "29 leads waiting")
                    DSDelta(value: 0.11)
                    DSDelta(value: -0.04)
                }
            }
            .dsCard()
        }
    }

    private var dataVisuals: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            SectionHeader(title: "Data")
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(spacing: DS.Space.m) {
                    DSRing(progress: 0.75, color: DS.Palette.area(.gym), size: 56) {
                        DSNumber(value: "3", unit: "/4", size: .small)
                    }
                    DSRing(progress: 0.4, color: DS.Palette.area(.nutrition))
                    ProgressRing(progress: 0.6, accent: DS.Palette.area(.health))
                    Spacer()
                }
                DSProgressBar(progress: 40.0 / 64, color: DS.Palette.area(.nutrition))
                DSSplitBar(done: 212.85, planned: 243.19, color: DS.Palette.area(.money),
                           doneLabel: "Earned", plannedLabel: "Scheduled",
                           format: { $0.formatted(.currency(code: "USD").precision(.fractionLength(0))) })
                DSSparkline(values: [185, 190, 190, 195, 200, 200, 205], color: DS.Palette.area(.gym))
                DSWeekDots(days: DSWeekDots.week(done: [0, 2], today: 3, partial: [1]), color: DS.Palette.area(.gym))
                DSMiniTimeline(segments: [
                    .init(start: at(8), end: at(11), color: DS.Palette.area(.money), title: "Lifeguard"),
                    .init(start: at(15), end: at(18), color: DS.Palette.area(.money), title: "Learn and Play", isTentative: true),
                    .init(start: at(19), end: at(20), color: DS.Palette.area(.calendar), title: "Dinner"),
                ], range: dayStart...dayEnd, now: at(10, 9))
            }
            .dsCard()
        }
    }

    private var states: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            SectionHeader(title: "States")
            DSSkeleton(lines: 3, showsHero: true).dsCard()
            VStack(alignment: .leading, spacing: DS.Space.s) {
                StatView(value: "$456", label: "YMCA pay", secondary: "Paid Dec 31")
            }
            .dsSkeleton(true)
            .dsCard()
            DSEmptyState(symbol: "flame", title: "No habits yet", message: "Pick one small thing to do daily.",
                         color: DS.Palette.area(.habits), actionTitle: "Add first habit") {}
                .dsCard()
            DSEmptyState(symbol: "drop", title: "No water logged today", color: DS.Palette.area(.nutrition),
                         compact: true, actionTitle: "Log 16 oz") {}
                .dsCard()
            HStack {
                DSStaleLabel(updated: now.addingTimeInterval(-2 * 3600))
                Spacer()
                DSStaleLabel(updated: now.addingTimeInterval(-5 * 60))
            }
            .dsCard()
            DSErrorState(title: "Couldn't load Lawn Bros", message: "Check your connection and try again.") {}
                .dsCard()
            DSErrorState(title: "Apple Health sync failed", compact: true) {}
                .dsCard()
        }
    }
}

#Preview("New look · Light") { DSComponentGallery().preferredColorScheme(.light) }
#Preview("New look · Dark") { DSComponentGallery().preferredColorScheme(.dark) }
#Preview("New look · Large text") {
    DSComponentGallery().preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility2)
}
