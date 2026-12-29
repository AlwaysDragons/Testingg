import AVFoundation
import SwiftUI
import UIKit

/// Full-screen voice conversation with the assistant (the waveform button in the chat composer).
/// Talk, pause, hear the reply, talk again. Everything lands in the open chat's history.
struct VoiceModeView: View {
    @Environment(ChatStore.self) private var chat
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var voice: VoiceConversation
    @State private var showSettings = false

    init(chat: ChatStore) {
        _voice = State(initialValue: VoiceConversation(chat: chat))
    }

    var body: some View {
        VStack(spacing: DS.Space.l) {
            header
            Spacer(minLength: DS.Space.m)
            orb
            status
            Spacer(minLength: DS.Space.m)
            bottom
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.bottom, DS.Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.Palette.background.ignoresSafeArea())
        .task { await voice.open() }
        .onDisappear { voice.close() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { voice.close(); dismiss() }
        }
        // Settings plays voice samples: the loop pauses so it doesn't hear them, and picks up after.
        .onChange(of: showSettings) { _, open in
            if open { voice.close() } else { Task { await voice.open() } }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                VoiceSettingsView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
            }
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack {
            Button { voice.close(); dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(DS.Palette.primary)
                    .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close voice mode")
            Spacer()
            Text(chat.title).font(DS.Typo.headline).lineLimit(1)
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.body.weight(DS.symbolWeight))
                    .foregroundStyle(DS.Palette.secondary)
                    .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Voice settings")
        }
    }

    private var orb: some View {
        let level = reduceMotion ? 0 : voice.level
        return Button { DS.Haptics.tap(); voice.tapOrb() } label: {
            ZStack {
                Circle()
                    .fill(DS.Palette.accent.opacity(0.12))
                    .frame(width: 220, height: 220)
                    .scaleEffect(1 + level * 0.3)
                Circle()
                    .fill(DS.Palette.accent.opacity(0.22))
                    .frame(width: 170, height: 170)
                    .scaleEffect(1 + level * 0.18)
                Circle()
                    .fill(DS.Palette.accent)
                    .frame(width: 124, height: 124)
                    .scaleEffect(1 + level * 0.08)
                orbIcon
            }
            .frame(width: 280, height: 280)
            .contentShape(Circle())
            .animation(.easeOut(duration: 0.12), value: level)
        }
        .buttonStyle(.plain)
        .disabled(!orbTappable)
        .accessibilityLabel(orbLabel)
    }

    @ViewBuilder private var orbIcon: some View {
        switch voice.phase {
        case .thinking, .starting:
            ProgressView().tint(.white).controlSize(.large)
        default:
            Image(systemName: orbSymbol)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
        }
    }

    private var orbSymbol: String {
        switch voice.phase {
        case .listening: return "waveform"
        case .speaking: return "speaker.wave.2.fill"
        case .confirming: return "checkmark"
        case .blocked: return "mic.slash.fill"
        default: return "mic.fill"
        }
    }

    private var orbTappable: Bool {
        switch voice.phase {
        case .listening, .speaking, .idle: return true
        default: return false
        }
    }

    private var orbLabel: String {
        switch voice.phase {
        case .listening: return "Listening. Tap when you're done"
        case .speaking: return "Speaking. Tap to interrupt"
        case .idle: return "Tap to talk"
        default: return title
        }
    }

    private var title: String {
        switch voice.phase {
        case .starting: return "Starting"
        case .idle: return "Tap to talk"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .speaking: return "Tap to interrupt"
        case .confirming: return "Confirm the change?"
        case .blocked: return "Voice mode needs the mic"
        }
    }

