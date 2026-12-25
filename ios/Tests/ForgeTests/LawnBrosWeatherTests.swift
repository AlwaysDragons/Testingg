import XCTest
@testable import Forge

/// Lawn Bros weather check: Open-Meteo parsing, rain windows, rainy / dry days and moving jobs.
final class LawnBrosWeatherTests: XCTestCase {
    private func hour(_ day: String, _ h: Int, _ chance: Int, mm: Double = 0) -> LBWeatherHour {
        LBWeatherHour(day: day, hour: h, rainChance: chance, precipMM: mm, tempF: 60, code: nil)
    }

    private func forecast(_ hours: [LBWeatherHour], days: [LBWeatherDay] = []) -> LBWeatherForecast {
        LBWeatherForecast(hours: hours, days: days, fetchedAt: Date(timeIntervalSince1970: 1_000_000), lat: 33.4, lon: -86.8)
    }

    /// A full day of hours with the given chance, 0...23.
    private func flatDay(_ day: String, _ chance: Int, mm: Double = 0) -> [LBWeatherHour] {
        (0..<24).map { hour(day, $0, chance, mm: mm) }
    }

    private func job(_ id: String, date: String, time: String = "09:00", status: String = "scheduled", duration: Int = 60) -> LBJob {
        var j = LBJob.new(customer: "C \(id)", date: date, time: time, assigned: ["raoul"])
        j.id = id
        j.status = status
        j.duration = duration
        return j
    }

    func testParsesOpenMeteo() throws {
        let json = """
        {"latitude":33.4,"longitude":-86.8,"utc_offset_seconds":-21600,
         "hourly":{"time":["2026-12-25T13:00","2026-12-25T14:00","2026-12-25T15:00"],
                   "precipitation_probability":[20,70,null],"precipitation":[0,1.2,0.4],
                   "temperature_2m":[61.2,59.8,58],"weathercode":[3,61,61]},
         "daily":{"time":["2026-12-25","2026-12-26"],"weathercode":[61,1],
                  "temperature_2m_max":[62.4,55],"temperature_2m_min":[45,40.1],
                  "precipitation_sum":[4.2,0],"precipitation_probability_max":[80,5]}}
        """
        let f = try XCTUnwrap(LBWeatherLogic.parse(Data(json.utf8), lat: 33.4, lon: -86.8))
        XCTAssertEqual(f.hours.count, 3)
        XCTAssertEqual(f.hours[1].day, "2026-12-25")
        XCTAssertEqual(f.hours[1].hour, 14)
        XCTAssertEqual(f.hours[1].rainChance, 70)
        XCTAssertEqual(f.hours[2].rainChance, 0)   // null reads as 0
        XCTAssertEqual(f.hours[1].code, 61)
        XCTAssertEqual(f.days.count, 2)
        XCTAssertEqual(f.days[0].rainChance, 80)
        XCTAssertEqual(f.days[0].highF ?? 0, 62.4, accuracy: 0.01)
        XCTAssertEqual(f.days[1].code, 1)
        XCTAssertNil(LBWeatherLogic.parse(Data("{\"error\":true}".utf8), lat: 0, lon: 0))
        XCTAssertNil(LBWeatherLogic.parse(Data("nope".utf8), lat: 0, lon: 0))
    }

    func testURLHasTheFields() throws {
        let u = try XCTUnwrap(LBWeatherLogic.url(lat: 33.3762, lon: -86.8113)).absoluteString
        XCTAssertTrue(u.hasPrefix("https://api.open-meteo.com/v1/forecast?"))
        XCTAssertTrue(u.contains("latitude=33.376"))
        XCTAssertTrue(u.contains("precipitation_probability"))
        XCTAssertTrue(u.contains("timezone=auto"))
    }

    func testRainWindows() {
        let d = "2026-12-25"
        let hrs = [hour(d, 9, 10), hour(d, 10, 55), hour(d, 11, 60), hour(d, 12, 20), hour(d, 14, 70), hour(d, 15, 80), hour(d, 16, 50), hour(d, 17, 40)]
        let w = LBWeatherLogic.rainWindows(hrs)
        XCTAssertEqual(w, [LBRainWindow(startHour: 10, endHour: 12, peak: 60), LBRainWindow(startHour: 14, endHour: 17, peak: 80)])
        let main = LBWeatherLogic.mainRainWindow(forecast(hrs), day: d)
        XCTAssertEqual(main, LBRainWindow(startHour: 14, endHour: 17, peak: 80))
        XCTAssertEqual(LBWeatherLogic.warningText(main!), "Rain likely 2–5 PM (80%)")
        // Hours outside 7 AM–7 PM don't count.
        XCTAssertNil(LBWeatherLogic.mainRainWindow(forecast([hour(d, 5, 90), hour(d, 20, 90)]), day: d))
        // A gap in the hours splits windows.
        XCTAssertEqual(LBWeatherLogic.rainWindows([hour(d, 9, 60), hour(d, 11, 60)]).count, 2)
    }

    func testRangeText() {
        XCTAssertEqual(LBWeatherLogic.rangeText(LBRainWindow(startHour: 14, endHour: 17, peak: 70)), "2–5 PM")
        XCTAssertEqual(LBWeatherLogic.rangeText(LBRainWindow(startHour: 11, endHour: 14, peak: 70)), "11 AM–2 PM")
        XCTAssertEqual(LBWeatherLogic.rangeText(LBRainWindow(startHour: 8, endHour: 10, peak: 70)), "8–10 AM")
        XCTAssertEqual(LBWeatherLogic.rangeText(LBRainWindow(startHour: 11, endHour: 12, peak: 70)), "11 AM–12 PM")
        XCTAssertEqual(LBWeatherLogic.hourLabel(0), "12 AM")
        XCTAssertEqual(LBWeatherLogic.hourLabel(12), "12 PM")
    }

