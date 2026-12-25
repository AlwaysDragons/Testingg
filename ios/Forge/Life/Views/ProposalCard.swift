import SwiftUI

/// A Hevy or Calendar change the assistant proposed, under its reply. Nothing happens until you tap Confirm;
/// then the card shows how it went, with Undo where that's cheap.
///
/// One card, clear states: waiting (Confirm / Cancel), running (spinner), done (checkmark, Undo),
/// failed (reason, Try again), cancelled and undone (struck through, gray).
struct ProposalCard: View {
    let proposal: ProposedAction
    var onConfirm: () -> Void = {}
    var onCancel: () -> Void = {}
    var onUndo: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(alignment: .top, spacing: DS.Space.sm) {
                DSIconBadge(symbol: proposal.symbol, color: proposal.isFinished ? DS.Palette.secondary : DS.Palette.accent, size: .regular)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(proposal.summary)
                        .font(DS.Typo.body)
                        .strikethrough(isStruck)
                        .foregroundStyle(isStruck ? DS.Palette.secondary : DS.Palette.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = proposal.detail() {
                        Text(detail).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            footer
                .transition(.opacity)
        }
        .dsCard(padding: DS.Space.m)
        .animation(DS.Motion.quick, value: proposal.state)
        .accessibilityElement(children: .contain)
    }

    private var isStruck: Bool { proposal.state == .cancelled || proposal.state == .undone }

    @ViewBuilder private var footer: some View {
        switch proposal.state {
        case .pending:
            HStack(spacing: DS.Space.s) {
                Button("Confirm", action: onConfirm)
                    .buttonStyle(.dsPrimary(size: .small))
                    .accessibilityHint(proposal.kind.isGmail ? GmailCardText.confirmHint(proposal.kind) : proposal.kind.isHevy ? "Applies this change in Hevy" : proposal.kind.isLawnBros ? "Applies this change in Lawn Bros" : "Applies this change to your calendar")
                Button("Cancel", action: onCancel)
                    .buttonStyle(.dsQuiet(size: .small))
                    .accessibilityHint("Drops this change")
                Spacer(minLength: 0)
            }
        case .running:
            ProposalStatus(kind: .running, text: proposal.kind.isGmail ? GmailCardText.running(proposal.kind) : proposal.kind.isHevy ? "Applying in Hevy" : proposal.kind.isLawnBros ? "Applying in Lawn Bros" : "Applying to your calendar")
        case .failed(let message):
            ProposalStatus(kind: .failed, text: message)
            HStack(spacing: DS.Space.s) {
                Button("Try again", systemImage: "arrow.clockwise", action: onConfirm)
                    .buttonStyle(.dsSecondary(size: .small))
                Button("Cancel", action: onCancel)
                    .buttonStyle(.dsQuiet(size: .small))
                Spacer(minLength: 0)
            }
        case .done(let message):
            HStack(spacing: DS.Space.s) {
                ProposalStatus(kind: .done, text: message)
                Spacer(minLength: DS.Space.s)
                if proposal.kind == .gmailDraftCreate {
                    Button("Open in Gmail", systemImage: "arrow.up.right") { GmailActions.openDrafts() }
                        .buttonStyle(.dsQuiet(size: .small))
                }
                if proposal.undo != nil {
                    Button("Undo", systemImage: "arrow.uturn.backward", action: onUndo)
                        .buttonStyle(.dsQuiet(size: .small))
                        .accessibilityHint("Reverses this change")
                }
            }
        case .undoing:
            ProposalStatus(kind: .running, text: "Undoing")
        case .cancelled:
            ProposalStatus(kind: .neutral(symbol: "xmark"), text: "Cancelled. Nothing was changed.")
        case .undone:
            ProposalStatus(kind: .neutral(symbol: "arrow.uturn.backward"), text: "Undone")
        }
    }
}

/// One status line for chat cards: a spinner, a checkmark, a warning or a neutral symbol, then short text.
/// Shared by proposal cards and the result cards under a reply so every state reads the same.
struct ProposalStatus: View {
    enum Kind: Equatable {
        case running, done, failed
        case neutral(symbol: String)
    }

    let kind: Kind
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
            Group {
                switch kind {
                case .running:
                    ProgressView().controlSize(.small)
                case .done:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.Palette.positive)
                case .failed:
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(DS.Palette.critical)
                case .neutral(let symbol):
                    Image(systemName: symbol).foregroundStyle(DS.Palette.secondary)
                }
            }
            .font(DS.Typo.caption.weight(.semibold))
            .accessibilityHidden(true)
            Text(text)
                .font(DS.Typo.caption)
                .foregroundStyle(kind == .failed ? DS.Palette.critical : DS.Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: DS.Layout.minTouch * 0.75, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        switch kind {
        case .running: return "In progress. \(text)"
        case .done: return "Done. \(text)"
        case .failed: return "Failed. \(text)"
        case .neutral: return text
        }
    }
}

extension ProposalCard {
    /// Sample cards for previews: waiting, running, applied with Undo, failed, cancelled.
    static var samples: [ProposedAction] {
        let rename = ProposedAction(id: "1", kind: .hevyWorkoutUpdate, summary: "Rename your last Hevy workout to \"Onelife day 31\"",
                                    payload: ["workout_id": .string("last"), "title": .string("Onelife day 31")])
        var running = ProposedAction(id: "4", kind: .hevyRoutineUpsert, summary: "Save a \"Push A\" routine in Hevy", payload: [:])
        running.state = .running
        var done = ProposedAction(id: "2", kind: .calendarUpsert, summary: "Add \"Dentist\" to your calendar",
                                  payload: ["title": .string("Dentist"), "start": .string("2026-12-26T09:00:00-05:00")])
        done.state = .done("Added to your calendar")
        done.undo = .deleteEvent(identifier: "x")
        var failed = ProposedAction(id: "3", kind: .calendarDelete, summary: "Delete \"Standup\" from your calendar", payload: [:])
        failed.state = .failed("Couldn't find that event. It may have been moved or deleted.")
        var cancelled = ProposedAction(id: "5", kind: .calendarDelete, summary: "Delete \"Gym\" from your calendar", payload: [:])
        cancelled.state = .cancelled
        return [rename, running, done, failed, cancelled]
    }
}

#Preview("Proposals light") {
    ScrollView {
        VStack(spacing: DS.Space.m) {
            ForEach(ProposalCard.samples) { ProposalCard(proposal: $0) }
        }
        .padding(DS.Space.m)
    }
    .dsScreen()
    .preferredColorScheme(.light)
}

#Preview("Proposals dark") {
    ScrollView {
        VStack(spacing: DS.Space.m) {
            ForEach(ProposalCard.samples) { ProposalCard(proposal: $0) }
        }
        .padding(DS.Space.m)
    }
    .dsScreen()
    .preferredColorScheme(.dark)
}
