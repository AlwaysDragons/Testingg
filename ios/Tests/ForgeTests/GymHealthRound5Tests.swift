import XCTest
@testable import Forge
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Round 5 gym & health: Hevy sync retries and messages, the routine list, habits header, water undo.
final class GymHealthRound5Tests: XCTestCase {
    // MARK: Retry policy (reads only)

    func testRetriesBusyAndServerErrorsTwiceThenStops() {
        XCTAssertEqual(HevySyncPolicy.retryDelay(attempt: 1, status: 503), 1)
        XCTAssertEqual(HevySyncPolicy.retryDelay(attempt: 2, status: 500), 3)
        XCTAssertNil(HevySyncPolicy.retryDelay(attempt: 3, status: 500))
        XCTAssertEqual(HevySyncPolicy.retryDelay(attempt: 1, status: 429), 1)
    }

    func testNeverRetriesRejectedKeyOrClientErrors() {
        for code in [400, 401, 403, 404, 422] {
            XCTAssertNil(HevySyncPolicy.retryDelay(attempt: 1, status: code), "\(code)")
        }
        XCTAssertNil(HevySyncPolicy.retryDelay(attempt: 0, status: 500))
    }

    func testRetryAfterHeader() {
        XCTAssertEqual(HevySyncPolicy.retryDelay(attempt: 1, status: 429, retryAfter: "5"), 5)
        XCTAssertEqual(HevySyncPolicy.retryDelay(attempt: 2, status: 429, retryAfter: "0"), 3)   // never shorter than the backoff
        XCTAssertNil(HevySyncPolicy.retryDelay(attempt: 1, status: 429, retryAfter: "120"))      // too long: stop and say so
        XCTAssertEqual(HevySyncPolicy.retryDelay(attempt: 1, status: 429, retryAfter: "soon"), 1)
    }

    func testNetworkErrors() {
        XCTAssertEqual(HevySyncPolicy.retryDelay(attempt: 1, urlErrorCode: .timedOut), 1)
        XCTAssertEqual(HevySyncPolicy.retryDelay(attempt: 1, urlErrorCode: .networkConnectionLost), 1)
        XCTAssertNil(HevySyncPolicy.retryDelay(attempt: 1, urlErrorCode: .notConnectedToInternet))
        XCTAssertNil(HevySyncPolicy.retryDelay(attempt: 1, urlErrorCode: .cancelled))
        XCTAssertNil(HevySyncPolicy.retryDelay(attempt: 1))
    }

    // MARK: Messages

    func testMessagesStartWithHevyAndHideRawBodies() {
        let errors: [Error] = [
            URLError(.notConnectedToInternet), URLError(.timedOut), URLError(.badServerResponse), URLError(.cancelled),
            APIError.missingKey("Hevy"), APIError.http(401, "{}"), APIError.http(429, ""), APIError.http(502, "<html>bad gateway</html>"),
            APIError.http(418, #"{"error":"teapot"}"#), APIError.badResponse, CancellationError(),
        ]
        for e in errors {
            let m = HevySyncPolicy.message(e, cachedWorkouts: 3)
            XCTAssertTrue(m.hasPrefix("Hevy"), m)
            XCTAssertFalse(m.contains("<html>") || m.contains("{"), m)
        }
    }

    func testOfflineSaysCachedWorkoutsStillShow() {
        XCTAssertEqual(HevySyncPolicy.message(URLError(.notConnectedToInternet), cachedWorkouts: 12),
                       "Hevy: you're offline. Showing workouts from your last sync.")
        XCTAssertEqual(HevySyncPolicy.message(URLError(.notConnectedToInternet), cachedWorkouts: 0), "Hevy: you're offline.")
        XCTAssertTrue(HevySyncPolicy.message(APIError.http(401, ""), cachedWorkouts: 5).contains("API key"))
    }

    func testStaleNoteOnlyAfterTwoDays() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertNil(HevySyncPolicy.staleNote(lastSync: nil, now: now, calendar: cal))
        XCTAssertNil(HevySyncPolicy.staleNote(lastSync: now.addingTimeInterval(-86_400), now: now, calendar: cal))
        XCTAssertEqual(HevySyncPolicy.staleNote(lastSync: now.addingTimeInterval(-3 * 86_400), now: now, calendar: cal), "Last synced 3 days ago")
    }

