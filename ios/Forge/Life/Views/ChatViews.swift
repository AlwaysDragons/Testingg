import SwiftUI
import UIKit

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

/// Full chat sheet. Close (or swipe down) to dismiss.
struct ChatSheet: View {
    /// Fallback starters when there's nothing specific about today.
    static let starters = ["What should I do now?", "Plan my day", "How did I sleep this week?", "What's overdue?"]

    /// Starters for this moment: the morning plan, clearing what's overdue, the gym week, the evening.
    /// Built from what the app already shows (Home's reminders, a gym area); nothing is guessed.
    static func suggestedStarters(overdue: Int, hasGym: Bool, hour: Int) -> [String] {
        var out: [String] = []
        if hour < 12 { out.append("Plan my day") }
        if overdue > 0 { out.append("Clear my overdue") }
        if hasGym { out.append("How was my week at the gym?") }
        out.append(hour >= 18 ? "How did today go?" : "What should I do now?")
        if hour >= 12 && hour < 18 { out.append("Plan the rest of my day") }
        return Array(out.prefix(4))
    }

    @Environment(ChatStore.self) private var chat
    @Environment(LifeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var dictation = Dictation()
    @State private var showHistory = false

    private var suggestions: [String] {
        let now = Date()
        let overdue = store.reminders.filter { !$0.isDone && $0.syncStatus != "pending_delete" && ($0.remindAt ?? .distantFuture) < now }.count
        return Self.suggestedStarters(overdue: overdue, hasGym: store.areas.contains { $0.kind == "gym" },
                             hour: Calendar.current.component(.hour, from: now))
    }

    /// "Continue last chat", after opening with context (Search, an area) set the old chat aside.
    private var resumeAction: (() -> Void)? {
        guard chat.resumable != nil else { return nil }
        let c = chat
        return { _ = Task { await c.resume() } }
    }

    var body: some View {
        @Bindable var chat = chat
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: DS.Space.m) {
                        if chat.messages.isEmpty {
                            EmptyState(symbol: "sparkle", title: "Your assistant",
                                       message: "Try \"remind me to call mom tomorrow at 6\" or \"how did I sleep this week?\"",
                                       actionTitle: chat.resumable != nil ? "Continue last chat" : nil,
                                       action: resumeAction)
                                .padding(.top, DS.Space.xl)
                        }
                        ForEach(chat.messages) { m in
                            MessageRow(message: m,
                                       showMore: m.id == chat.messages.last?.id && !chat.isSending,
                                       canRetry: !chat.isSending && chat.canRetry(m),
                                       onRetry: { DS.Haptics.tap(); chat.retry(m) },
                                       onEdit: { chat.edit(m); focused = true },
                                       onMore: { DS.Haptics.tap(); chat.submit("More") })
                                .id(m.id)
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
                if chat.draft.isEmpty && !chat.isSending && !dictation.isRecording {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DS.Space.s) {
                            ForEach(suggestions, id: \.self) { s in
                                Button(s) { DS.Haptics.tap(); chat.submit(s) }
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
                if let error = dictation.error {
                    Text(error).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        .padding(.horizontal, DS.Space.m)
                }
                HStack(alignment: .bottom, spacing: DS.Space.s) {
                    TextField("Ask or tell me anything", text: $chat.draft, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($focused)
                        .padding(.leading, DS.Space.m)
                        .padding(.vertical, DS.Space.s + 2)
                    inputButton
                        .fixedSize()
                        .layoutPriority(1)   // a long draft can't push the button out of the bar
                        .padding(.trailing, DS.Space.xs)
                        .padding(.bottom, 3)
                }
                .dsGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(.horizontal, DS.Space.m)
              }
              .padding(.bottom, DS.Space.s)
              .animation(DS.Motion.quick, value: chat.draft.isEmpty)
            }
            .dsScreen()
            .navigationTitle(chat.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if chat.threadsAvailable {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                            .accessibilityLabel("Chat history")
                        Button { DS.Haptics.tap(); chat.newChat(); focused = true } label: { Image(systemName: "square.and.pencil") }
                            .accessibilityLabel("New chat")
                            .disabled(chat.isSending || chat.messages.isEmpty)
                    }
                }
            }
            .sheet(isPresented: $showHistory) { ChatHistoryView().environment(chat) }
            .onAppear { focused = chat.messages.isEmpty || !chat.draft.isEmpty }
            .onDisappear { dictation.stop() }
        }
        .presentationDragIndicator(.visible)
    }

    /// One control at a time: stop while a reply is pending, stop dictation while listening,
    /// the mic while the field is empty, send otherwise.
    @ViewBuilder private var inputButton: some View {
        if chat.isSending {
            Button { DS.Haptics.tap(); chat.stop() } label: {
                Image(systemName: "stop.circle.fill").font(.title).symbolRenderingMode(.hierarchical)
            }
            .accessibilityLabel("Stop")
        } else if dictation.isRecording || chat.draft.isEmpty {
            Button {
                Task { await dictation.toggle { chat.draft = $0 } }
            } label: {
                Image(systemName: dictation.isRecording ? "stop.circle" : "mic").font(.title2.weight(DS.symbolWeight))
                    .frame(width: 34, height: 34)
            }
            .foregroundStyle(dictation.isRecording ? DS.Palette.accent : DS.Palette.secondary)
            .accessibilityLabel(dictation.isRecording ? "Stop dictation" : "Dictate")
        } else {
            Button {
                dictation.stop()
                let text = chat.draft
                chat.draft = ""
                DS.Haptics.tap()
                chat.submit(text)
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title)
                    .symbolRenderingMode(.hierarchical)
            }
            .disabled(chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Send")
        }
    }
}

/// Saved chats: tap to open, search titles and messages, swipe to rename or delete.
struct ChatHistoryView: View {
    @Environment(ChatStore.self) private var chat
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var matches: Set<UUID?>?
    @State private var renaming: ChatThread?
    @State private var renameText = ""
    @State private var deleting: ChatThread?
    @State private var error: String?

