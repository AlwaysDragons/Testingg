import XCTest
@testable import Forge

/// Errors shown to people are one plain sentence, never a raw server body.
final class PlainErrorTests: XCTestCase {
    func testOfflineAndTimeout() {
        XCTAssertEqual(PlainError.message(URLError(.notConnectedToInternet)), "You're offline. Try again when you're connected.")
        XCTAssertEqual(PlainError.message(URLError(.timedOut)), "That took too long. Try again.")
        XCTAssertEqual(PlainError.message(URLError(.badServerResponse)), "Couldn't reach the server. Try again.")
    }

    func testHTTPBodyIsNeverShown() {
        let body = #"{"code":"PGRST204","message":"Could not find the column"}"#
        let text = PlainError.message(APIError.http(400, body))
        XCTAssertFalse(text.contains("PGRST"))
        XCTAssertFalse(text.contains("{"))
        XCTAssertTrue(text.contains("400"))
    }

    func testStatusCodes() {
        XCTAssertTrue(PlainError.http(401).contains("Sign in"))
        XCTAssertTrue(PlainError.http(503).contains("server"))
        XCTAssertTrue(PlainError.http(429).contains("Wait a minute"))
    }

    func testMissingKeyKeepsItsMessage() {
        XCTAssertEqual(PlainError.message(APIError.missingKey("Hevy")), "Add your Hevy API key in Settings.")
    }

    func testDecodingError() {
        struct X: Decodable { let a: Int }
        do {
            _ = try JSONDecoder().decode(X.self, from: Data("{}".utf8))
            XCTFail("should throw")
        } catch {
            XCTAssertTrue(PlainError.message(error).contains("unexpected reply"))
        }
    }

    func testOtherErrorsPassThrough() {
        struct Readable: LocalizedError { var errorDescription: String? { "Calendar access is off." } }
        XCTAssertEqual(PlainError.message(Readable()), "Calendar access is off.")
    }
}