    // MARK: Routine list

    private func workout(_ title: String, _ start: Date) -> HevyWorkout {
        HevyWorkout(id: UUID().uuidString, title: title, description: nil, startTime: start, endTime: start.addingTimeInterval(3600),
                    updatedAt: nil, exercises: [])
    }

    private let routines: [[String: Any]] = [
        ["id": "a", "title": "Push", "exercises": [["title": "Bench Press"], ["title": "Overhead Press"]]],
        ["id": "b", "title": "Legs", "exercises": [["title": "Squat"], ["title": "Leg Press"], ["title": "Romanian Deadlift"], ["title": "Calf Raise"], ["title": "Leg Curl"]]],
        ["id": "c", "title": "  ", "exercises": []],
        ["id": "d", "title": "Pull", "exercises": [["title": "Barbell Row"]]],
    ]

    func testRoutinesRecentlyDoneFirstThenHevyOrder() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let ws = [workout("Legs", now.addingTimeInterval(-86_400)), workout("pull", now.addingTimeInterval(-5 * 86_400)),
                  workout("Legs", now.addingTimeInterval(-9 * 86_400))]
        let e = RoutineCatalog.entries(routines, workouts: ws)
        XCTAssertEqual(e.map(\.id), ["b", "d", "a", "c"])
        XCTAssertEqual(e[0].lastDone, now.addingTimeInterval(-86_400))   // the latest of the two leg days
        XCTAssertEqual(e[3].title, "Routine")
        XCTAssertEqual(e[3].summary, "No exercises")
        XCTAssertEqual(e[0].summary, "Squat, Leg Press, Romanian Deadlift +2")
        XCTAssertEqual(e[2].summary, "Bench Press, Overhead Press")
        XCTAssertEqual(e[0].index, 1)   // still points at the right raw routine
    }

    func testRoutineSearchMatchesTitleOrExercise() {
        let e = RoutineCatalog.entries(routines, workouts: [])
        XCTAssertEqual(RoutineCatalog.filter(e, query: "").count, 4)
        XCTAssertEqual(RoutineCatalog.filter(e, query: " push ").map(\.id), ["a"])
        XCTAssertEqual(RoutineCatalog.filter(e, query: "SQUAT").map(\.id), ["b"])
        XCTAssertEqual(RoutineCatalog.filter(e, query: "press").map(\.id), ["a", "b"])
        XCTAssertTrue(RoutineCatalog.filter(e, query: "zzz").isEmpty)
    }

    // MARK: Habits header, water undo

    func testHabitDayProgress() {
        XCTAssertNil(HabitDayProgress.line(done: 0, total: 1))
        XCTAssertEqual(HabitDayProgress.line(done: 2, total: 5), "2 of 5 done")
        XCTAssertEqual(HabitDayProgress.line(done: 5, total: 5), "All 5 done")
        XCTAssertEqual(HabitDayProgress.line(done: 9, total: 3), "All 3 done")
        XCTAssertEqual(HabitDayProgress.line(done: -1, total: 3), "0 of 3 done")
    }

    func testWaterUndoWindow() {
        let at = Date(timeIntervalSince1970: 1_000)
        let u = WaterUndo(metricId: UUID(), ml: 250, at: at)
        XCTAssertTrue(u.isOpen(now: at))
        XCTAssertTrue(u.isOpen(now: at.addingTimeInterval(7.9)))
        XCTAssertFalse(u.isOpen(now: at.addingTimeInterval(8)))
        XCTAssertFalse(u.isOpen(now: at.addingTimeInterval(-1)))
    }
}
