import SwiftUI

/// Top of Today: greeting and date on the left, today's progress ring on the right, one calm line under it.
struct TodayHeaderCard: View {
    let progress: TodayProgress
    let now: Date
    /// Habit streaks or check-in streak, when there's one worth saying ("5 days in a row").
    var streak: String? = nil

    var body: some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(TodayProgress.greeting(now: now)).font(DS.Typo.title)
                Text(TodayProgress.dateLine(now: now)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                Text(progress.line)
                    .font(DS.Typo.caption)
                    .foregroundStyle(progress.total > 0 && progress.open == 0 ? DS.Palette.positive : DS.Palette.secondary)
                    .contentTransition(.numericText())
                if let streak {
                    Label(streak, systemImage: "flame").font(DS.Typo.caption).foregroundStyle(DS.Palette.accent)
                }
            }
            Spacer(minLength: DS.Space.s)
            if progress.total > 0 {
                DSRing(progress: progress.fraction, color: progress.open == 0 ? DS.Palette.positive : DS.Palette.accent, size: 56,
                       accessibilityText: progress.accessibility) {
                    Text("\(progress.done)/\(progress.total)")
                        .font(DS.Typo.micro).monospacedDigit()
                        .minimumScaleFactor(0.6).lineLimit(1)
                        .padding(.horizontal, DS.Space.xs)
                }
            }
        }
        .padding(.vertical, DS.Space.xs)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .animation(DS.Motion.spring, value: progress)
    }
}

/// "Heads up": birthdays in the next 2 days, documents about to expire, shows you said Yes to this week.
/// Hidden when there's nothing; each row opens its screen.
struct TodayHeadsUpSection: View {
    @Environment(LifeStore.self) private var store
    @Environment(AdminStore.self) private var admin
    let now: Date
    private var concerts: ConcertsStore { ConcertsStore.shared }

    var body: some View {
        let rows = HeadsUp.build(birthdays: store.isEnabled(.people) ? admin.birthdays : [],
                                 documents: store.isEnabled(.documents) ? admin.documents : [],
                                 concerts: concerts.concerts, now: now)
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    NavigationLink { destination(row.kind) } label: {
                        ListRow(title: row.title, subtitle: row.detail, symbol: row.symbol,
                                accent: row.urgent ? DS.Palette.accent : DS.Palette.secondary)
                    }
                    .accessibilityLabel("\(row.title), \(row.detail)")
                }
            } header: { SectionHeader(title: "Heads up") }
            .listRowBackground(DS.Palette.surface)
        }
    }

    @ViewBuilder
    private func destination(_ kind: HeadsUp.Kind) -> some View {
        switch kind {
        case .birthday(let id): PersonDetailView(personId: id)
        case .document: DocumentsView()
        case .concert: ConcertsView()
        }
    }
}
