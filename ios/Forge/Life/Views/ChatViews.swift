import PhotosUI
import SafariServices
import SwiftUI
import UIKit

// The assistant chat: the compact bar on Home, the full sheet (transcript + composer), saved chats,
// the cards under a reply and its web sources. Pure rules (timestamps, chips, starters, reveal) live in
// `ChatTimeline`.

/// Compact chat bar floating above the tab bar on Home. Tap to open the full chat.
struct ChatBar: View {
    @Environment(ChatStore.self) private var chat

    var body: some View {
        Button { DS.Haptics.tap(); chat.open() } label: {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: "sparkle")
                    .fontWeight(DS.symbolWeight)
                    .foregroundStyle(DS.Palette.accent)
                    .accessibilityHidden(true)
                Text(chat.isSending ? "Replying" : (chat.draft.isEmpty ? "Ask or tell me anything" : chat.draft))
                    .lineLimit(1)
                    .foregroundStyle(chat.draft.isEmpty || chat.isSending ? DS.Palette.secondary : DS.Palette.primary)
                Spacer(minLength: DS.Space.s)
                if chat.isSending {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(DS.Palette.secondary)
                        .accessibilityHidden(true)
                }
            }
            .font(DS.Typo.body)
            .padding(.horizontal, DS.Space.m)
            .frame(minHeight: DS.Layout.minTouch + DS.Space.xs)
            .contentShape(Capsule())
            .dsGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(PressableCardStyle())
        .padding(.horizontal, DS.Space.m)
        .padding(.bottom, DS.Space.s)
        .accessibilityLabel(chat.isSending ? "Assistant is replying. Open assistant" : "Open assistant")
        .accessibilityValue(chat.draft)
    }
}

/// Screen state of the open chat that the store doesn't need: which reply is being revealed, the Undo
/// waiting for confirmation, failed Undos, focus requests and whether you've scrolled up.
@Observable
@MainActor
final class ChatScreenModel {
    /// The reply that just arrived and is being revealed.
    var revealId: UUID?
    /// The reply whose Undo is waiting for your confirmation.
    var undoTarget: ChatMessage?
    /// Replies whose Undo couldn't remove everything (an inline "Try again" shows under them).
    var undoFailed: Set<UUID> = []
    /// Bumped to put the cursor in the field (Edit on one of your messages).
    var focusRequest = 0
    /// The last message is on screen (auto-scroll follows new messages; otherwise "Jump to latest").
    var nearBottom = true
    /// Voice mode is open (the waveform button in the composer).
    var voiceMode = false

