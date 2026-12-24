import XCTest
@testable import Forge

/// Logic tests for spec items 51-100 (wording, reference lines, matching).
final class PolishTests: XCTestCase {
    // Item 51: "Push" names the split (Push day); effort never says "push".
    func testEffortVerdictAvoidsPushWord() {
        for score in [0, 49, 50, 69, 70, 100] {
            let label = SkipOrPush.verdict(score)?.label ?? ""
            XCTAssertFalse(label.lowercased().contains("push"), "\(score): \(label)")
        }
        XCTAssertEqual(SkipOrPush.verdict(85)?.label, "Go hard today")
        XCTAssertNil(SkipOrPush.verdict(nil))
    }

    // Item 54: the weekly volume reference line is the average of finished weeks with training.
    func testTypicalWeekIgnoresEmptyAndCurrentWeek() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))!
        func week(_ ago: Int, _ kg: Double, _ sessions: Int) -> WeekPoint {
            WeekPoint(weekStart: cal.date(byAdding: .day, value: -7 * ago, to: now)!, tonnageKg: kg, sets: sessions * 10, sessions: sessions)
        }
        let weeks = [week(3, 1000, 2), week(2, 0, 0), week(1, 3000, 3), week(0, 500, 1)]
        XCTAssertEqual(WeeklyVolumeChart.typicalVolumeKg(weeks, now: now, calendar: cal), 2000)
        XCTAssertNil(WeeklyVolumeChart.typicalVolumeKg([week(1, 3000, 3), week(0, 500, 1)], now: now, calendar: cal))
    }

    // Item 81: "Things to remember" keeps memories that name the person, not lookalike words.
    func testPersonMemoryMatching() {
        XCTAssertTrue(PersonMemoriesSection.mentions("Jake's birthday is in May", name: "Jake"))
        XCTAssertTrue(PersonMemoriesSection.mentions("Met jake at work", name: "Jake Smith"))
        XCTAssertTrue(PersonMemoriesSection.mentions("Jake Smith: has two kids", name: "Jake Smith"))
        XCTAssertFalse(PersonMemoriesSection.mentions("Order from Jakes Pizza", name: "Jake"))
        XCTAssertFalse(PersonMemoriesSection.mentions("Also call the bank", name: "Al"))
        XCTAssertTrue(PersonMemoriesSection.mentions("Al likes golf", name: "Al"))
        XCTAssertFalse(PersonMemoriesSection.mentions("anything", name: "  "))
    }

    // Item 63: a log's photo is only a file name in data; path-like names are never removed.
    func testLogPhotoName() {
        let log = LogEntry(id: UUID(), areaId: UUID(), itemId: nil, note: nil,
                           data: JSONValue.emptyObject.setting(LogPhotos.key, .string("a.jpg")), loggedAt: Date())
        XCTAssertEqual(LogPhotos.name(log), "a.jpg")
        XCTAssertNil(LogPhotos.url(for: log))   // no file on this device
        let plain = LogEntry(id: UUID(), areaId: UUID(), itemId: nil, note: "hi", data: .emptyObject, loggedAt: Date())
        XCTAssertNil(LogPhotos.name(plain))
        LogPhotos.remove("../escape.jpg")       // no-op, must not throw or delete outside the folder
    }

    // Item 68: a message sent with a photo is saved as "[Photo] …"; retry and edit use the text only.
    func testPhotoMarkerStripped() {
        XCTAssertEqual(ChatStore.withoutPhotoMarker("[Photo] What is this?"), "What is this?")
        XCTAssertEqual(ChatStore.withoutPhotoMarker("Plan my day"), "Plan my day")
    }
}