    func testRainyAndDryDays() {
        let f = forecast(flatDay("2026-12-25", 80, mm: 1) + flatDay("2026-12-26", 40) + flatDay("2026-12-27", 10))
        XCTAssertTrue(LBWeatherLogic.isRainy(f, day: "2026-12-25"))
        XCTAssertFalse(LBWeatherLogic.isDry(f, day: "2026-12-25"))
        XCTAssertFalse(LBWeatherLogic.isRainy(f, day: "2026-12-26"))
        XCTAssertFalse(LBWeatherLogic.isDry(f, day: "2026-12-26"))
        XCTAssertTrue(LBWeatherLogic.isDry(f, day: "2026-12-27"))
        // Unknown day: neither.
        XCTAssertFalse(LBWeatherLogic.isRainy(f, day: "2027-01-10"))
        XCTAssertFalse(LBWeatherLogic.isDry(f, day: "2027-01-10"))
        // Daily-only fallback.
        let daily = forecast([], days: [LBWeatherDay(day: "2026-12-25", code: 63, highF: 50, lowF: 40, precipMM: 6, rainChance: 90),
                                         LBWeatherDay(day: "2026-12-26", code: 0, highF: 50, lowF: 40, precipMM: 0, rainChance: 5)])
        XCTAssertTrue(LBWeatherLogic.isRainy(daily, day: "2026-12-25"))
        XCTAssertTrue(LBWeatherLogic.isDry(daily, day: "2026-12-26"))
    }

    func testNextDryDaySkipsSundays() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Chicago")!
        // 2026-12-26 is a Saturday, 2026-12-27 a Sunday, 2026-12-28 a Monday.
        let f = forecast(flatDay("2026-12-25", 80, mm: 1) + flatDay("2026-12-26", 60, mm: 1) + flatDay("2026-12-27", 0) + flatDay("2026-12-28", 0))
        XCTAssertEqual(LBWeatherLogic.nextDryDay(after: "2026-12-25", in: f, calendar: cal), "2026-12-28")
        XCTAssertEqual(LBWeatherLogic.nextDryDay(after: "2026-12-25", in: f, skipSundays: false, calendar: cal), "2026-12-27")
        XCTAssertNil(LBWeatherLogic.nextDryDay(after: "2026-12-28", in: f, calendar: cal))
    }

    func testJobsInWindowAndMoves() {
        let w = LBRainWindow(startHour: 14, endHour: 17, peak: 70)
        let jobs = [job("a", date: "2026-12-25", time: "13:30"),   // runs into 2 PM
                    job("b", date: "2026-12-25", time: "09:00"),
                    job("c", date: "2026-12-25", time: "16:45"),
                    job("d", date: "2026-12-25", time: ""),
                    job("e", date: "2026-12-25", time: "17:00")]
        XCTAssertEqual(LBWeatherLogic.jobsInWindow(jobs, window: w).map(\.id), ["a", "c"])

        let all = jobs + [job("f", date: "2026-12-25", status: "completed"), job("g", date: "2026-12-26")]
        let moved = LBWeatherLogic.moved(all, from: "2026-12-25", to: "2026-12-28")
        XCTAssertEqual(moved.map(\.id), ["a", "b", "c", "d", "e"])
        XCTAssertTrue(moved.allSatisfy { $0.date == "2026-12-28" })
        XCTAssertEqual(moved[0].time, "13:30")   // everything else kept
    }

    func testUpcomingRainyDayWithJobs() {
        let f = forecast(flatDay("2026-12-25", 0) + flatDay("2026-12-26", 90, mm: 1) + flatDay("2026-12-27", 90, mm: 1))
        let jobs = [job("a", date: "2026-12-25"), job("b", date: "2026-12-27"), job("c", date: "2026-12-27")]
        let up = LBWeatherLogic.upcomingRainyDayWithJobs(jobs, forecast: f, today: "2026-12-25")
        XCTAssertEqual(up?.day, "2026-12-27")
        XCTAssertEqual(up?.count, 2)
        XCTAssertNil(LBWeatherLogic.upcomingRainyDayWithJobs([job("a", date: "2026-12-25")], forecast: f, today: "2026-12-25"))
    }

    func testCacheFreshness() {
        let f = forecast([])
        let t = f.fetchedAt
        XCTAssertTrue(LBWeatherLogic.isFresh(f, lat: 33.4, lon: -86.8, now: t.addingTimeInterval(29 * 60)))
        XCTAssertFalse(LBWeatherLogic.isFresh(f, lat: 33.4, lon: -86.8, now: t.addingTimeInterval(31 * 60)))
        XCTAssertFalse(LBWeatherLogic.isFresh(f, lat: 34.4, lon: -86.8, now: t.addingTimeInterval(60)))
    }

    func testConditionText() {
        XCTAssertEqual(LBWeatherLogic.conditionText(0), "Clear")
        XCTAssertEqual(LBWeatherLogic.conditionText(95), "Thunderstorms")
        XCTAssertEqual(LBWeatherLogic.symbol(63), "cloud.rain")
        XCTAssertEqual(LBWeatherLogic.tempText(71.6), "72°")
        XCTAssertEqual(LBWeatherLogic.tempText(nil), "")
    }
}