    func runUndo(_ chat: ChatStore, _ id: UUID) {
        undoFailed.remove(id)
        Task {
            if await chat.undo(id) {
                DS.Haptics.success()
            } else {
                DS.Haptics.warning()
                undoFailed.insert(id)
            }
        }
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
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var screen = ChatScreenModel()
    @State private var showHistory = false

    private var hour: Int { Calendar.current.component(.hour, from: Date()) }
    private var hasGym: Bool { store.areas.contains { $0.kind == "gym" } }

    /// Chips after a reply (the same source as before).
    private var suggestions: [String] {
        // The shared overdue rule (a date-only reminder isn't late until its day ends), same number as Home.
        // Round 8: your two newest saved prompts come first (when the assistant sent no follow-ups of its own).
        ChatSavedPrompts.merged(saved: Array(chat.savedPrompts.items.prefix(2)),
                                suggestions: Self.suggestedStarters(overdue: store.today.allOverdue, hasGym: hasGym, hour: hour),
                                max: 4)
    }

    /// Starter prompts for an empty chat, from the areas you have.
    private var starterPrompts: [String] {
        let hasLawnBros = store.areas.contains { DSArea.match(name: $0.name, kind: $0.kind) == .lawnBros }
        let hasPay = store.areas.contains { $0.name.lowercased().contains("ymca") || $0.name.lowercased().contains("pay") }
            || !(UserDefaults.standard.string(forKey: PaySettings.storageKey) ?? "").isEmpty
        let base = ChatTimeline.starterPrompts(hasGym: hasGym, hasLawnBros: hasLawnBros, hasPay: hasPay,
                                               overdue: store.today.allOverdue, hour: hour)
        return ChatTimeline.timelyStarters(base: base, signals: starterSignals)
    }

    /// Packages arriving, a workout due, a shift today: the chips ask about what's happening now.
    private var starterSignals: ChatTimeline.StarterSignals {
        let now = Date()
        let cal = Calendar.current
        let orders = OrdersStore.shared
        let packages = orders.area(store) != nil && !PackagesSummary.build(orders.orders(store), now: now, calendar: cal).arrivingToday.isEmpty
        let trained = model.countedWorkouts.contains { cal.isDateInToday($0.startTime) }
        let trainingDay = model.trainingDays.contains(cal.component(.weekday, from: now))
        let due = hasGym && !trained && trainingDay ? model.nextWorkout?.focus.display : nil
        let pay = PaycheckStore.shared
        let shifts = (pay.next?.shifts ?? []) + (pay.following?.shifts ?? [])
        let shift = shifts.contains { cal.isDate($0.start, inSameDayAs: now) && $0.end > now }
        return ChatTimeline.StarterSignals(packagesToday: packages, workoutDue: due, shiftToday: shift)
    }

    var body: some View {
        NavigationStack {
            Group {
                if chat.messages.isEmpty && !chat.isSending {
                    ScrollView {
                        ChatEmptyState(greeting: ChatTimeline.greeting(hour: hour), starters: starterPrompts,
                                       canResume: chat.resumable != nil)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .transition(.opacity)
                } else {
                    ChatTranscript(messages: chat.messages, isSending: chat.isSending, progress: chat.progress)
                }
            }
            // One solid bottom dock: chips, attachment and the input bar. It's a safe-area inset, so the
            // list ends above it and nothing (cards, Undo) ever sits under the chips or the field.
            .dsBottomDock { ChatComposer(suggestions: suggestions) }
            .dsScreen()
            .navigationTitle(chat.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if chat.threadsAvailable {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button { showHistory = true } label: {
                            Image(systemName: "clock.arrow.circlepath").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                        }
                        .accessibilityLabel("Chat history")
                        Button {
                            DS.Haptics.tap()
                            withAnimation(DS.Motion.quick) { chat.newChat() }
                            screen.focusRequest += 1
                        } label: {
                            Image(systemName: "square.and.pencil").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                        }
                        .accessibilityLabel("New chat")
                        .disabled(chat.isSending || chat.messages.isEmpty)
                    }
                }
            }
            .sheet(isPresented: $showHistory) { ChatHistoryView().environment(chat) }
            .fullScreenCover(isPresented: $screen.voiceMode) { VoiceModeView(chat: chat).environment(chat) }
            .confirmationDialog("Undo this?", isPresented: Binding(get: { screen.undoTarget != nil }, set: { if !$0 { screen.undoTarget = nil } }),
                                titleVisibility: .visible, presenting: screen.undoTarget) { m in
                Button("Undo", role: .destructive) { screen.runUndo(chat, m.id) }
                Button("Cancel", role: .cancel) {}
            } message: { m in
                Text(ResultCards.undoMessage(m))
            }
        }
        .environment(screen)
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
}

// MARK: - Empty state

/// A new chat: a greeting, one calm line and three or four starter prompts from your areas.
private struct ChatEmptyState: View {
    @Environment(ChatStore.self) private var chat
    let greeting: String
    let starters: [String]
    var canResume = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(greeting).font(DS.Typo.title)
                    .accessibilityAddTraits(.isHeader)
                Text("Ask anything, or tell me what to add, change or plan.")
                    .font(DS.Typo.body)
                    .foregroundStyle(DS.Palette.secondary)
            }
            if !chat.savedPrompts.items.isEmpty {
                savedRow
            }
            VStack(spacing: DS.Space.s) {
                ForEach(starters, id: \.self) { s in
                    Button {
                        DS.Haptics.tap()
                        chat.submit(s)
                    } label: {
                        Text(s)
                            .font(DS.Typo.body)
                            .foregroundStyle(DS.Palette.primary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: DS.Layout.minTouch, alignment: .leading)
                            .padding(.horizontal, DS.Space.m)
                            .padding(.vertical, DS.Space.xs)
                            .contentShape(Rectangle())
                            .dsSurface(.card, radius: DS.Radius.control)
                    }
                    .buttonStyle(PressableCardStyle())
                    .accessibilityHint("Sends this message")
                }
            }
            if canResume {
                Button("Continue last chat", systemImage: "arrow.uturn.backward") {
                    DS.Haptics.tap()
                    let c = chat
                    Task { await c.resume() }
                }
                .buttonStyle(.dsQuiet(size: .small))
            }
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.top, DS.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Round 8: prompts you saved (long-press one of your messages → Save prompt), one tap to send.
    private var savedRow: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Label("Saved", systemImage: "bookmark")
                .font(DS.Typo.caption)
                .foregroundStyle(DS.Palette.secondary)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Space.s) {
                    ForEach(chat.savedPrompts.items, id: \.self) { s in
                        Button(s) { DS.Haptics.tap(); chat.submit(s) }
                            .buttonStyle(.dsSecondary(size: .small))
                            .lineLimit(1)
                            .contextMenu {
                                Button("Edit before sending", systemImage: "pencil") { chat.draft = s }
                                Button("Remove from saved", systemImage: "bookmark.slash", role: .destructive) {
                                    DS.Haptics.selection()
                                    withAnimation(DS.Motion.quick) { chat.removeSavedPrompt(s) }
                                }
                            }
                            .accessibilityHint("Sends this message")
                            .accessibilityAction(named: "Remove from saved") { chat.removeSavedPrompt(s) }
                    }
                }
            }
            .scrollClipDisabled()
        }
    }
}

// MARK: - Transcript

/// Scroll bookkeeping that must not re-render the list on every scroll frame (a plain class, not observed).
private final class ChatScrollTracker {
    /// Top of the bottom sentinel in the scroll view's own space (≤ viewport height when it's on screen).
    var bottomY: CGFloat = 0
    var viewport: CGFloat = 0
    /// Slack before "you scrolled up" counts.
    static let slack: CGFloat = 120
    var isNear: Bool { bottomY <= viewport + Self.slack }
}

/// The message list: lazily built rows with stable ids, day and time headers, a calm typing indicator,
/// auto-scroll that follows new messages while you're at the bottom, and "Jump to latest" when you aren't.
/// Takes the messages as input (not the draft), so typing never re-renders it.
struct ChatTranscript: View {
    let messages: [ChatMessage]
    let isSending: Bool
    /// Live steps the assistant reported (empty from a server that doesn't stream).
    var progress: [String] = []
    @Environment(ChatScreenModel.self) private var screen
    @Environment(ChatStore.self) private var chat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tracker = ChatScrollTracker()

    private static let bottomId = "chat.bottom"
    private static let space = NamedCoordinateSpace.named("chat.scroll")