    private var status: some View {
        VStack(spacing: DS.Space.s) {
            Text(title)
                .font(DS.Typo.title)
                .foregroundStyle(DS.Palette.primary)
                .contentTransition(.opacity)
            if let line = statusLine, !line.isEmpty {
                ScrollView {
                    Text(line)
                        .font(DS.Typo.body)
                        .foregroundStyle(DS.Palette.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                .frame(maxHeight: 140)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .animation(DS.Motion.quick, value: voice.phase)
        .accessibilityElement(children: .combine)
    }

    private var statusLine: String? {
        switch voice.phase {
        case .blocked(let message): return message
        case .listening: return voice.heard.isEmpty ? "Go ahead, I'm listening." : voice.heard
        case .thinking: return voice.heard
        case .speaking, .confirming: return voice.replyText
        case .idle: return voice.note
        case .starting: return nil
        }
    }

    @ViewBuilder private var bottom: some View {
        if case .blocked = voice.phase {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.dsPrimary())
        } else if case .confirming = voice.phase, let message = voice.proposalMessage {
            VStack(spacing: DS.Space.s) {
                ScrollView {
                    VStack(spacing: DS.Space.s) {
                        ForEach(message.proposals) { p in
                            ProposalCard(proposal: p,
                                         onConfirm: { DS.Haptics.tap(); voice.confirm(p) },
                                         onCancel: { DS.Haptics.selection(); voice.cancel(p) },
                                         onUndo: { Task { await chat.undoProposal(message.id, p.id) } })
                        }
                    }
                }
                .frame(maxHeight: 280)
                .scrollBounceBehavior(.basedOnSize)
                Button("Keep talking") { voice.skipProposals() }
                    .buttonStyle(.dsQuiet(size: .small))
                    .accessibilityHint("Leaves the change in the chat to confirm later")
            }
        } else {
            Text(hint)
                .font(DS.Typo.caption)
                .foregroundStyle(DS.Palette.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var hint: String {
        VoiceSettings.speakReplies
            ? "Pause when you're done and I'll answer out loud."
            : "Pause when you're done. Replies show here without sound (Speak replies is off)."
    }
}

/// Settings → Assistant → Voice mode: read replies aloud, and which system voice reads them.
struct VoiceSettingsView: View {
    @AppStorage(VoiceSettings.speakRepliesKey) private var speakReplies = true
    @AppStorage(ChatSpeech.readAloudKey) private var readChatReplies = false
    @AppStorage(VoiceSettings.voiceKey) private var voiceId = ""
    @State private var speaker = VoiceSpeaker()
    @State private var voices: [AVSpeechSynthesisVoice] = []

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $speakReplies) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Speak replies")
                        Text("Voice mode reads each reply aloud, then listens again.")
                            .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                }
                Toggle(isOn: $readChatReplies) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Read replies aloud")
                        Text("In the chat, a message you send by holding the mic gets its reply read out. The speaker under any reply reads it too.")
                            .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                }
            } footer: {
                Text("Open voice mode with the waveform button in the chat. In the chat, press and hold the mic to talk and release to send; slide away to cancel.")
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                voiceRow(id: "", name: "Automatic", detail: "Best voice for your phone's language")
                ForEach(voices, id: \.identifier) { v in
                    voiceRow(id: v.identifier, name: v.name, detail: "\(v.language) · \(VoiceSettings.qualityLabel(v))")
                }
            } header: { Text("Voice") } footer: {
                Text("Tap a voice to hear it. More natural voices can be downloaded in Settings → Accessibility → Spoken Content → Voices.")
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Voice mode")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { voices = VoiceSettings.availableVoices() }
        .onDisappear { speaker.stop() }
    }

    private func voiceRow(id: String, name: String, detail: String) -> some View {
        Button {
            DS.Haptics.selection()
            voiceId = id
            speaker.speak("Hi, this is how I'll sound in voice mode.", voice: VoiceSettings.voice(), onFinish: {})
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).foregroundStyle(DS.Palette.primary)
                    Text(detail).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                Spacer()
                if voiceId == id {
                    Image(systemName: "checkmark").foregroundStyle(DS.Palette.accent).accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(voiceId == id ? .isSelected : [])
    }
}
