import SwiftUI

/// The lead pipeline for one source as five numbers: New, Contacted, Quoted, Won, Lost.
/// Tapping a stage filters the list below to it (website leads); tap it again for open leads.
struct LBPipelineSection: View {
    let summary: LBPipeline.Summary
    let accent: Color
    /// The stage the list is filtered to, if any.
    var selected: LBLeadStage? = nil
    var onSelect: ((LBLeadStage?) -> Void)? = nil

    var body: some View {
        if summary.total > 0 {
            Section {
                HStack(spacing: 0) {
                    ForEach(LBLeadStage.allCases) { s in stageCell(s) }
                }
                .padding(.vertical, DS.Space.xs)
            } footer: {
                if let text = summary.winRateText { Text(text + ". Test leads aren't counted.") }
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    @ViewBuilder private func stageCell(_ s: LBLeadStage) -> some View {
        let n = summary.count(s)
        let on = selected == s
        let cell = VStack(spacing: DS.Space.xs) {
            Text("\(n)")
                .font(DS.Typo.number)
                .foregroundStyle(on ? accent : (n == 0 ? DS.Palette.secondary : DS.Palette.primary))
                .contentTransition(.numericText())
            Text(s.label)
                .font(DS.Typo.micro)
                .foregroundStyle(on ? accent : DS.Palette.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(s.label): \(n)")
        if let onSelect {
            Button {
                DS.Haptics.tap()
                withAnimation(DS.Motion.quick) { onSelect(on ? nil : s) }
            } label: { cell }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
        } else {
            cell
        }
    }
}

/// Contacted or quoted leads that went quiet for two days or more. Tap opens the lead; the text
/// button opens Messages with a follow-up filled in (you press send).
struct LBFollowUpSection: View {
    let items: [LBPipeline.FollowUp]
    var limit = 3
    let open: (LBSheet) -> Void

    var body: some View {
        if !items.isEmpty {
            Section {
                ForEach(items.prefix(limit)) { f in
                    HStack(spacing: DS.Space.s) {
                        Button { open(sheet(f)) } label: {
                            LBWrapRow(title: f.name, subtitle: f.detail, symbol: "arrow.uturn.forward")
                        }
                        .buttonStyle(.plain)
                        LBCallTextButtons(phone: f.phone, text: f.text)
                    }
                }
            } header: {
                SectionHeader(title: items.count > limit ? "Follow up (\(items.count))" : "Follow up")
            } footer: {
                Text("Leads you contacted or quoted with no answer for 2+ days (website leads count from the request). Leads older than 3 weeks are left alone.")
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    private func sheet(_ f: LBPipeline.FollowUp) -> LBSheet {
        switch f.target {
        case .quote(let id): return .quote(id)
        case .nextdoor(let key): return .nextdoor(key)
        }
    }
}

/// Completed jobs still owed (answered "Not yet"), oldest first, with the total. Swipe to mark one
/// paid by cash or Venmo; tap opens the job. Only on this phone, like the "Paid?" answer.
struct LBOwedSection: View {
    let accent: Color
    let open: (LBSheet) -> Void
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        let owed = LBPaidPrompt.shared.owed(lb.jobs)
        if !owed.isEmpty {
            Section {
                ForEach(owed.jobs) { j in
                    Button { open(.job(j.id)) } label: { LBJobRow(job: j, showDay: true) }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .leading) {
                            ForEach(LBPaidLogic.Method.allCases, id: \.self) { m in
                                Button("Paid \(m.rawValue.lowercased())", systemImage: m == .cash ? "banknote" : "iphone") {
                                    withAnimation(DS.Motion.quick) { LBPaidPrompt.shared.markPaid(m, job: j, today: lb.today) }
                                }
                                .tint(m == .cash ? DS.Palette.positive : accent)
                            }
                        }
                }
            } header: {
                SectionHeader(title: "Still owed · " + LawnBrosLogic.money(owed.total))
            } footer: {
                Text("Jobs you marked done and answered Not yet. Swipe right when the money comes in.")
            }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

/// One line on Today when money is owed; opens the Money tab.
struct LBOwedTodayRow: View {
    @Binding var tab: LBTab
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        let owed = LBPaidPrompt.shared.owed(lb.jobs)
        if !owed.isEmpty {
            Section {
                Button { tab = .money } label: {
                    ListRow(title: "Still owed", subtitle: SiriSpeech.count(owed.jobs.count, "unpaid job"), symbol: "dollarsign.circle",
                            accent: DS.Palette.warning) {
                        RowValue(text: LawnBrosLogic.money(owed.total))
                    }
                }
                .buttonStyle(.plain)
            }
            .listRowBackground(DS.Palette.surface)
        }
    }
}