    var body: some View {
        let markers = ChatTimeline.markers(messages.map { (id: $0.id, date: $0.createdAt) })
        let lastId = messages.last?.id
        GeometryReader { outer in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: DS.Space.l) {
                            if chat.hasEarlier && !messages.isEmpty {
                                earlierButton(proxy)
                            }
                            ForEach(messages) { m in
                                VStack(spacing: DS.Space.sm) {
                                    if let marker = markers[m.id] { ChatMarkerView(marker: marker) }
                                    MessageRow(message: m, isLast: m.id == lastId, isSending: isSending)
                                }
                                .id(m.id)
                                .transition(rowTransition)
                            }
                            if isSending {
                                TypingIndicator(hint: ChatProgress.hint(for: messages.last(where: { $0.role == "user" })?.content), steps: progress)
                                    .id("typing")
                                    .transition(.opacity)
                            }
                        }
                        .padding(.horizontal, DS.Space.m)
                        .padding(.top, DS.Space.m)
                        // Room under the last card, so it always scrolls fully clear of the dock.
                        .padding(.bottom, DS.Space.m)
                        // Bottom sentinel: where it sits against the viewport says whether you're at the bottom.
                        GeometryReader { g in
                            let y = g.frame(in: Self.space).minY
                            Color.clear
                                .onAppear { track(y) }
                                .onChange(of: y) { _, value in track(value) }
                        }
                        .frame(height: 1)
                        .id(Self.bottomId)
                    }
                    .animation(DS.Motion.quick, value: messages.count)
                    .animation(DS.Motion.quick, value: isSending)
                }
                .coordinateSpace(Self.space)
                .defaultScrollAnchor(.bottom)
                .scrollDismissesKeyboard(.interactively)
                .overlay(alignment: .bottomTrailing) {
                    if !screen.nearBottom && !messages.isEmpty {
                        Button {
                            DS.Haptics.selection()
                            withAnimation(DS.Motion.spring) { proxy.scrollTo(Self.bottomId, anchor: .bottom) }
                        } label: {
                            Image(systemName: "arrow.down")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(DS.Palette.primary)
                                .frame(width: 40, height: 40)
                                .dsGlass(in: Circle(), interactive: true)
                                .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .padding(DS.Space.m)
                        .transition(.opacity)
                        .accessibilityLabel("Jump to latest")
                    }
                }
                .animation(DS.Motion.quick, value: screen.nearBottom)
                .onAppear { tracker.viewport = outer.size.height }
                // The dock grew (chips appeared, a photo was attached) or the keyboard came up: if you were at
                // the bottom, stay there, so the last card never ends up hidden behind the chips or the field.
                .onChange(of: outer.size.height) { old, new in
                    let wasNear = tracker.bottomY <= old + ChatScrollTracker.slack
                    tracker.viewport = new
                    if wasNear && new < old {
                        withAnimation(DS.Motion.quick) { proxy.scrollTo(Self.bottomId, anchor: .bottom) }
                    }
                    setNear(tracker.isNear || wasNear)
                }
                .onChange(of: lastId) { old, _ in
                    guard let last = messages.last else { return }
                    // A reply that just arrived while you watched is revealed quickly (tap to skip).
                    if isSending && last.role == "assistant" && !last.isError && !reduceMotion {
                        screen.revealId = last.id
                    }
                    // Follow new messages while you're at the bottom, and always after you send.
                    if old == nil {
                        proxy.scrollTo(Self.bottomId, anchor: .bottom)
                    } else if screen.nearBottom || last.role == "user" {
                        withAnimation(DS.Motion.spring) { proxy.scrollTo(Self.bottomId, anchor: .bottom) }
                    }
                }
                .onChange(of: isSending) { _, sending in
                    // You sent: show your line and the typing dots. The reply landed: keep its cards in view.
                    if sending || screen.nearBottom {
                        withAnimation(DS.Motion.spring) { proxy.scrollTo(Self.bottomId, anchor: .bottom) }
                    }
                }
            }
        }
    }

    /// Long chats load the newest messages; this loads the page before them and keeps your place.
    private func earlierButton(_ proxy: ScrollViewProxy) -> some View {
        Button {
            DS.Haptics.selection()
            let keep = messages.first?.id
            Task { @MainActor in
                await chat.loadEarlier()
                if let keep { proxy.scrollTo(keep, anchor: .top) }
            }
        } label: {
            HStack(spacing: DS.Space.s) {
                if chat.loadingEarlier { ProgressView().controlSize(.small) }
                Text(chat.loadingEarlier ? "Loading earlier messages" : "Show earlier messages")
            }
            .font(DS.Typo.caption)
            .foregroundStyle(DS.Palette.secondary)
            .frame(maxWidth: .infinity, minHeight: DS.Layout.minTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(chat.loadingEarlier)
        .accessibilityHint("Loads older messages in this chat")
    }

    private var rowTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: DS.Space.s)), removal: .opacity)
    }

    private func track(_ y: CGFloat) {
        tracker.bottomY = y
        setNear(tracker.isNear)
    }

    private func setNear(_ near: Bool) {
        if screen.nearBottom != near { screen.nearBottom = near }
    }
}

/// "Today 9:41 AM" where a new day starts, "10:05 AM" after a pause.
private struct ChatMarkerView: View {
    let marker: ChatTimeline.Marker

    var body: some View {
        Text(marker.text)
            .font(DS.Typo.caption)
            .foregroundStyle(DS.Palette.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, DS.Space.xs)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Three dots fading in turn while the assistant answers (opacity only; still with Reduce Motion).
/// After a few seconds a calm line says it's still working.
struct TypingIndicator: View {
    /// What it's probably checking ("Checking your calendar"), from your message (`ChatProgress`).
    var hint: String? = nil
    /// What it is actually doing, as the assistant reports it (Life/Chat/ChatLive.swift); wins over the hint.
    var steps: [String] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 20, paused: false)) { context in
                let t = context.date.timeIntervalSince(start)
                let line = ChatProgress.line(hint: hint, steps: steps, seconds: t)
                HStack(spacing: DS.Space.sm) {
                    HStack(spacing: DS.Space.xs + 1) {
                        ForEach(0..<3, id: \.self) { i in
                            Circle()
                                .fill(DS.Palette.secondary)
                                .frame(width: 7, height: 7)
                                .opacity(reduceMotion ? 0.6 : ChatTimeline.typingDotOpacity(time: t, index: i))
                        }
                    }
                    .padding(DS.Space.sm)
                    .background(DS.Palette.raised, in: Capsule())
                    if let line {
                        Text(line)
                            .font(DS.Typo.caption)
                            .foregroundStyle(DS.Palette.secondary)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                            .transition(.opacity)
                            .id(line)
                    }
                }
                .animation(DS.Motion.quick, value: line)
            }
            // Steps already done this turn, as small checked chips (the newest few).
            let done = ChatProgress.doneSteps(steps)
            if !done.isEmpty {
                HStack(spacing: DS.Space.xs) {
                    ForEach(done, id: \.self) { step in
                        Label(step, systemImage: "checkmark")
                            .font(DS.Typo.micro)
                            .foregroundStyle(DS.Palette.tertiary)
                            .lineLimit(1)
                            .padding(.horizontal, DS.Space.sm)
                            .padding(.vertical, DS.Space.xxs)
                            .background(DS.Palette.raised, in: Capsule())
                            .transition(.opacity)
                    }
                }
                .animation(DS.Motion.quick, value: done)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        if let last = steps.last { return "Assistant is replying. \(last)" }
        return hint.map { "Assistant is replying. \($0)" } ?? "Assistant is replying"
    }
}

