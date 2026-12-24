import SwiftUI

/// Compact chat bar floating above the tab bar on Home. Tap to open the full chat.
struct ChatBar: View {
    @Environment(ChatStore.self) private var chat

    var body: some View {
        Button { chat.open() } label: {
            HStack(spacing: DS.Space.s) {
                Image(systemName: "sparkle").fontWeight(DS.symbolWeight)
                Text(chat.draft.isEmpty ? "Ask or tell me anything" : chat.draft)
                    .lineLimit(1)
                Spacer()
                if chat.isSending { ProgressView().controlSize(.small) }
            }
            .font(DS.Typo.body)
            .foregroundStyle(DS.Palette.secondary)
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, DS.Space.m - 2)
            .contentShape(Capsule())
            .dsGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, DS.Space.m)
        .padding(.bottom, DS.Space.s)
        .accessibilityLabel("Open assistant")
    }
}

/// Full chat sheet. Swipe down to dismiss.
struct ChatSheet: View {
    static let starters = ["What should I do now?", "Plan my day", "How did I sleep this week?", "What's overdue?"]

    @Environment(ChatStore.self) private var chat
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var chat = chat
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: DS.Space.m) {
                        if chat.messages.isEmpty {
                            EmptyState(symbol: "sparkle", title: "Your assistant",
                                       message: "Try \"remind me to call mom tomorrow at 6\" or \"how did I sleep this week?\"")
                                .padding(.top, DS.Space.xl)
                        }
                        ForEach(chat.messages) { m in
                            MessageRow(message: m).id(m.id)
                        }
                        if chat.isSending {
                            ProgressView().controlSize(.small).padding(.leading, DS.Space.s).id("pending")
                        }
                    }
                    .padding(DS.Space.m)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: chat.messages.count) { _, _ in
                    withAnimation(DS.Motion.quick) {
                        if chat.isSending { proxy.scrollTo("pending", anchor: .bottom) }
                        else if let last = chat.messages.last?.id { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
                .onAppear { if let last = chat.messages.last?.id { proxy.scrollTo(last, anchor: .bottom) } }
            }
            .safeAreaInset(edge: .bottom) {
              VStack(spacing: DS.Space.s) {
                // One-tap starters while the field is empty (scroll sideways; hidden while typing).
                if chat.draft.isEmpty && !chat.isSending {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DS.Space.s) {
                            ForEach(Self.starters, id: \.self) { s in
                                Button(s) { DS.Haptics.tap(); Task { await chat.send(s) } }
                                    .font(DS.Typo.caption)
                                    .foregroundStyle(DS.Palette.primary)
                                    .padding(.horizontal, DS.Space.m)
                                    .padding(.vertical, DS.Space.s)
                                    .dsGlass(in: Capsule(), interactive: true)
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, DS.Space.m)
                    }
                    .transition(.opacity)
                }
                HStack(alignment: .bottom, spacing: DS.Space.s) {
                    TextField("Message", text: $chat.draft, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($focused)
                        .padding(.leading, DS.Space.m)
                        .padding(.vertical, DS.Space.s + 2)
                    Button {
                        let text = chat.draft
                        chat.draft = ""
                        DS.Haptics.tap()
                        Task { await chat.send(text) }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title)
                            .symbolRenderingMode(.hierarchical)
                    }
                    .disabled(chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chat.isSending)
                    .fixedSize()
                    .layoutPriority(1)   // a long draft can't push the button out of the bar
                    .padding(.trailing, DS.Space.xs)
                    .padding(.bottom, 3)
                    .accessibilityLabel("Send")
                }
                .dsGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(.horizontal, DS.Space.m)
              }
              .padding(.bottom, DS.Space.s)
              .animation(DS.Motion.quick, value: chat.draft.isEmpty)
            }
            .dsScreen()
            .navigationTitle("Assistant")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { focused = chat.messages.isEmpty || !chat.draft.isEmpty }
        }
        .presentationDragIndicator(.visible)
    }
}

private struct MessageRow: View {
    let message: ChatMessage

    var body: some View {
        let isUser = message.role == "user"
        VStack(alignment: isUser ? .trailing : .leading, spacing: DS.Space.xs) {
            Group {
                // Replies can carry bold text and bullet lists; your own lines stay plain.
                if isUser || message.isError { Text(message.content ?? "") } else { MarkdownText(text: message.content ?? "") }
            }
                .font(DS.Typo.body)
                .foregroundStyle(message.isError ? DS.Palette.critical : DS.Palette.primary)
                .padding(.horizontal, isUser ? DS.Space.m : 0)
                .padding(.vertical, isUser ? DS.Space.s + 2 : 0)
                .background(isUser ? DS.Palette.surface : .clear, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
                .textSelection(.enabled)
            if !message.actions.isEmpty {
                Text(message.actions.joined(separator: " · "))
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }
}
