import Foundation

/// The chat field's text, kept per chat, and the difference between what you typed and what a button
/// put there. "Ask the coach" (Gym, widgets) pre-fills the field; if you close the chat without sending,
/// that pre-fill is dropped so it doesn't turn up later in an unrelated chat. Text you typed yourself is
/// kept for the chat you typed it in and comes back when you open that chat again. Pure value type.
struct ChatDrafts: Equatable, Sendable {
    /// The text in the field now.
    var current = ""
    /// What a button pre-filled (nil once you've typed over it or sent it).
    private(set) var prefilled: String?
    /// Typed, unsent text per chat ("default" = the chat without a thread).
    private(set) var byThread: [String: String] = [:]

    static func key(_ id: UUID?) -> String { id?.uuidString ?? "default" }

    /// The field holds only an unsent pre-fill (nothing you typed).
    var isOnlyPrefill: Bool { prefilled != nil && current == prefilled }

    /// A button pre-fills the field; text you typed stays (unless the chat changes, see `switchThread`).
    mutating func prefill(_ text: String) {
        guard current.isEmpty || isOnlyPrefill else { return }
        current = text
        prefilled = text
    }

    /// Leaving chat `from` for `to`: what you typed is kept for `from`; `to` gets back what you typed there.
    /// `carry`: keep the field as it is instead ("Continue last chat" carries the question over).
    mutating func switchThread(from: UUID?, to: UUID?, carry: Bool = false) {
        let typed = isOnlyPrefill ? "" : current
        byThread[Self.key(from)] = typed.isEmpty ? nil : typed
        if carry { return }
        current = byThread[Self.key(to)] ?? ""
        prefilled = nil
    }

    /// The chat sheet closed: an unsent pre-fill is cleared; typed text stays.
    mutating func close() {
        if isOnlyPrefill { current = "" }
        prefilled = nil
    }

    /// A message was sent from chat `thread`: nothing is waiting there any more.
    mutating func sent(thread: UUID?) {
        byThread[Self.key(thread)] = nil
        prefilled = nil
    }

    mutating func reset() { self = ChatDrafts() }
}