    private var shown: [ChatThread] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return chat.threads }
        return chat.threads.filter { $0.title.localizedCaseInsensitiveContains(query) || (matches?.contains($0.id) ?? false) }
    }
    private var showsDefault: Bool {
        query.trimmingCharacters(in: .whitespaces).isEmpty || (matches?.contains(nil) ?? false)
    }

    var body: some View {
        NavigationStack {
            List {
              Section {
                ForEach(shown) { t in
                    Button { open(t.id) } label: {
                        ListRow(title: t.title, subtitle: t.updatedAt.formatted(.relative(presentation: .named)),
                                symbol: t.id == chat.threadId ? "checkmark" : nil, accent: DS.Palette.accent)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button("Delete", role: .destructive) { deleting = t }
                    }
                    .swipeActions(edge: .leading) {
                        Button("Rename") { renameText = t.title; renaming = t }
                    }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") { renameText = t.title; renaming = t }
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = t }
                    }
                }
                if showsDefault {
                    // Messages from before chat history existed (and any sent without a chat).
                    Button { open(nil) } label: {
                        ListRow(title: "Earlier chat", subtitle: "Messages from before chat history",
                                symbol: chat.threadId == nil ? "checkmark" : nil, accent: DS.Palette.accent)
                    }
                    .buttonStyle(.plain)
                }
                if !query.isEmpty && shown.isEmpty && !showsDefault {
                    EmptyState(symbol: "magnifyingglass", title: "No matching chats")
                }
                if let error {
                    Text(error).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical)
                }
              }
              .listRowBackground(DS.Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Chats")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search chats")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { chat.newChat(); dismiss() } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel("New chat")
                        .disabled(chat.isSending)
                }
            }
            .task { await chat.loadThreads() }
            .refreshable { await chat.loadThreads() }
            .task(id: query) {
                // Search message text too, after a short pause in typing.
                let q = query
                guard q.trimmingCharacters(in: .whitespaces).count >= 2 else { matches = nil; return }
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                let found = await chat.search(q)
                if q == query { matches = found }
            }
            .alert("Rename chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { t in
                TextField("Title", text: $renameText)
                Button("Save") {
                    Task { if !(await chat.rename(t.id, to: renameText)) { error = "Couldn't rename. Check your connection." } }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete this chat?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { t in
                Button("Delete chat", role: .destructive) {
                    Task {
                        if await chat.delete(t.id) { DS.Haptics.success(); error = nil }
                        else { error = "Couldn't delete. Check your connection." }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Its messages are removed for good. Anything the assistant saved or changed stays.")
            }
        }
    }

    private func open(_ id: UUID?) {
        DS.Haptics.tap()
        Task { await chat.select(id) }
        dismiss()
    }
}

private struct MessageRow: View {
    let message: ChatMessage
    var showMore = false
    var canRetry = false
    var onRetry: () -> Void = {}
    var onEdit: () -> Void = {}
    var onMore: () -> Void = {}

    var body: some View {
        let isUser = message.role == "user"
        let hasMore = !isUser && !message.isError && ChatText.splitMore(message.content ?? "").hasMore
        VStack(alignment: isUser ? .trailing : .leading, spacing: DS.Space.xs) {
            Group {
                // Replies can carry bold text, lists and links; your own lines stay plain.
                if isUser || message.isError { Text(message.content ?? "") } else { ChatText(text: message.content ?? "") }
            }
                .font(DS.Typo.body)
                .foregroundStyle(message.isError ? DS.Palette.critical : DS.Palette.primary)
                .padding(.horizontal, isUser ? DS.Space.m : 0)
                .padding(.vertical, isUser ? DS.Space.s + 2 : 0)
                .background(isUser ? DS.Palette.surface : .clear, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = ChatText.splitMore(message.content ?? "").body
                    }
                    if isUser { Button("Edit", systemImage: "pencil", action: onEdit) }
                    if canRetry { Button("Retry", systemImage: "arrow.clockwise", action: onRetry) }
                }
            if !message.actions.isEmpty {
                Text(message.actions.joined(separator: " · "))
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.secondary)
            }
            if message.isError && canRetry {
                Button("Retry", action: onRetry)
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.accent)
                    .frame(minHeight: 44, alignment: .leading)
            } else if hasMore && showMore {
                Button("More", action: onMore)
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.primary)
                    .padding(.horizontal, DS.Space.m)
                    .padding(.vertical, DS.Space.s)
                    .dsGlass(in: Capsule(), interactive: true)
                    .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }
}
