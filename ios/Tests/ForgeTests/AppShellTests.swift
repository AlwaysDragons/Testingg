import XCTest
@testable import Forge

/// App shell (round 4): haptics switch, tab re-taps, first-run setup, offline line.
final class AppShellTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let name = "AppShellTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    // MARK: Haptics

    func testHapticsOnUntilTurnedOff() {
        let d = freshDefaults()
        XCTAssertTrue(DSHapticsPreference.isEnabled(d), "never set: on, as before")
        d.set(false, forKey: DSHapticsPreference.key)
        XCTAssertFalse(DSHapticsPreference.isEnabled(d))
        d.set(true, forKey: DSHapticsPreference.key)
        XCTAssertTrue(DSHapticsPreference.isEnabled(d))
    }

    func testHapticsFoundBySettingsSearch() {
        XCTAssertEqual(SettingsSearch.matches("haptics").map(\.id), [.appearance])
        XCTAssertEqual(SettingsSearch.matches("vibration").map(\.id), [.appearance])
        // Unchanged: "voice" still finds only Voice mode and Siri.
        XCTAssertEqual(SettingsSearch.matches("voice").map(\.id), [.voice, .siri])
    }

    // MARK: Tab re-taps

    func testTapOnOtherTabSwitchesWithoutCountingReselect() {
        var selected = AppTab.home
        var counts = TabReselects()
        XCTAssertTrue(TabReselects.tap(.today, selected: &selected, reselects: &counts))
        XCTAssertEqual(selected, .today)
        XCTAssertEqual(counts.count(.home), 0)
        XCTAssertEqual(counts.count(.today), 0)
    }

    func testTapOnSelectedTabCountsReselectForThatTabOnly() {
        var selected = AppTab.home
        var counts = TabReselects()
        XCTAssertFalse(TabReselects.tap(.home, selected: &selected, reselects: &counts))
        XCTAssertFalse(TabReselects.tap(.home, selected: &selected, reselects: &counts))
        XCTAssertEqual(selected, .home)
        XCTAssertEqual(counts.count(.home), 2)
        XCTAssertEqual(counts.count(.settings), 0)
        TabReselects.tap(.settings, selected: &selected, reselects: &counts)
        TabReselects.tap(.settings, selected: &selected, reselects: &counts)
        XCTAssertEqual(counts.count(.settings), 1)
        XCTAssertEqual(counts.count(.home), 2)
    }

    func testReselectActionPopsWhenSomethingIsOpen() {
        XCTAssertEqual(TabReselectAction.decide(atRoot: true, pushed: false), .scrollToTop)
        XCTAssertEqual(TabReselectAction.decide(atRoot: false, pushed: false), .popToRoot)
        XCTAssertEqual(TabReselectAction.decide(atRoot: true, pushed: true), .popToRoot)
        // An Undo waiting (or Home in edit mode): leave the screen as it is.
        XCTAssertEqual(TabReselectAction.decide(atRoot: false, pushed: true, busy: true), .none)
    }

    // MARK: First-run setup

    func testSetupNeedsSignInAndAWorkingAssistant() {
        XCTAssertTrue(SetupProgress.isNeeded(signedIn: false, assistantReady: true))
        XCTAssertTrue(SetupProgress.isNeeded(signedIn: true, assistantReady: false))
        XCTAssertFalse(SetupProgress.isNeeded(signedIn: true, assistantReady: true))
    }

    func testAssistantReadyWithKeyOrAfterItAnswered() {
        XCTAssertTrue(SetupProgress.assistantReady(hasClaudeKey: true, assistantWorked: false))
        XCTAssertTrue(SetupProgress.assistantReady(hasClaudeKey: false, assistantWorked: true), "server key: no key needed on the phone")
        XCTAssertFalse(SetupProgress.assistantReady(hasClaudeKey: false, assistantWorked: false))
    }

    func testAssistantWorkedIsRemembered() {
        let d = freshDefaults()
        XCTAssertFalse(SetupProgress.assistantWorked(d))
        SetupProgress.markAssistantWorked(d)
        XCTAssertTrue(SetupProgress.assistantWorked(d))
    }

    // MARK: Offline

    func testOfflineLineSaysHowOldTheSavedCopyIs() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(NetworkStatus.offlineLine(lastSynced: nil, now: now), "Offline · changes sync when you're back online")
        XCTAssertEqual(NetworkStatus.offlineLine(lastSynced: now.addingTimeInterval(-20), now: now), "Offline · showing what was saved just now")
        let older = NetworkStatus.offlineLine(lastSynced: now.addingTimeInterval(-2 * 3600), now: now)
        XCTAssertTrue(older.hasPrefix("Offline · showing what was saved "), older)
        XCTAssertTrue(older.contains("2"), older)
    }

    func testReloadOnlyWhenConnectionComesBack() {
        XCTAssertTrue(NetworkStatus.shouldReload(wasOnline: false, isOnline: true))
        XCTAssertFalse(NetworkStatus.shouldReload(wasOnline: true, isOnline: false))
        XCTAssertFalse(NetworkStatus.shouldReload(wasOnline: true, isOnline: true))
    }
}
