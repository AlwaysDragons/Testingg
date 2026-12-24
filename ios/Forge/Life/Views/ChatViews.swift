import PhotosUI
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
    /// The reply whose Undo is waiting for your confirmation.
    @State private var undoTarget: ChatMessage?
    @State private var undoError: String?
    @State private var photoItem: PhotosPickerItem?

    private var suggestions: [String] {
        let now = Date()
        // The shared overdue rule (a date-only reminder isn't late until its day ends), same number as Home.
        let overdue = store.today.allOverdue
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
                            DSEmptyState(symbol: "sparkle", title: "Your assistant",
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
                                       onMore: { DS.Haptics.tap(); chat.submit("More") },
                                       undoing: chat.undoingId == m.id,
                                       onUndo: { DS.Haptics.tap(); undoError = nil; undoTarget = m },
                                       onConfirm: { pid in
                                           guard chat.canConfirm(m.id, pid) else { return }   // double tap: one run, one haptic
                                           DS.Haptics.tap()
                                           Task { if await chat.confirm(m.id, pid) { DS.Haptics.success() } else { DS.Haptics.warning() } }
                                       },
                                       onCancel: { pid in DS.Haptics.selection(); chat.cancel(m.id, pid) },
                                       onUndoProposal: { pid in
                                           DS.Haptics.tap()
                                           Task { if await chat.undoProposal(m.id, pid) { DS.Haptics.success() } }
                                       })
                                .id(m.id)
                        }
                        if chat.isSending {
                            // A short skeleton reply while the assistant answers.
                            DSSkeleton(lines: 2, showsBadge: false)
                                .frame(maxWidth: 240, alignment: .leading)
                                .accessibilityLabel("Assistant is replying")
                                .id("pending")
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
            // One solid bottom dock: starters, attachment and the input bar. Messages never show through it.
            .dsBottomDock {
              VStack(spacing: DS.Space.s) {
                // One-tap starters while the field is empty (scroll sideways; hidden while typing).
                if chat.draft.isEmpty && !chat.isSending && !dictation.isRecording {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DS.Space.s) {
                            ForEach(suggestions, id: \.self) { s in
                                Button(s) { DS.Haptics.tap(); chat.submit(s) }
                                    .buttonStyle(.dsSecondary(size: .small))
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
                if let data = chat.attachment, let img = UIImage(data: data) {
                    HStack(spacing: DS.Space.s) {
                        Image(uiImage: img).resizable().scaledToFill()
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                            .accessibilityLabel("Attached photo")
                        Text("Photo attached").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        Spacer()
                        Button { chat.attachment = nil; photoItem = nil } label: {
                            Image(systemName: "xmark.circle.fill").font(.title3)
                                .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                                .contentShape(Rectangle())
                        }
                            .foregroundStyle(DS.Palette.secondary)
                            .accessibilityLabel("Remove photo")
                    }
                    .padding(.horizontal, DS.Space.m)
                }
                HStack(alignment: .bottom, spacing: DS.Space.s) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Image(systemName: "photo").font(.title3.weight(DS.symbolWeight))
                            .frame(width: 34, height: 34)
                            .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                            .contentShape(Rectangle())
                    }
                    .foregroundStyle(DS.Palette.secondary)
                    .disabled(chat.isSending)
                    .padding(.leading, DS.Space.xs)
                    .accessibilityLabel("Add photo")
                    TextField("Ask or tell me anything", text: $chat.draft, prompt: Text.dsPrompt("Ask or tell me anything"), axis: .vertical)
                        .lineLimit(1...5)
                        .focused($focused)
                        .padding(.leading, DS.Space.xs)
                        .padding(.vertical, DS.Space.s + 2)
                    inputButton
                        .fixedSize()
                        .layoutPriority(1)   // a long draft can't push the button out of the bar
                        .padding(.trailing, DS.Space.xs)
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
                        Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }
                            .accessibilityLabel("Chat history")
                        Button { DS.Haptics.tap(); chat.newChat(); focused = true } label: { Image(systemName: "square.and.pencil").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }
                            .accessibilityLabel("New chat")
                            .disabled(chat.isSending || chat.messages.isEmpty)
                    }
                }
            }
            .sheet(isPresented: $showHistory) { ChatHistoryView().environment(chat) }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let jpeg = Self.chatJPEG(data) {
                        chat.attachment = jpeg
                        DS.Haptics.tap()
                    }
                }
            }
            .confirmationDialog("Undo this?", isPresented: Binding(get: { undoTarget != nil }, set: { if !$0 { undoTarget = nil } }),
                                titleVisibility: .visible, presenting: undoTarget) { m in
                Button("Undo", role: .destructive) {
                    Task {
                        if await chat.undo(m.id) { DS.Haptics.success() }
                        else { undoError = "Couldn't undo everything. Check your connection and try again." }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { m in
                Text(ResultCards.undoMessage(m))
            }
            .alert("Undo", isPresented: Binding(get: { undoError != nil }, set: { if !$0 { undoError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(undoError ?? "") }
            .onAppear { focused = chat.messages.isEmpty || !chat.draft.isEmpty }
            .onDisappear { dictation.stop() }
        }
        .presentationDragIndicator(.visible)
    }

    /// Scales a photo to at most 1568 px on the long side (what Claude reads at full detail) as a JPEG.
    static func chatJPEG(_ data: Data) -> Data? {
        guard let img = UIImage(data: data) else { return nil }
        let long = max(img.size.width, img.size.height)
        guard long > 0 else { return nil }
        let scale = min(1, 1568 / long)
        let size = CGSize(width: (img.size.width * scale).rounded(), height: (img.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        return scaled.jpegData(compressionQuality: 0.7)
    }

    /// One control at a time: stop while a reply is pending, stop dictation while listening,
    /// the mic while the field is empty, send otherwise.
    @ViewBuilder private var inputButton: some View {
        if chat.isSending {
            Button { DS.Haptics.tap(); chat.stop() } label: {
                Image(systemName: "stop.circle.fill").font(.title).symbolRenderingMode(.hierarchical)
                    .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
            }
            .accessibilityLabel("Stop")
        } else if dictation.isRecording || (chat.draft.isEmpty && chat.attachment == nil) {
            Button {
                Task { await dictation.toggle { chat.draft = $0 } }
            } label: {
                Image(systemName: dictation.isRecording ? "stop.circle" : "mic").font(.title2.weight(DS.symbolWeight))
                    .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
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
                    .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
            }
            .disabled(chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && chat.attachment == nil)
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
    @State private var loaded = false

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
                if !loaded && chat.threads.isEmpty {
                    ForEach(0..<3, id: \.self) { _ in DSSkeleton(lines: 1, showsBadge: false).padding(.vertical, DS.Space.xs) }
                }
                ForEach(shown) { t in
                    Button { open(t.id) } label: {
                        ListRow(title: t.title, subtitle: t.updatedAt.formatted(.relative(presentation: .named))) {
                            if t.id == chat.threadId { DSChip("Open", color: DS.Palette.accent) }
                        }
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
                        ListRow(title: "Earlier chat", subtitle: "Messages from before chat history") {
                            if chat.threadId == nil { DSChip("Open", color: DS.Palette.accent) }
                        }
                    }
                    .buttonStyle(.plain)
                }
                if !query.isEmpty && shown.isEmpty && !showsDefault {
                    DSEmptyState(symbol: "magnifyingglass", title: "No matching chats", actionTitle: "Clear search") { query = "" }
                }
                if let error {
                    DSErrorState(title: error, compact: true)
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
                    Button { chat.newChat(); dismiss() } label: { Image(systemName: "square.and.pencil").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }
                        .accessibilityLabel("New chat")
                        .disabled(chat.isSending)
                }
            }
            .task { await chat.loadThreads(); loaded = true }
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
                TextField("Title", text: $renameText, prompt: Text.dsPrompt("Title"))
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
    var undoing = false
    var onUndo: () -> Void = {}
    var onConfirm: (String) -> Void = { _ in }
    var onCancel: (String) -> Void = { _ in }
    var onUndoProposal: (String) -> Void = { _ in }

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
                .padding(.vertical, isUser ? DS.Space.sm : 0)
                .background(isUser ? DS.Palette.surface : .clear, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
                .overlay {
                    if isUser { RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.Palette.hairline, lineWidth: 1) }
                }
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = ChatText.splitMore(message.content ?? "").body
                    }
                    if isUser { Button("Edit", systemImage: "pencil", action: onEdit) }
                    if canRetry { Button("Retry", systemImage: "arrow.clockwise", action: onRetry) }
                }
            if !isUser && !message.changes.isEmpty {
                ResultCards(message: message, undoing: undoing, onUndo: onUndo)
            }
            if !isUser {
                ForEach(message.proposals) { p in
                    ProposalCard(proposal: p, onConfirm: { onConfirm(p.id) }, onCancel: { onCancel(p.id) }, onUndo: { onUndoProposal(p.id) })
                }
            }
            if !message.actions.isEmpty {
                Text(message.actions.joined(separator: " · "))
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.secondary)
            }
            if message.isError && canRetry {
                Button("Retry", systemImage: "arrow.clockwise", action: onRetry)
                    .buttonStyle(.dsSecondary(size: .small))
            } else if hasMore && showMore {
                // Inline in the conversation, so a plain secondary button (glass is for floating controls only).
                Button("More", action: onMore)
                    .buttonStyle(.dsSecondary(size: .small))
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }
}

/// Small cards under a reply for what it created or changed: one line each (icon, title, when),
/// tappable where the app has a screen for it. One Undo for the whole reply, for the rows it created.
private struct ResultCards: View {
    @Environment(LifeStore.self) private var store
    let message: ChatMessage
    var undoing = false
    var onUndo: () -> Void = {}

    var body: some View {
        DSCard(padding: DS.Space.m) {
            ForEach(Array(message.changes.enumerated()), id: \.offset) { _, card in
                row(card)
            }
            if !message.created.isEmpty && !message.undone {
                Button("Undo", systemImage: "arrow.uturn.backward", action: onUndo)
                    .buttonStyle(.dsQuiet(size: .small))
                    .dsLoading(undoing)
                    .disabled(undoing)
                    .accessibilityHint("Removes what this reply added")
            }
        }
    }

    /// A row this reply created that Undo has since removed.
    private func isUndone(_ card: AgentClient.ChangeCard) -> Bool {
        card.id.map { message.removed.contains($0) } ?? false
    }

    @ViewBuilder private func row(_ card: AgentClient.ChangeCard) -> some View {
        let gone = card.action == "deleted" || isUndone(card)
        let label = HStack(spacing: DS.Space.sm) {
            DSIconBadge(symbol: Self.symbol(card.kind), color: gone ? DS.Palette.secondary : Self.color(card.kind), size: .small)
            ListRow(title: card.title, subtitle: Self.subtitle(card, undone: isUndone(card)), isDone: gone)
        }
        if !gone, let target = destination(card) {
            NavigationLink { target } label: { label }
                .buttonStyle(.plain)
        } else {
            label
        }
    }

    /// Where a card opens: the item, the reminders list, the person, memories. Nil when there's no screen.
    private func destination(_ card: AgentClient.ChangeCard) -> AnyView? {
        switch card.kind {
        case "item":
            guard let id = card.id.flatMap(UUID.init(uuidString:)), let item = store.items.first(where: { $0.id == id }) else { return nil }
            return AnyView(ItemDetailView(item: item))
        case "reminder":
            return card.id == nil ? nil : AnyView(RemindersView())
        case "person":
            guard let id = card.id.flatMap(UUID.init(uuidString:)) else { return nil }
            return AnyView(PersonDetailView(personId: id))
        case "interaction":
            guard let id = card.personId.flatMap(UUID.init(uuidString:)) else { return nil }
            return AnyView(PersonDetailView(personId: id))
        case "memory":
            return AnyView(MemorySettingsView())
        default:
            return nil
        }
    }

    /// Area colour for a card's badge (tasks blue, people purple, health pink); accent otherwise.
    static func color(_ kind: String) -> Color {
        switch kind {
        case "item", "reminder": return DS.Palette.area(.tasks)
        case "person", "interaction": return DS.Palette.area(.people)
        case "metric": return DS.Palette.area(.health)
        default: return DS.Palette.accent
        }
    }

    static func symbol(_ kind: String) -> String {
        switch kind {
        case "item": return "checklist"
        case "reminder": return "bell"
        case "log": return "note.text"
        case "metric": return "chart.line.uptrend.xyaxis"
        case "person": return "person"
        case "interaction": return "person.2"
        case "memory": return "brain"
        case "area": return "square.grid.2x2"
        default: return "circle"
        }
    }

    /// "Added · Tomorrow 6:00 PM", "Done", "Undone".
    static func subtitle(_ card: AgentClient.ChangeCard, undone: Bool) -> String {
        if undone { return "Undone" }
        let verbs = ["created": "Added", "updated": "Updated", "completed": "Done", "logged": "Logged", "recorded": "Recorded",
                     "saved": "Saved", "deleted": "Deleted", "advanced": "Next one set", "corrected": "Corrected",
                     "started": "Started", "ended": "Ended"]
        let verb = verbs[card.action] ?? "Changed"
        return [verb, when(card.at)].compactMap { $0 }.joined(separator: " · ")
    }

    /// Today / Tomorrow / Yesterday / "Dec 28", with the time unless it's a plain date.
    static func when(_ s: String?, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let s, let d = LifeCoding.parse(s) else { return nil }
        let day: String
        if calendar.isDate(d, inSameDayAs: now) { day = "Today" }
        else if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(d, inSameDayAs: t) { day = "Tomorrow" }
        else if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(d, inSameDayAs: y) { day = "Yesterday" }
        else { day = d.formatted(.dateTime.month(.abbreviated).day()) }
        return s.count == 10 ? day : "\(day) \(ReminderDates.clock(d, calendar: calendar))"
    }

    /// The confirmation's text: what Undo removes, and that edits to existing things stay.
    static func undoMessage(_ m: ChatMessage) -> String {
        let ids = Set(m.created.map(\.id))
        var titles: [String] = []
        for c in m.changes where (c.id.map({ ids.contains($0) }) ?? false) && !titles.contains(c.title) { titles.append(c.title) }
        let what = titles.isEmpty ? "what this reply added" : titles.prefix(3).joined(separator: ", ") + (titles.count > 3 ? " and \(titles.count - 3) more" : "")
        let changedOther = m.changes.contains { c in !(c.id.map { ids.contains($0) } ?? false) && c.action != "deleted" }
        return "Removes \(what)." + (changedOther ? " Changes to things you already had stay." : "")
    }
}
