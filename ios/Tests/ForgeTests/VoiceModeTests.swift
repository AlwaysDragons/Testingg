import CoreGraphics
import XCTest
@testable import Forge

/// Voice mode rules: what a reply sounds like read aloud, when you've stopped talking, the mic meter
/// and the hold-to-talk cancel distance.
final class VoiceModeTests: XCTestCase {
    // MARK: Reply → speech

    func testBoldAndPlainText() {
        XCTAssertEqual(VoiceText.spoken("**Done.** I logged your bench at 185 lb."), "Done. I logged your bench at 185 lb.")
    }

    func testHeadingsAndBulletsBecomeSentences() {
        XCTAssertEqual(VoiceText.spoken("## This week\nYou trained **3 times**.\n- Push: bench\n- Pull: rows"),
                       "This week. You trained 3 times. Push: bench. Pull: rows.")
    }

    func testLinksKeepTheirLabelAndBareURLsAreTheLink() {
        XCTAssertEqual(VoiceText.spoken("Check [Hevy](https://hevy.com) or https://example.com/x for more."),
                       "Check Hevy or the link for more.")
    }

    func testSourceMarkersDropped() {
        XCTAssertEqual(VoiceText.spoken("Auburn's deadline is Feb 1 [1][2]. Apply early 【3】."),
                       "Auburn's deadline is Feb 1. Apply early.")
    }

    func testCodeBlocksNotRead() {
        XCTAssertEqual(VoiceText.spoken("Here:\n```\nforge://lawnbros\n```\nThat's it."), "Here: That's it.")
    }

    func testArrowsDotsEmojiAndMoreLine() {
        XCTAssertEqual(VoiceText.spoken("Mowing → Daniel tomorrow · 9 AM 🌱\nMore"), "Mowing, Daniel tomorrow, 9 AM.")
    }

    func testNumberedListsRulesQuotesAndItalics() {
        XCTAssertEqual(VoiceText.spoken("1. Mow Oak St\n2. Send the *quote*\n---\n> Invoices go out Friday"),
                       "Mow Oak St. Send the quote. Invoices go out Friday.")
    }

    func testTablesReadAsCells() {
        XCTAssertEqual(VoiceText.spoken("| Day | Job |\n|---|---|\n| Mon | Mow |"), "Day, Job. Mon, Mow.")
    }

    func testInlineCodeAndMathStayReadable() {
        XCTAssertEqual(VoiceText.spoken("Use `snake_case` and 5 * 3 math."), "Use snake_case and 5 * 3 math.")
    }

    func testEmptyReply() {
        XCTAssertEqual(VoiceText.spoken(""), "")
        XCTAssertEqual(VoiceText.spoken("  \n\n "), "")
    }

    func testUtteranceAddsConfirmPrompt() {
        XCTAssertEqual(VoiceText.utterance(reply: "Moved your workout to Friday.", actions: [], hasPendingProposal: true),
                       "Moved your workout to Friday. " + VoiceText.confirmPrompt)
        XCTAssertEqual(VoiceText.utterance(reply: nil, actions: [], hasPendingProposal: true), VoiceText.confirmPrompt)
        XCTAssertEqual(VoiceText.utterance(reply: "Hi.", actions: ["Logged a workout"], hasPendingProposal: false), "Hi.")
    }

    func testUtteranceFallsBackToActions() {
        XCTAssertEqual(VoiceText.utterance(reply: "", actions: ["Added a reminder"], hasPendingProposal: false), "Added a reminder.")
    }

    // MARK: End of speech

    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    func testWaitsWhileNothingSaidThenGivesUp() {
        let d = EndOfSpeechDetector(startedAt: t0)
        XCTAssertEqual(d.decision(at: at(5)), .keepListening)
        XCTAssertEqual(d.decision(at: at(10)), .noSpeech)
    }

    func testEndsAfterSilence() {
        var d = EndOfSpeechDetector(startedAt: t0)
        d.transcript("add a lawn job", at: at(1))
        XCTAssertEqual(d.decision(at: at(2.0)), .keepListening)
        XCTAssertEqual(d.decision(at: at(2.3)), .endOfSpeech)
    }

    func testNewWordsResetTheSilence() {
        var d = EndOfSpeechDetector(startedAt: t0)
        d.transcript("add a lawn job", at: at(1))
        d.transcript("add a lawn job for Daniel", at: at(2))
        XCTAssertEqual(d.decision(at: at(3.0)), .keepListening)
        XCTAssertEqual(d.decision(at: at(3.4)), .endOfSpeech)
    }

    func testSameTranscriptIsNotNewWords() {
        var d = EndOfSpeechDetector(startedAt: t0)
        d.transcript("hello", at: at(1))
        d.transcript("hello ", at: at(2))
        XCTAssertEqual(d.decision(at: at(2.5)), .endOfSpeech)
    }

    func testLoudAudioKeepsItOpenButNotForever() {
        var d = EndOfSpeechDetector(startedAt: t0)
        d.transcript("so I was thinking", at: at(1))
        d.level(rms: 0.1, at: at(2))
        XCTAssertEqual(d.decision(at: at(3.0)), .keepListening)   // 1.0 s after the sound
        d.level(rms: 0.1, at: at(3.5))
        XCTAssertEqual(d.decision(at: at(4.1)), .endOfSpeech)     // 3 s with no new word
    }

    func testQuietAudioDoesNotCount() {
        var d = EndOfSpeechDetector(startedAt: t0)
        d.transcript("hi", at: at(1))
        d.level(rms: 0.001, at: at(2))
        XCTAssertEqual(d.decision(at: at(2.5)), .endOfSpeech)
    }

    func testMaxDuration() {
        var d = EndOfSpeechDetector(startedAt: t0)
        d.transcript("a long story", at: at(54.9))
        XCTAssertEqual(d.decision(at: at(55)), .endOfSpeech)
    }

    // MARK: Meter and hold-to-talk

    func testMeterLevel() {
        XCTAssertEqual(VoiceText.meterLevel(rms: 0), 0)
        XCTAssertEqual(VoiceText.meterLevel(rms: 1), 1)
        XCTAssertEqual(VoiceText.meterLevel(rms: 0.001), 0, accuracy: 0.001)   // -60 dB
        XCTAssertEqual(VoiceText.meterLevel(rms: 0.01), 0.25, accuracy: 0.001) // -40 dB
        XCTAssertEqual(VoiceText.meterLevel(rms: .nan), 0)
    }

    func testHoldToTalkCancelDistance() {
        XCTAssertFalse(HoldToTalk.cancels(.zero))
        XCTAssertFalse(HoldToTalk.cancels(CGSize(width: -40, height: -40)))   // ~57 pt
        XCTAssertTrue(HoldToTalk.cancels(CGSize(width: -50, height: -50)))    // ~71 pt
        XCTAssertTrue(HoldToTalk.cancels(CGSize(width: 0, height: -80)))
    }
}
