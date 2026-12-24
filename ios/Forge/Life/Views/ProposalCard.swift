import SwiftUI

/// A Hevy or Calendar change the assistant proposed, under its reply. Nothing happens until you tap Confirm;
/// then the card shows how it went, with Undo where that's cheap.
struct ProposalCard: View {
    let proposal: ProposedAction
    var onConfirm: () -> Void = {}
    var onCancel: () -> Void = {}
    var onUndo: () -> Void = {}

    var body: some View {
        DSCard(padding: DS.Space.m) {
            HStack(spacing: DS.Space.sm) {
                DSIconBadge(symbol: proposal.symbol, color: proposal.isFinished ? DS.Palette.secondary : DS.Palette.accent, size: .small)
                ListRow(title: proposal.summary, subtitle: proposal.detail(), isDone: proposal.state == .cancelled || proposal.state == .undone)
            }
            footer
        }
        .animation(DS.Motion.quick, value: proposal.state)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var footer: some View {
        switch proposal.state {
        case .pending, .running:
            HStack(spacing: DS.Space.s) {
                Button("Confirm", action: onConfirm)
                    .buttonStyle(.dsPrimary(size: .small))
                    .dsLoading(proposal.state == .running)
                    .disabled(proposal.state == .running)
                    .accessibilityHint(proposal.kind.isHevy ? "Applies this change in Hevy" : "Applies this change to your calendar")
                Button("Cancel", action: onCancel)
                    .buttonStyle(.dsSecondary(size: .small))
                    .disabled(proposal.state == .running)
            }
        case .failed(let message):
            status(message, color: DS.Palette.critical)
            HStack(spacing: DS.Space.s) {
                Button("Try again", action: onConfirm)
                    .buttonStyle(.dsSecondary(size: .small))
                Button("Cancel", action: onCancel)
                    .buttonStyle(.dsQuiet(size: .small))
            }
        case .done(let message):
            HStack(spacing: DS.Space.s) {
                status(message, color: DS.Palette.positive)
                Spacer(minLength: DS.Space.s)
                if proposal.undo != nil {
                    Button("Undo", systemImage: "arrow.uturn.backward", action: onUndo)
                        .buttonStyle(.dsQuiet(size: .small))
                        .accessibilityHint("Reverses this change")
                }
            }
        case .undoing:
            HStack(spacing: DS.Space.s) {
                status("Undoing", color: DS.Palette.secondary)
                Spacer(minLength: DS.Space.s)
                Button("Undo", systemImage: "arrow.uturn.backward", action: {})
                    .buttonStyle(.dsQuiet(size: .small))
                    .dsLoading(true)
                    .disabled(true)
            }
        case .cancelled:
            status("Cancelled. Nothing was changed.", color: DS.Palette.secondary)
        case .undone:
            status("Undone", color: DS.Palette.secondary)
        }
    }

    private func status(_ text: String, color: Color) -> some View {
        Text(text)
            .font(DS.Typo.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension ProposalCard {
    /// Sample cards for previews: waiting, applied with Undo, failed.
    static var samples: [ProposedAction] {
        let rename = ProposedAction(id: "1", kind: .hevyWorkoutUpdate, summary: "Rename your last Hevy workout to \"Onelife day 31\"",
                                    payload: ["workout_id": .string("last"), "title": .string("Onelife day 31")])
        var done = ProposedAction(id: "2", kind: .calendarUpsert, summary: "Add \"Dentist\" to your calendar",
                                  payload: ["title": .string("Dentist"), "start": .string("2026-12-26T09:00:00-05:00")])
        done.state = .done("Added to your calendar")
        done.undo = .deleteEvent(identifier: "x")
        var failed = ProposedAction(id: "3", kind: .calendarDelete, summary: "Delete \"Standup\" from your calendar", payload: [:])
        failed.state = .failed("Couldn't find that event. It may have been moved or deleted.")
        return [rename, done, failed]
    }
}

#Preview("Proposals") {
    ScrollView {
        VStack(spacing: DS.Space.m) {
            ForEach(ProposalCard.samples) { ProposalCard(proposal: $0) }
        }
        .padding(DS.Space.m)
    }
}
