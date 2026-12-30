import SwiftUI
import UIKit

// AI round 5: quiet rows under a reply, in the style of Claude / ChatGPT. One muted line each; detail on tap.

/// An edit that ran without a Confirm tap ("Apply edits without asking"): one line, "Done — Moved "Gym" in your
/// calendar", with Undo. While it runs it says so; if it failed the full card comes back so you can retry or cancel.
struct AutoEditRow: View {
    let proposal: ProposedAction
    var onConfirm: () -> Void = {}
    var onCancel: () -> Void = {}
    var onUndo: () -> Void = {}

    var body: some View {
        switch proposal.state {
        case .failed, .cancelled:
            ProposalCard(proposal: proposal, onConfirm: onConfirm, onCancel: onCancel, onUndo: onUndo)
        case .pending, .running:   // pending only for the moment before it starts
            ChatQuietRow(kind: .running, text: proposal.runningText)
        case .undoing:
            ChatQuietRow(kind: .running, text: "Undoing")
        case .undone:
            ChatQuietRow(kind: .neutral(symbol: "arrow.uturn.backward"), text: "Undone — " + proposal.summary, struck: true)
        case .done(let message):
            ChatQuietRow(kind: .done, text: "Done — " + AutoApply.doneText(proposal),
                         detail: message.contains("Couldn't undo") ? Optional(message) : proposal.detail(),
                         undo: proposal.undo == nil ? nil : onUndo,
                         noUndoNote: proposal.undo == nil ? "Undo isn't available for this one" : nil)
        }
    }
}

/// A reminder the assistant changed (update / complete), with Undo that puts the old values back.
struct ChatEditRow: View {
    let edit: ChatEdit
    var onUndo: () -> Void = {}

    var body: some View {
        switch edit.state {
        case .done:
            ChatQuietRow(kind: .done, text: "Done — " + edit.summary(), undo: onUndo)
        case .undoing:
            ChatQuietRow(kind: .running, text: "Undoing")
        case .undone:
            ChatQuietRow(kind: .neutral(symbol: "arrow.uturn.backward"), text: "Undone — " + edit.summary(), struck: true)
        case .failed:
            ChatQuietRow(kind: .failed, text: "Couldn't undo — " + edit.summary() + ". Try again.", undo: onUndo)
        }
    }
}

/// The shared look: a small status symbol, one line of secondary text, an optional detail and a quiet Undo.
struct ChatQuietRow: View {
    let kind: ProposalStatus.Kind
    let text: String
    var detail: String? = nil
    var struck = false
    var undo: (() -> Void)? = nil
    var noUndoNote: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
            Group {
                switch kind {
                case .running: ProgressView().controlSize(.mini)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.Palette.positive)
                case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(DS.Palette.critical)
                case .neutral(let symbol): Image(systemName: symbol).foregroundStyle(DS.Palette.tertiary)
                }
            }
            .font(DS.Typo.caption.weight(.semibold))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(text)
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.secondary)
                    .strikethrough(struck)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).font(DS.Typo.caption).foregroundStyle(DS.Palette.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: DS.Space.s)
            if let undo {
                Button("Undo", action: undo)
                    .font(DS.Typo.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(DS.Palette.accent)
                    .frame(minHeight: DS.Layout.minTouch)
                    .contentShape(Rectangle())
                    .accessibilityHint("Puts it back the way it was")
            }
        }
        .padding(.vertical, DS.Space.xxs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text + (detail.map { ". " + $0 } ?? "") + (noUndoNote.map { ". " + $0 } ?? ""))
        // The combined row hides its button from VoiceOver; Undo stays one swipe away as an action.
        .accessibilityActions {
            if let undo { Button("Undo", action: undo) }
        }
    }
}

/// What the assistant did while answering, as one muted line ("3 steps") that opens to the list.
struct ChatStepsLine: View {
    let steps: [String]
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button {
                DS.Haptics.selection()
                withAnimation(DS.Motion.quick) { open.toggle() }
            } label: {
                HStack(spacing: DS.Space.xs) {
                    Text(ChatStepsLine.title(steps))
                    Image(systemName: "chevron.right")
                        .font(DS.Typo.micro.weight(.semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .font(DS.Typo.caption)
                .foregroundStyle(DS.Palette.tertiary)
                .frame(minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ChatStepsLine.title(steps))
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityHint(open ? "Hides the steps" : "Shows what the assistant checked")
            if open {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                        Label(s, systemImage: "checkmark")
                            .font(DS.Typo.caption)
                            .foregroundStyle(DS.Palette.tertiary)
                    }
                }
                .padding(.leading, DS.Space.xs)
                .transition(.opacity)
            }
        }
    }

    /// "Checked reminders" for one step, "3 steps" for more.
    static func title(_ steps: [String]) -> String {
        steps.count == 1 ? steps[0] : "\(steps.count) steps"
    }
}

/// Small icons under the latest reply: copy, ask again, read aloud. Long-press on any reply has the same and more.
struct ReplyActions: View {
    let message: ChatMessage
    let text: String
    var canRetry = false
    var onRetry: () -> Void = {}
    @State private var copied = false

    var body: some View {
        HStack(spacing: 0) {
            Button {
                UIPasteboard.general.string = text
                DS.Haptics.selection()
                copied = true
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                icon(copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copied ? "Copied" : "Copy reply")
            if canRetry {
                Button(action: onRetry) { icon("arrow.clockwise") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Ask again")
                    .accessibilityHint("Sends your last message again")
            }
            ChatSpeakButton(message: message)
        }
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(DS.Typo.caption.weight(.semibold))
            .foregroundStyle(DS.Palette.tertiary)
            .contentTransition(.symbolEffect(.replace))
            .frame(minWidth: DS.Layout.minTouch, minHeight: 28, alignment: .leading)
            .contentShape(Rectangle())
    }
}

#Preview("Quiet rows") {
    VStack(alignment: .leading, spacing: DS.Space.m) {
        ChatQuietRow(kind: .done, text: "Done — Moved \u{201C}Gym\u{201D} in your calendar", detail: "Tomorrow, 4 PM – 5 PM", undo: {})
        ChatQuietRow(kind: .running, text: "Applying in Hevy")
        ChatQuietRow(kind: .neutral(symbol: "arrow.uturn.backward"), text: "Undone — Rename your last Hevy workout", struck: true)
        ChatStepsLine(steps: ["Checked reminders", "Checked your calendar", "Moved a reminder"])
    }
    .padding(DS.Space.m)
    .dsScreen()
}
