import XCTest
@testable import Forge

/// "Ask the coach" pre-fills don't leak into later chats; typed text stays with its own chat.
final class ChatDraftsTests: XCTestCase {
    func testUnsentPrefillIsClearedOnClose() {
        var d = ChatDrafts()
        d.prefill("How should I progress my bench?")
        XCTAssertEqual(d.current, "How should I progress my bench?")
        d.close()
        XCTAssertEqual(d.current, "")
    }

    func testEditedPrefillIsKeptOnClose() {
        var d = ChatDrafts()
        d.prefill("How should I progress my bench?")
        d.current += " I stalled at 185."
        d.close()
        XCTAssertEqual(d.current, "How should I progress my bench? I stalled at 185.")
    }

    func testTypedTextIsNotReplacedByAPrefill() {
        var d = ChatDrafts()
        d.current = "remind me to call Tello"
        d.prefill("Ask the coach")
        XCTAssertEqual(d.current, "remind me to call Tello")
        d.close()
        XCTAssertEqual(d.current, "remind me to call Tello")
    }

    func testASecondPrefillReplacesTheFirst() {
        var d = ChatDrafts()
        d.prefill("A")
        d.prefill("B")
        XCTAssertEqual(d.current, "B")
    }

    func testTypedTextIsKeptPerThreadAndRestored() {
        var d = ChatDrafts()
        let a = UUID(), b = UUID()
        d.current = "half a question"
        d.switchThread(from: a, to: b)
        XCTAssertEqual(d.current, "", "chat B starts empty")
        d.current = "something for B"
        d.switchThread(from: b, to: a)
        XCTAssertEqual(d.current, "half a question")
        d.switchThread(from: a, to: b)
        XCTAssertEqual(d.current, "something for B")
        d.switchThread(from: b, to: nil)
        XCTAssertEqual(d.current, "", "the default chat has nothing typed")
    }

    func testPrefillIsNotStashedForAThread() {
        var d = ChatDrafts()
        let a = UUID(), b = UUID()
        d.prefill("Ask the coach")
        d.switchThread(from: a, to: b)
        d.switchThread(from: b, to: a)
        XCTAssertEqual(d.current, "")
    }

    func testContinueLastChatCarriesThePrefillAndCloseStillClearsIt() {
        var d = ChatDrafts()
        let context = UUID(), last = UUID()
        d.prefill("About my squat")
        d.switchThread(from: context, to: last, carry: true)
        XCTAssertEqual(d.current, "About my squat")
        d.close()
        XCTAssertEqual(d.current, "")
    }

    func testSentClearsTheThreadsDraft() {
        var d = ChatDrafts()
        let a = UUID(), b = UUID()
        d.current = "typed in A"
        d.switchThread(from: a, to: b)
        d.switchThread(from: b, to: a)
        d.sent(thread: a)
        d.current = ""
        d.switchThread(from: a, to: b)
        d.switchThread(from: b, to: a)
        XCTAssertEqual(d.current, "")
    }
}