// MARK: - Rows

/// One message: your lines as compact tinted bubbles on the right, replies as full-width text with
/// their sources and cards, notes and errors as an inline row with Retry. Long-press for the time,
/// Copy, Share, Ask again, Edit.
private struct MessageRow: View {
    let message: ChatMessage
    var isLast = false
    var isSending = false
    @Environment(ChatStore.self) private var chat
    @Environment(ChatScreenModel.self) private var screen

    private var isUser: Bool { message.role == "user" }
    private var text: String { message.content ?? "" }
    private var canRetry: Bool { !isSending && chat.canRetry(message) }

    var body: some View {
        if isUser {
            userBubble
        } else if message.isError {
            ChatNoteRow(message: message, canRetry: canRetry) { DS.Haptics.tap(); chat.retry(message) }
        } else {
            reply
        }
    }

    // Your message.
    private var userBubble: some View {
        let hasPhoto = text.hasPrefix("[Photo] ")
        let shown = ChatStore.withoutPhotoMarker(text)
        let shape = RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
        return HStack {
            Spacer(minLength: DS.Space.xxl)
            VStack(alignment: .trailing, spacing: DS.Space.xs) {
                VStack(alignment: .trailing, spacing: DS.Space.xs) {
                    if hasPhoto {
                        Label("Photo", systemImage: "photo")
                            .font(DS.Typo.caption)
                            .foregroundStyle(DS.Palette.secondary)
                    }
                    Text(shown)
                        .font(DS.Typo.body)
                        .foregroundStyle(DS.Palette.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, DS.Space.m - 2)
                .padding(.vertical, DS.Space.s + 2)
                // A subtle neutral bubble (Claude / ChatGPT style); replies are plain text, so the two read apart at a glance.
                .background(DS.Palette.raised, in: shape)
                .contentShape(.contextMenuPreview, shape)
                .contextMenu { menu(copy: shown) }
                // Never reached the assistant (offline, server error): Retry on the note below sends it again.
                if message.notSent {
                    Label("Not sent", systemImage: "exclamationmark.circle")
                        .font(DS.Typo.caption)
                        .foregroundStyle(DS.Palette.critical)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("You said" + (hasPhoto ? ", with a photo" : "") + ": " + shown + (message.notSent ? ". Not sent" : ""))
        .accessibilityAction(named: "Edit") { edit() }
        .accessibilityAction(named: Text(chat.savedPrompts.contains(shown) ? "Remove from saved" : "Save prompt")) {
            if chat.savedPrompts.contains(shown) { chat.removeSavedPrompt(shown) } else { chat.savePrompt(shown) }
        }
    }

    // The assistant's reply with its sources and cards.
    private var reply: some View {
        let shown = ChatText.splitMore(text).body
        return VStack(alignment: .leading, spacing: DS.Space.sm) {
            // What it checked on the way, as one muted line that opens to the list.
            if !message.steps.isEmpty {
                ChatStepsLine(steps: message.steps)
            }
            RevealingReply(text: shown, animate: screen.revealId == message.id) {
                if screen.revealId == message.id { screen.revealId = nil }
            }
            .contentShape(.contextMenuPreview, Rectangle())
            .contextMenu { menu(copy: shown) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Assistant said: " + ChatText.plain(shown))
            if !message.charts.isEmpty {
                ChatReplyCharts(charts: message.charts)
            }
            if !message.sources.isEmpty {
                ChatSourcesRow(sources: message.sources)
            }
            if !message.links.isEmpty {
                ChatLinksRow(links: message.links)
            }
            if !message.changes.isEmpty {
                ResultCards(message: message, undoing: chat.undoingId == message.id,
                            undoFailed: screen.undoFailed.contains(message.id),
                            onUndo: { DS.Haptics.tap(); screen.undoTarget = message },
                            onRetryUndo: { DS.Haptics.tap(); screen.runUndo(chat, message.id) })
            }
            ForEach(message.edits) { e in
                ChatEditRow(edit: e) {
                    DS.Haptics.tap()
                    Task { if await chat.undoEdit(message.id, e.id) { DS.Haptics.success() } else { DS.Haptics.warning() } }
                }
            }
            ForEach(message.proposals.filter(\.autoApplied)) { p in
                AutoEditRow(proposal: p,
                            onConfirm: {
                                guard chat.canConfirm(message.id, p.id) else { return }
                                DS.Haptics.tap()
                                Task { if await chat.confirm(message.id, p.id) { DS.Haptics.success() } else { DS.Haptics.warning() } }
                            },
                            onCancel: { DS.Haptics.selection(); chat.cancel(message.id, p.id) },
                            onUndo: {
                                DS.Haptics.tap()
                                Task { if await chat.undoProposal(message.id, p.id) { DS.Haptics.success() } }
                            })
            }
            ForEach(message.proposals.filter { !$0.autoApplied }) { p in
                ProposalCard(proposal: p,
                             onConfirm: {
                                 guard chat.canConfirm(message.id, p.id) else { return }   // double tap: one run, one haptic
                                 DS.Haptics.tap()
                                 Task { if await chat.confirm(message.id, p.id) { DS.Haptics.success() } else { DS.Haptics.warning() } }
                             },
                             onCancel: { DS.Haptics.selection(); chat.cancel(message.id, p.id) },
                             onUndo: {
                                 DS.Haptics.tap()
                                 Task { if await chat.undoProposal(message.id, p.id) { DS.Haptics.success() } }
                             })
            }
            if !message.actions.isEmpty {
                Label(message.actions.joined(separator: " · "), systemImage: "checkmark")
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.secondary)
                    .accessibilityLabel("Done: " + message.actions.joined(separator: ", "))
            }
            if isLast && !isSending {
                ReplyActions(message: message, text: shown, canRetry: canRetry) { DS.Haptics.tap(); chat.retry(message) }
            } else {
                ChatSpeakButton(message: message)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func menu(copy: String) -> some View {
        Text(message.createdAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute()))
        Button("Copy", systemImage: "doc.on.doc") {
            UIPasteboard.general.string = copy
            DS.Haptics.selection()
        }
        ShareLink(item: copy) { Label("Share", systemImage: "square.and.arrow.up") }
        if isUser { Button("Edit", systemImage: "pencil") { edit() } }
        // Round 8: keep a message you send often; it shows on every new chat.
        if isUser, ChatSavedPrompts.cleaned(copy) != nil {
            if chat.savedPrompts.contains(copy) {
                Button("Remove from saved", systemImage: "bookmark.slash") { DS.Haptics.selection(); chat.removeSavedPrompt(copy) }
            } else {
                Button("Save prompt", systemImage: "bookmark") { DS.Haptics.success(); chat.savePrompt(copy) }
            }
        }
        if !isUser && canRetry { Button("Ask again", systemImage: "arrow.clockwise") { DS.Haptics.tap(); chat.retry(message) } }
    }

    private func edit() {
        chat.edit(message)
        screen.focusRequest += 1
    }
}

/// An error or a note ("Stopped", "Still working") inline in the conversation, with Retry where it helps.
/// Never an alert; what you typed is already back in the field when the send failed.
private struct ChatNoteRow: View {
    let message: ChatMessage
    var canRetry = false
    var onRetry: () -> Void = {}

    /// "Stopped" and "Still working" are notes, not failures.
    private var isNote: Bool { message.content == ChatStore.stopped || message.content == ChatStore.stillWorking }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
            Image(systemName: isNote ? "clock" : "exclamationmark.circle.fill")
                .font(DS.Typo.caption.weight(.semibold))
                .foregroundStyle(isNote ? DS.Palette.secondary : DS.Palette.critical)
                .accessibilityHidden(true)
            Text(message.content ?? "")
                .font(DS.Typo.caption)
                .foregroundStyle(DS.Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DS.Space.s)
            if canRetry && !isNote {
                Button("Retry", systemImage: "arrow.clockwise", action: onRetry)
                    .buttonStyle(.dsSecondary(size: .small))
                    .accessibilityHint("Sends your message again")
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .padding(.vertical, DS.Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel((isNote ? "Note: " : "Error: ") + (message.content ?? ""))
    }
}

/// A reply, revealed progressively when it just arrived (fast, tap to skip). The full text is laid out
/// underneath (hidden), so the row has its final height from the start and nothing below jumps.
private struct RevealingReply: View {
    let text: String
    var animate = false
    var onFinish: () -> Void = {}
    @State private var fraction: Double = 0
    @State private var finished = false

    var body: some View {
        if animate && !finished {
            ChatText(text: text)
                .hidden()
                .accessibilityHidden(true)
                .overlay(alignment: .topLeading) {
                    ChatText(text: ChatTimeline.revealPrefix(text, fraction: fraction))
                }
                .contentShape(Rectangle())
                .onTapGesture { finish() }
                .task {
                    let duration = ChatTimeline.revealDuration(for: text)
                    guard duration > 0 else { finish(); return }
                    let steps = 14
                    for i in 1...steps {
                        try? await Task.sleep(for: .seconds(duration / Double(steps)))
                        if Task.isCancelled || finished { return }
                        fraction = Double(i) / Double(steps)
                    }
                    finish()
                }
        } else {
            ChatText(text: text)
                .textSelection(.enabled)
        }
    }

    private func finish() {
        guard !finished else { return }
        fraction = 1
        finished = true
        onFinish()
    }
}

// MARK: - Sources

/// Web pages a reply used, as numbered chips (domain over title) in one sideways row. A tap opens the
/// page in an in-app Safari sheet; long-press to copy the link or open it in Safari.
struct ChatSourcesRow: View {
    let sources: [ChatSource]
    @State private var open: SafariLink?
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Space.s) {
                ForEach(Array(sources.enumerated()), id: \.offset) { i, s in
                    Button {
                        DS.Haptics.selection()
                        if let url = s.link { open = SafariLink(url: url) }
                    } label: {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            HStack(spacing: DS.Space.xs) {
                                Text("\(i + 1)")
                                    .font(DS.Typo.micro)
                                    .monospacedDigit()
                                    .foregroundStyle(DS.Palette.secondary)
                                    .frame(minWidth: 16, minHeight: 16)
                                    .background(DS.Palette.raised, in: Circle())
                                Text(s.domain)
                                    .font(DS.Typo.micro)
                                    .foregroundStyle(DS.Palette.secondary)
                                    .lineLimit(1)
                            }
                            Text(s.title)
                                .font(DS.Typo.caption)
                                .foregroundStyle(DS.Palette.primary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: 200, minHeight: DS.Layout.minTouch, alignment: .leading)
                        .padding(.horizontal, DS.Space.sm)
                        .padding(.vertical, DS.Space.xs)
                        .contentShape(Rectangle())
                        .dsSurface(.card, radius: DS.Radius.control)
                    }
                    .buttonStyle(PressableCardStyle())
                    .contextMenu {
                        Button("Copy link", systemImage: "link") { UIPasteboard.general.string = s.url }
                        if let url = s.link {
                            Button("Open in Safari", systemImage: "safari") { openURL(url) }
                        }
                    }
                    .accessibilityLabel("Source \(i + 1): \(s.title), \(s.domain)")
                    .accessibilityHint("Opens the page")
                }
            }
        }
        .scrollClipDisabled()
        .sheet(item: $open) { link in
            SafariView(url: link.url).ignoresSafeArea()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sources")
    }
}

/// A page to show in the Safari sheet.
struct SafariLink: Identifiable, Hashable {
    let url: URL
    var id: String { url.absoluteString }
}

/// `SFSafariViewController` for SwiftUI: reader-friendly, with the app's accent.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let vc = SFSafariViewController(url: url)
        vc.preferredControlTintColor = UIColor(DS.Palette.accent)
        vc.dismissButtonStyle = .close
        return vc
    }

    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

// MARK: - Composer

/// The bottom dock: suggestion chips after a reply, the attached photo, and the input bar with a field
/// that grows to six lines and one button that is the mic, Send (once there's text) or Stop.
/// Owns the draft's rendering, so typing re-renders only this view.
private struct ChatComposer: View {
    let suggestions: [String]
    @Environment(ChatStore.self) private var chat
    @Environment(ChatScreenModel.self) private var screen
    @FocusState private var focused: Bool
    @State private var dictation = Dictation()
    @State private var photoItem: PhotosPickerItem?
    /// Hold-to-talk on the mic: the press began (a tap if it ends before the hold delay), recording, and
    /// whether you've slid far enough to cancel.
    @State private var pressStart: Date?
    @State private var holdTask: Task<Void, Never>?
    @State private var holding = false
    @State private var holdCancels = false

    private enum Mode: Equatable { case stop, holding, dictating, mic, send }

    private var canSend: Bool {
        !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chat.attachment != nil
    }

    private var mode: Mode {
        if chat.isSending { return .stop }
        if holding { return .holding }
        if dictation.isRecording { return .dictating }
        return canSend ? .send : .mic
    }

    private var chips: [String] {
        let last = chat.messages.last
        let show = ChatTimeline.showsSuggestions(
            hasMessages: !chat.messages.isEmpty,
            lastIsReply: last?.role == "assistant",
            lastIsError: last?.isError ?? false,
            hasPendingProposal: last?.proposals.contains { $0.state == .pending } ?? false,
            isSending: chat.isSending, draftIsEmpty: chat.draft.isEmpty, isRecording: dictation.isRecording)
        guard show, let last else { return [] }
        let lastAsked = chat.messages.last(where: { $0.role == "user" })?.content.map(ChatStore.withoutPhotoMarker)
        return ChatTimeline.followUps(base: ChatFollowUps.base(server: last.followUps, fallback: suggestions), replyHasMore: ChatText.splitMore(last.content ?? "").hasMore, lastAsked: lastAsked)
    }

    var body: some View {
        @Bindable var chat = chat
        let chipList = chips
        VStack(spacing: DS.Space.s) {
            if !chipList.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.s) {
                        ForEach(chipList, id: \.self) { s in
                            Button(s) { DS.Haptics.tap(); chat.submit(s) }
                                .buttonStyle(.dsSecondary(size: .small))
                                .accessibilityHint("Sends this message")
                        }
                    }
                    .padding(.horizontal, DS.Space.m)
                }
                .transition(.opacity)
            }
            if holding {
                Label(holdCancels ? "Release to cancel" : "Release to send · slide away to cancel",
                      systemImage: holdCancels ? "xmark.circle" : "waveform")
                    .font(DS.Typo.caption)
                    .foregroundStyle(holdCancels ? DS.Palette.critical : DS.Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Space.l)
                    .transition(.opacity)
            } else if let error = dictation.error {
                Text(error).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Space.l)
            } else if !NetworkStatus.shared.isOnline {
                // Round 8: say it before you send, not after it fails. What you type stays in the field.
                Label("You're offline. The assistant needs a connection.", systemImage: "wifi.slash")
                    .font(DS.Typo.caption)
                    .foregroundStyle(DS.Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Space.l)
                    .transition(.opacity)
            }
            if let counter = ChatLength.counter(chat.draft.count) {
                // Near the 4,000-character limit: how much room is left, red once it's over.
                Text(counter)
                    .font(DS.Typo.caption.monospacedDigit())
                    .foregroundStyle(ChatLength.isOver(chat.draft.count) ? DS.Palette.critical : DS.Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, DS.Space.l)
                    .accessibilityLabel(ChatLength.isOver(chat.draft.count)
                                        ? "Message too long: \(chat.draft.count) of \(ChatStore.maxChars) characters"
                                        : "\(chat.draft.count) of \(ChatStore.maxChars) characters")
            }
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                if let data = chat.attachment, let img = UIImage(data: data) {
                    attachmentChip(img)
                        .transition(.opacity)
                }
                HStack(alignment: .bottom, spacing: DS.Space.xxs) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Image(systemName: "photo")
                            .font(.title3.weight(DS.symbolWeight))
                            .foregroundStyle(DS.Palette.secondary)
                            .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                            .contentShape(Rectangle())
                    }
                    .disabled(chat.isSending)
                    .accessibilityLabel(chat.attachment == nil ? "Add photo" : "Change photo")
                    TextField("Ask or tell me anything", text: $chat.draft, prompt: Text.dsPrompt("Ask or tell me anything"), axis: .vertical)
                        .font(DS.Typo.body)
                        .lineLimit(1...6)
                        .focused($focused)
                        .padding(.vertical, DS.Space.sm)
                        .accessibilityLabel("Message")
                    if mode == .mic {
                        Button { DS.Haptics.tap(); dictation.stop(); ChatSpeech.shared.stop(); screen.voiceMode = true } label: {
                            Image(systemName: "waveform")
                                .font(.title3.weight(DS.symbolWeight))
                                .foregroundStyle(DS.Palette.secondary)
                                .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .accessibilityLabel("Voice mode")
                        .accessibilityHint("Talk with the assistant out loud")
                        .transition(.opacity)
                    }
                    actionButton
                        .fixedSize()
                        .layoutPriority(1)   // a long draft can't push the button out of the bar
                }
            }
            .padding(.horizontal, DS.Space.xs)
            .dsGlass(in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .padding(.horizontal, DS.Space.m)
        }
        .padding(.bottom, DS.Space.s)
        .animation(DS.Motion.quick, value: chipList)
        .animation(DS.Motion.quick, value: chat.attachment != nil)
        .animation(DS.Motion.quick, value: holding)
        .animation(DS.Motion.quick, value: NetworkStatus.shared.isOnline)
        .onChange(of: screen.focusRequest) { _, _ in focused = true }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let jpeg = ChatSheet.chatJPEG(data) {
                    chat.attachment = jpeg
                    DS.Haptics.tap()
                }
            }
        }
        // Prefilled ("Ask about this"): the cursor is ready. An empty chat keeps the starters in view.
        .onAppear { if !chat.draft.isEmpty { focused = true } }
        .onDisappear { holdTask?.cancel(); holding = false; pressStart = nil; dictation.stop(); ChatSpeech.shared.stop() }
    }

    private func attachmentChip(_ img: UIImage) -> some View {
        HStack(spacing: DS.Space.s) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.badge, style: .continuous))
                .accessibilityHidden(true)
            Text("Photo attached").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            Spacer(minLength: DS.Space.s)
            Button {
                DS.Haptics.selection()
                chat.attachment = nil
                photoItem = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(DS.Palette.secondary)
                    .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove photo")
        }
        .padding(.leading, DS.Space.s)
        .padding(.top, DS.Space.xs)
    }

    /// One control that morphs: Stop while a reply is pending, stop dictation while listening, the mic
    /// while the field is empty, Send otherwise. On the mic, a tap dictates into the field; press and
    /// hold records while you hold, release sends, and sliding away cancels.
    private var actionButton: some View {
        let filled = mode == .send || mode == .stop || mode == .holding
        let symbol: String
        let label: String
        switch mode {
        case .stop: symbol = "stop.fill"; label = "Stop"
        case .holding: symbol = holdCancels ? "xmark" : "waveform"; label = "Recording. Release to send"
        case .dictating: symbol = "stop.circle"; label = "Stop dictation"
        case .mic: symbol = "mic"; label = "Dictate"
        case .send: symbol = "arrow.up"; label = "Send"
        }
        let fill = mode == .holding && holdCancels ? DS.Palette.critical : DS.Palette.accent
        // Not a Button: one drag gesture tells a tap from a hold, and the view keeps its identity while
        // the mode changes under your finger.
        return Image(systemName: symbol)
            .font(filled ? .body.weight(.semibold) : .title3.weight(DS.symbolWeight))
            .foregroundStyle(filled ? Color.white : (mode == .dictating ? DS.Palette.accent : DS.Palette.secondary))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 34, height: 34)
            .background(Circle().fill(filled ? fill : Color.clear))
            .scaleEffect(mode == .holding ? 1.25 : 1)
            .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
            .contentShape(Rectangle())
            .gesture(pressGesture)
            .animation(DS.Motion.quick, value: mode)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(label)
            .accessibilityHint(mode == .mic ? "Double tap to dictate. Press and hold to talk, release to send." : "")
            .accessibilityAction { perform() }
    }

    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if pressStart == nil {
                    pressStart = Date()
                    guard mode == .mic else { return }
                    holdTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(HoldToTalk.holdDelay))
                        guard !Task.isCancelled, pressStart != nil, mode == .mic else { return }
                        beginHold()
                    }
                }
                if holding { holdCancels = HoldToTalk.cancels(value.translation) }
            }
            .onEnded { value in
                holdTask?.cancel()
                holdTask = nil
                let pressed = pressStart != nil
                pressStart = nil
                let away = HoldToTalk.cancels(value.translation)
                if holding {
                    endHold(cancel: away)
                } else if pressed && !away {
                    perform()   // a tap
                }
            }
    }

    private func beginHold() {
        ChatSpeech.shared.stop()
        holding = true
        holdCancels = false
        DS.Haptics.tap()
        let c = chat
        Task {
            let ok = await dictation.start { c.draft = $0 }
            if !ok { holding = false; return }
            // Released (or the permission alert took the touch) before the mic was ready.
            if !holding { dictation.cancel(); c.draft = "" }
        }
    }

    private func endHold(cancel: Bool) {
        holding = false
        holdCancels = false
        let c = chat
        guard !cancel, dictation.isRecording else {
            dictation.cancel()
            c.draft = ""
            DS.Haptics.selection()
            return
        }
        let shown = c.draft
        Task {
            let text = await dictation.finish()
            let final = (text.isEmpty ? shown : text).trimmingCharacters(in: .whitespacesAndNewlines)
            c.draft = ""
            guard !final.isEmpty else { return }
            DS.Haptics.tap()
            ChatSpeech.shared.spokenMessage = final   // its reply is read aloud when that setting is on
            c.submit(final)
        }
    }

    private func perform() {
        switch mode {
        case .stop:
            DS.Haptics.tap()
            chat.stop()
        case .holding:
            endHold(cancel: false)
        case .dictating, .mic:
            ChatSpeech.shared.stop()
            let c = chat
            Task { await dictation.toggle { c.draft = $0 } }
        case .send:
            ChatSpeech.shared.stop()
            dictation.stop()
            let text = chat.draft
            chat.draft = ""
            DS.Haptics.tap()
            chat.submit(text)
        }
    }
}

