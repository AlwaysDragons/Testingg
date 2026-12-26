import XCTest
@testable import Forge

final class SettingsSearchTests: XCTestCase {
    func testFindsPagesByTheWordsPeopleUse() {
        XCTAssertEqual(SettingsSearch.matches("dark mode").map(\.id), [.appearance])
        XCTAssertEqual(SettingsSearch.matches("packages").first?.id, .orders)
        XCTAssertEqual(SettingsSearch.matches("Quiet hours").map(\.id), [.reminders])
        XCTAssertTrue(SettingsSearch.matches("").isEmpty)
        XCTAssertTrue(SettingsSearch.matches("zzzz").isEmpty)
    }

    func testTitleMatchesComeFirst() {
        // "voice" is Voice mode's title and only a keyword of Siri.
        XCTAssertEqual(SettingsSearch.matches("voice").map(\.id), [.voice, .siri])
    }

    func testCalendarHiddenWhenOff() {
        XCTAssertEqual(SettingsSearch.matches("calendar").first?.id, .calendar)
        XCTAssertFalse(SettingsSearch.matches("calendar", calendarOn: false).contains { $0.id == .calendar })
    }

    func testEveryDestinationHasOneEntry() {
        XCTAssertEqual(Set(SettingsSearch.entries.map(\.id)), Set(SettingsSearch.Destination.allCases))
        XCTAssertEqual(SettingsSearch.entries.count, SettingsSearch.Destination.allCases.count)
    }
}
