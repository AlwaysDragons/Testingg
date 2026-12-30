import XCTest
@testable import Forge

/// Sync engine round 4: refresh-on-return, which failed requests are tried again, shift windows from
/// estimates read once per widget write.
final class SyncFreshnessTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_799_928_000)

    // MARK: LifeStore.needsRefresh

    func testNeverLoadedNeedsRefresh() {
        XCTAssertTrue(LifeStore.needsRefresh(lastSynced: nil, now: now, maxAge: 120))
    }

    func testRecentLoadIsFresh() {
        XCTAssertFalse(LifeStore.needsRefresh(lastSynced: now.addingTimeInterval(-30), now: now, maxAge: 120))
        XCTAssertFalse(LifeStore.needsRefresh(lastSynced: now.addingTimeInterval(-119), now: now, maxAge: 120))
    }

    func testOldLoadNeedsRefresh() {
        XCTAssertTrue(LifeStore.needsRefresh(lastSynced: now.addingTimeInterval(-120), now: now, maxAge: 120))
        XCTAssertTrue(LifeStore.needsRefresh(lastSynced: now.addingTimeInterval(-3 * 3600), now: now, maxAge: 120))
    }

    func testClockMovedBackwardsNeedsRefresh() {
        XCTAssertTrue(LifeStore.needsRefresh(lastSynced: now.addingTimeInterval(3600), now: now, maxAge: 120))
        // A few seconds of drift is not a clock change.
        XCTAssertFalse(LifeStore.needsRefresh(lastSynced: now.addingTimeInterval(5), now: now, maxAge: 120))
    }

    @MainActor
    func testCoreTablesAreReloadedTables() {
        XCTAssertTrue(LifeStore.coreTables.isSubset(of: LifeStore.allTables))
        XCTAssertEqual(LifeStore.coreTables, ["areas", "items", "logs", "metrics", "reminders", "user_settings"])
    }

    @MainActor
    func testRefreshIfStaleWithoutConnectionDoesNothing() async {
        let store = LifeStore()
        await store.refreshIfStale(maxAge: 0)
        XCTAssertFalse(store.hasLoaded)
        XCTAssertFalse(store.isLoading)
        XCTAssertNil(store.lastSynced)
    }

    // MARK: SupabaseClient retries

    func testReadsRetryOnPassingNetworkErrors() {
        for code: URLError.Code in [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed] {
            XCTAssertNotNil(SupabaseClient.retryDelay(method: "GET", error: URLError(code), attempt: 0), "\(code)")
        }
        XCTAssertNotNil(SupabaseClient.retryDelay(method: "get", error: APIError.http(503, ""), attempt: 1))
        XCTAssertNotNil(SupabaseClient.retryDelay(method: "HEAD", error: APIError.http(504, ""), attempt: 0))
    }

    func testRetriesStopAfterTwo() {
        XCTAssertNil(SupabaseClient.retryDelay(method: "GET", error: URLError(.timedOut), attempt: 2))
    }

    func testBackoffGrows() {
        let first = SupabaseClient.retryDelay(method: "GET", error: URLError(.timedOut), attempt: 0) ?? 0
        let second = SupabaseClient.retryDelay(method: "GET", error: URLError(.timedOut), attempt: 1) ?? 0
        XCTAssertGreaterThan(first, 0)
        XCTAssertGreaterThan(second, first)
        XCTAssertLessThanOrEqual(second, 3)
    }

    func testWritesAreNeverRepeated() {
        for method in ["POST", "PATCH", "DELETE", "PUT"] {
            XCTAssertNil(SupabaseClient.retryDelay(method: method, error: URLError(.networkConnectionLost), attempt: 0), method)
            XCTAssertNil(SupabaseClient.retryDelay(method: method, error: APIError.http(503, ""), attempt: 0), method)
        }
    }

    func testNotTransient() {
        XCTAssertFalse(SupabaseClient.isTransient(URLError(.notConnectedToInternet)))   // offline: won't fix itself in a second
        XCTAssertFalse(SupabaseClient.isTransient(URLError(.cancelled)))
        XCTAssertFalse(SupabaseClient.isTransient(APIError.http(401, "")))
        XCTAssertFalse(SupabaseClient.isTransient(APIError.http(400, "")))
        XCTAssertFalse(SupabaseClient.isTransient(APIError.http(500, "")))
        XCTAssertFalse(SupabaseClient.isTransient(APIError.badResponse))
        XCTAssertFalse(SupabaseClient.isTransient(CancellationError()))
    }

    // MARK: Widget shifts from estimates read once

    @MainActor
    func testShiftsWithoutEstimatesIsNil() {
        XCTAssertNil(WidgetBridge.shifts(from: nil, settings: PaySettings.decode(""), now: now))
    }
}