// MARK: - History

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
              if !loaded && chat.threads.isEmpty {
                Section {
                    ForEach(0..<3, id: \.self) { _ in DSSkeleton(lines: 1, showsBadge: false).padding(.vertical, DS.Space.xs) }
                }
                .listRowBackground(DS.Palette.surface)
              }
              // Round 8: Today, Yesterday, Previous 7 days, then by month.
              ForEach(ChatHistoryGroups.group(shown), id: \.title) { g in
                Section {
                    ForEach(g.threads) { t in threadRow(t) }
                } header: {
                    Text(g.title)
                }
                .listRowBackground(DS.Palette.surface)
              }
              Section {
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

    private func threadRow(_ t: ChatThread) -> some View {
        Button { open(t.id) } label: {
            ListRow(title: t.title, subtitle: t.updatedAt.formatted(.relative(presentation: .named))) {
                if t.id == chat.threadId { DSChip("Open", color: DS.Palette.accent) }
            }
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = t }
        }
        .swipeActions(edge: .leading) {
            Button("Rename", systemImage: "pencil") { renameText = t.title; renaming = t }
        }
        .contextMenu {
            Button("Rename", systemImage: "pencil") { renameText = t.title; renaming = t }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = t }
        }
    }

    private func open(_ id: UUID?) {
        DS.Haptics.tap()
        Task { await chat.select(id) }
        dismiss()
    }
}

