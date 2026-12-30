import XCTest
@testable import Forge

/// Round 8: the YMCA pay countdown chip and earned bar (pay rules untouched).
final class PayCountdownTests: XCTestCase {
    private let cal = Calendar.current
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testCountdownText() {
        let now = date(2026, 12, 12, 22)
        XCTAssertEqual(PayCountdown.text(to: date(2026, 12, 12, 0), now: now, calendar: cal), "Payday today")
        XCTAssertEqual(PayCountdown.text(to: date(2026, 12, 13, 0), now: now, calendar: cal), "Tomorrow")
        XCTAssertEqual(PayCountdown.text(to: date(2026, 12, 15, 0), now: now, calendar: cal), "In 3 days")
        XCTAssertEqual(PayCountdown.text(to: date(2026, 12, 10, 0), now: now, calendar: cal), "Paid")
        XCTAssertEqual(PayCountdown.days(to: date(2027, 1, 15), now: date(2026, 12, 31, 23), calendar: cal), 15)
    }

    func testEarnedFraction() {
        XCTAssertEqual(PayCountdown.earnedFraction(earned: 100, projected: 400), 0.25)
        XCTAssertEqual(PayCountdown.earnedFraction(earned: 500, projected: 400), 1)
        XCTAssertNil(PayCountdown.earnedFraction(earned: 0, projected: 0))
        XCTAssertNil(PayCountdown.earnedFraction(earned: .nan, projected: 10))
    }
}
