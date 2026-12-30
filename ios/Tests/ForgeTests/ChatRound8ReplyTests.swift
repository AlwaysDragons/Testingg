import XCTest
@testable import Forge

/// Round 8: the reply's `title` (a new chat's name from the assistant). Compiles with the app (AgentClient).
final class ChatRound8ReplyTests: XCTestCase {
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    func testTitleIsReadAndCleaned() throws {
        let json = #"{"reply":"Done.","device_actions":[],"tool_calls":[],"title":"  \"Gym week\" "}"#
        let r = try decoder.decode(AgentClient.Reply.self, from: Data(json.utf8))
        XCTAssertEqual(r.title, "Gym week")
    }

    func testOlderServerOrOddTitleMeansNoTitle() throws {
        let none = try decoder.decode(AgentClient.Reply.self, from: Data(#"{"reply":"Hi","device_actions":[],"tool_calls":[]}"#.utf8))
        XCTAssertNil(none.title)
        let odd = try decoder.decode(AgentClient.Reply.self, from: Data(#"{"reply":"Hi","device_actions":[],"tool_calls":[],"title":42}"#.utf8))
        XCTAssertNil(odd.title)
        XCTAssertEqual(odd.reply, "Hi")
    }
}