// MARK: - Result cards

/// One card under a reply for what it created or changed: a row each (icon, title, when, a checkmark),
/// tappable where the app has a screen for it, then one status line: Undo, Undoing, Undone, or a failed
/// Undo with Try again.
struct ResultCards: View {
    @Environment(LifeStore.self) private var store
    let message: ChatMessage
    var undoing = false
    var undoFailed = false
    var onUndo: () -> Void = {}
    var onRetryUndo: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            ForEach(Array(message.changes.enumerated()), id: \.offset) { _, card in
                row(card)
            }
            footer
        }
        .dsCard(padding: DS.Space.m)
        .animation(DS.Motion.quick, value: undoing)
        .animation(DS.Motion.quick, value: message.undone)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var footer: some View {
        if undoing {
            ProposalStatus(kind: .running, text: "Undoing")
        } else if undoFailed && !message.created.isEmpty {
            ProposalStatus(kind: .failed, text: "Couldn't undo everything. Check your connection.")
            Button("Try again", systemImage: "arrow.clockwise", action: onRetryUndo)
                .buttonStyle(.dsSecondary(size: .small))
        } else if message.undone {
            ProposalStatus(kind: .neutral(symbol: "arrow.uturn.backward"), text: "Undone")
        } else if !message.created.isEmpty {
            Button("Undo", systemImage: "arrow.uturn.backward", action: onUndo)
                .buttonStyle(.dsQuiet(size: .small))
                .accessibilityHint("Removes what this reply added")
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
            ListRow(title: card.title, subtitle: Self.subtitle(card, undone: isUndone(card)), isDone: gone) {
                if !gone {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(DS.Palette.positive)
                        .accessibilityHidden(true)
                }
            }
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

// MARK: - Previews

extension ChatMessage {
    /// A short sample conversation for previews: a day header, a reply with markdown and sources, a result
    /// card, a proposal and an error. Sample text only; no real data.
    @MainActor static var previewSamples: [ChatMessage] {
        let now = Date()
        let rid = UUID().uuidString
        var reply = ChatMessage(id: UUID(), role: "assistant",
                                content: "Added it. Here's what's left today:\n- **Mow** the front lawn\n- Ask the YMCA desk about a `shift swap`",
                                createdAt: now.addingTimeInterval(-3500))
        reply.changes = [AgentClient.ChangeCard(kind: "reminder", action: "created", id: rid, title: "Call mom", at: nil)]
        reply.created = [AgentClient.CreatedRow(table: "reminders", id: rid)]
        var sourced = ChatMessage(id: UUID(), role: "assistant",
                                  content: "Cut cool-season grass a little higher in summer, and keep the blade sharp.",
                                  createdAt: now.addingTimeInterval(-200))
        sourced.sources = [ChatSource(title: "Mowing your lawn", url: "https://www.example.com/mowing"),
                           ChatSource(title: "Lawn care basics", url: "https://example.org/lawn")]
        var proposal = ChatMessage(id: UUID(), role: "assistant", content: "I can rename it in Hevy. Confirm below.",
                                   createdAt: now.addingTimeInterval(-60))
        proposal.proposals = [ProposalCard.samples[0]]
        return [
            ChatMessage(id: UUID(), role: "user", content: "Remind me to call mom tomorrow", createdAt: now.addingTimeInterval(-3600)),
            reply,
            ChatMessage(id: UUID(), role: "user", content: "How high should I mow in summer?", createdAt: now.addingTimeInterval(-220)),
            sourced,
            ChatMessage(id: UUID(), role: "user", content: "Rename my last workout to Push day", createdAt: now.addingTimeInterval(-90)),
            proposal,
            ChatMessage(id: UUID(), role: "assistant", content: "Couldn't reach the assistant. Check your connection and tap Retry.",
                        createdAt: now, isError: true),
        ]
    }
}

#Preview("Transcript light") {
    NavigationStack {
        ChatTranscript(messages: ChatMessage.previewSamples, isSending: true)
            .dsScreen()
    }
    .environment(ChatStore())
    .environment(LifeStore())
    .environment(ChatScreenModel())
    .preferredColorScheme(.light)
}

#Preview("Transcript dark") {
    NavigationStack {
        ChatTranscript(messages: ChatMessage.previewSamples, isSending: false)
            .dsScreen()
    }
    .environment(ChatStore())
    .environment(LifeStore())
    .environment(ChatScreenModel())
    .preferredColorScheme(.dark)
}

#Preview("Empty chat light") {
    ChatSheet()
        .environment(AppModel())
        .environment(ChatStore())
        .environment(LifeStore())
        .preferredColorScheme(.light)
}

#Preview("Empty chat dark") {
    ChatSheet()
        .environment(AppModel())
        .environment(ChatStore())
        .environment(LifeStore())
        .preferredColorScheme(.dark)
}

#Preview("Chat bar") {
    VStack {
        Spacer()
        ChatBar()
    }
    .dsScreen()
    .environment(ChatStore())
}
