import XCTest
@testable import Forge

/// Gmail: base64url, PKCE, the iOS client redirect, the RFC 2822 builder (headers, reply threading, UTF-8 subjects),
/// quote stripping, style rules, the assistant's email context and the confirm cards. Pure functions only: no network.
final class GmailTests: XCTestCase {

    // MARK: base64url

    func testBase64urlUsesUrlAlphabetWithoutPadding() {
        XCTAssertEqual(GmailCoding.base64url(Data([0xfb, 0xff, 0xbf])), "-_-_")
        XCTAssertEqual(GmailCoding.base64url(Data([0xfb, 0xff])), "-_8")
        XCTAssertEqual(GmailCoding.base64url("hi?"), "aGk_")
    }

    func testBase64urlDecodesWithAndWithoutPadding() {
        XCTAssertEqual(GmailCoding.base64urlDecode("-_8"), Data([0xfb, 0xff]))
        XCTAssertEqual(GmailCoding.base64urlDecode("-_8="), Data([0xfb, 0xff]))
        XCTAssertEqual(GmailCoding.base64urlDecode("aGk_").map { String(decoding: $0, as: UTF8.self) }, "hi?")
        XCTAssertNil(GmailCoding.base64urlDecode("a"))
        let text = "Café ☕ – line\r\nnext"
        XCTAssertEqual(GmailCoding.base64urlDecode(GmailCoding.base64url(text)).map { String(decoding: $0, as: UTF8.self) }, text)
    }

    // MARK: PKCE

    func testPKCEChallengeMatchesRFC7636Example() {
        // RFC 7636 appendix B.
        XCTAssertEqual(GmailCoding.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testVerifierIsValidAndRandom() {
        let a = GmailCoding.makeVerifier(), b = GmailCoding.makeVerifier()
        XCTAssertTrue(GmailCoding.isValidVerifier(a), a)
        XCTAssertEqual(a.count, 86)
        XCTAssertNotEqual(a, b)
        XCTAssertFalse(GmailCoding.isValidVerifier("short"))
        XCTAssertFalse(GmailCoding.isValidVerifier(String(repeating: "a", count: 50) + "+/"))
    }

    // MARK: OAuth

    func testReversedClientIdAndRedirect() {
        let id = "1234-abcDEF_9.apps.googleusercontent.com"
        XCTAssertEqual(GmailCoding.reversedClientId(id), "com.googleusercontent.apps.1234-abcDEF_9")
        XCTAssertEqual(GmailCoding.redirectURI(clientId: "  \(id)\n"), "com.googleusercontent.apps.1234-abcDEF_9:/oauthredirect")
        XCTAssertNil(GmailCoding.reversedClientId("1234.example.com"))
        XCTAssertNil(GmailCoding.reversedClientId(".apps.googleusercontent.com"))
        XCTAssertNil(GmailCoding.reversedClientId("12 34.apps.googleusercontent.com"))
    }

    func testAuthorizationURLAsksForTheThreeScopesWithS256() throws {
        let url = try XCTUnwrap(GmailCoding.authorizationURL(clientId: "1-a.apps.googleusercontent.com", challenge: "CH", state: "ST"))
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(url.host, "accounts.google.com")
        XCTAssertEqual(items["redirect_uri"], "com.googleusercontent.apps.1-a:/oauthredirect")
        XCTAssertEqual(items["code_challenge"], "CH")
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(items["state"], "ST")
        XCTAssertEqual(items["response_type"], "code")
        let scopes = Set((items["scope"] ?? "").split(separator: " ").map(String.init))
        XCTAssertEqual(scopes, ["https://www.googleapis.com/auth/gmail.readonly", "https://www.googleapis.com/auth/gmail.compose",
                                "https://www.googleapis.com/auth/gmail.send"])
    }

    func testRedirectCodeChecksState() throws {
        let ok = URL(string: "com.googleusercontent.apps.1-a:/oauthredirect?state=ST&code=4/abc&scope=x")!
        XCTAssertEqual(try GmailCoding.code(fromRedirect: ok, expectedState: "ST"), "4/abc")
        XCTAssertThrowsError(try GmailCoding.code(fromRedirect: ok, expectedState: "OTHER"))
        let denied = URL(string: "com.googleusercontent.apps.1-a:/oauthredirect?error=access_denied&state=ST")!
        XCTAssertThrowsError(try GmailCoding.code(fromRedirect: denied, expectedState: "ST")) { e in
            XCTAssertEqual(e as? GmailError, .google("Google sign-in was cancelled."))
        }
    }

    func testFormBodyPercentEncodes() {
        XCTAssertEqual(String(decoding: GmailCoding.formBody([("code", "4/a b+c"), ("x", "y")]), as: UTF8.self), "code=4%2Fa%20b%2Bc&x=y")
    }

    // MARK: RFC 2822

    private func parts(_ raw: String) -> (headers: [String], body: String) {
        let split = raw.components(separatedBy: "\r\n\r\n")
        let b64 = split.dropFirst().joined(separator: "\r\n\r\n").replacingOccurrences(of: "\r\n", with: "")
        return (split[0].components(separatedBy: "\r\n"), Data(base64Encoded: b64).map { String(decoding: $0, as: UTF8.self) } ?? "")
    }

    func testMessageHeadersAndBody() {
        let raw = GmailCoding.rfc2822(.init(to: ["sam@example.com", "Jen <jen@example.com>"], cc: ["boss@example.com"],
                                            subject: "Saturday", body: "Hey Sam,\nSaturday works.\n\nThanks,\nRaoul"))
        let (headers, body) = parts(raw)
        XCTAssertTrue(headers.contains("To: sam@example.com, Jen <jen@example.com>"))
        XCTAssertTrue(headers.contains("Cc: boss@example.com"))
        XCTAssertTrue(headers.contains("Subject: Saturday"))
        XCTAssertTrue(headers.contains("MIME-Version: 1.0"))
        XCTAssertTrue(headers.contains("Content-Type: text/plain; charset=\"UTF-8\""))
        XCTAssertTrue(headers.contains("Content-Transfer-Encoding: base64"))
        XCTAssertTrue(headers.contains { $0.hasPrefix("Date: ") })
        XCTAssertFalse(headers.contains { $0.hasPrefix("From:") || $0.hasPrefix("In-Reply-To:") })
        XCTAssertEqual(body, "Hey Sam,\r\nSaturday works.\r\n\r\nThanks,\r\nRaoul")
        XCTAssertFalse(raw.replacingOccurrences(of: "\r\n", with: "").contains("\n"), "CRLF line endings only")
    }

    func testReplyThreadingHeaders() {
        let raw = GmailCoding.rfc2822(.init(to: ["sam@example.com"], subject: GmailCoding.replySubject("Quote"), body: "Yes",
                                            inReplyTo: "<b@mail.gmail.com>", references: "<a@mail.gmail.com>"))
        let (headers, _) = parts(raw)
        XCTAssertTrue(headers.contains("Subject: Re: Quote"))
        XCTAssertTrue(headers.contains("In-Reply-To: <b@mail.gmail.com>"))
        XCTAssertTrue(headers.contains("References: <a@mail.gmail.com> <b@mail.gmail.com>"))
        XCTAssertEqual(GmailCoding.replySubject("RE: Quote"), "RE: Quote")
        XCTAssertEqual(GmailCoding.replyReferences(original: nil, messageId: "<b@x>"), "<b@x>")
        XCTAssertEqual(GmailCoding.replyReferences(original: "<a@x>\r\n <b@x>", messageId: "<b@x>"), "<a@x> <b@x>")
    }

    func testUTF8SubjectIsEncodedAndRoundTrips() {
        let subject = "Café ☕ plans"
        let encoded = GmailCoding.encodeHeaderWord(subject)
        XCTAssertTrue(encoded.hasPrefix("=?UTF-8?B?"))
        XCTAssertTrue(encoded.unicodeScalars.allSatisfy(\.isASCII))
        XCTAssertEqual(GmailCoding.decodeHeaderWords(encoded), subject)
        XCTAssertEqual(GmailCoding.encodeHeaderWord("Plain ASCII"), "Plain ASCII")

        let long = String(repeating: "é", count: 60) + " 日本語"
        let words = GmailCoding.encodeHeaderWord(long).components(separatedBy: "\r\n ")
        XCTAssertGreaterThan(words.count, 1)
        XCTAssertTrue(words.allSatisfy { $0.count <= 75 && $0.hasPrefix("=?UTF-8?B?") && $0.hasSuffix("?=") })
        XCTAssertEqual(GmailCoding.decodeHeaderWords(GmailCoding.encodeHeaderWord(long)), long)

        let raw = GmailCoding.rfc2822(.init(to: ["a@b.co"], subject: subject, body: "Ünïcödé body ✓"))
        XCTAssertTrue(raw.unicodeScalars.allSatisfy(\.isASCII), "the raw message is 7-bit")
        XCTAssertEqual(parts(raw).body, "Ünïcödé body ✓")
    }

    func testQEncodedHeadersDecode() {
        XCTAssertEqual(GmailCoding.decodeHeaderWords("=?utf-8?Q?Caf=C3=A9_time?="), "Café time")
        XCTAssertEqual(GmailCoding.decodeHeaderWords("Re: =?UTF-8?B?Q2Fmw6k=?= tomorrow"), "Re: Café tomorrow")
    }

    func testHeaderInjectionIsBlocked() {
        let raw = GmailCoding.rfc2822(.init(to: ["a@b.co\r\nBcc: evil@x.com"], subject: "Hi\r\nBcc: evil@x.com", body: "x"))
        XCTAssertFalse(parts(raw).headers.contains { $0.hasPrefix("Bcc:") })
    }

    func testAddressCheck() {
        XCTAssertTrue(GmailCoding.isAddress("sam@example.com"))
        XCTAssertTrue(GmailCoding.isAddress("Sam Lee <sam@example.com>"))
        XCTAssertFalse(GmailCoding.isAddress("sam"))
        XCTAssertFalse(GmailCoding.isAddress("sam@localhost"))
        XCTAssertFalse(GmailCoding.isAddress("a b@example.com"))
    }

    // MARK: Quote stripping

    func testStripsQuotedRepliesSignaturesAndFooters() {
        XCTAssertEqual(GmailText.stripQuoted("Sounds good.\n\nOn Mon, Dec 22, 2026 at 9:14 AM Sam Lee <sam@x.com> wrote:\n> Can you do Saturday?"), "Sounds good.")
        XCTAssertEqual(GmailText.stripQuoted("Yes\n\nOn Mon, Dec 22, 2026 at 9:14 AM Sam Lee <\nsam@x.com> wrote:\n> hi"), "Yes", "Gmail wraps the attribution")
        XCTAssertEqual(GmailText.stripQuoted("See you then\n-- \nRaoul Reinder\nLawn Bros"), "See you then")
        XCTAssertEqual(GmailText.stripQuoted("Thanks\r\n\r\nSent from my iPhone"), "Thanks")
        XCTAssertEqual(GmailText.stripQuoted("Works for me\n\nFrom: Sam\nSent: Monday\nTo: me\nSubject: x\n\nold"), "Works for me")
        XCTAssertEqual(GmailText.stripQuoted("Fwd below\n---------- Forwarded message ---------\nFrom: x"), "Fwd below")
        XCTAssertEqual(GmailText.stripQuoted("> only quoted"), "")
        XCTAssertEqual(GmailText.stripQuoted("On my way.\nSee you"), "On my way.\nSee you", "a line starting with On isn't an attribution")
    }

    func testStripHTMLDropsTagsAndGmailQuote() {
        XCTAssertEqual(GmailText.stripHTML("<div>Hi&nbsp;Sam<br>there &amp; back</div><div class=\"gmail_quote\">old</div>"), "Hi Sam\nthere & back")
    }

    // MARK: Style rules

    private let sent = [
        "Hey Sam,\n\nSounds good, let me know if Saturday works.\n\nThanks,\nRaoul",
        "Hey Mike,\n\nI can do Tuesday. Let me know!\n\nThanks,\nRaoul",
        "Hey Jen,\n\nSounds good. Let me know what time.\n\nThanks,\nRaoul",
        "hey,\n\nlet me know when you're free.\n\nThanks,\nRaoul",
    ]

    func testStyleHeuristics() {
        let s = GmailStyleHeuristics.stats(sent)
        XCTAssertEqual(s.count, 4)
        XCTAssertEqual(s.greeting, "Hey <name>,")
        XCTAssertEqual(s.signOff, "Thanks,")
        XCTAssertEqual(s.phrases.first, "let me know")
        XCTAssertFalse(s.phrases.contains("me know"), "parts of a longer phrase are dropped")
        XCTAssertEqual(s.emojiShare, 0)
        XCTAssertEqual(s.exclamationShare, 0.25, accuracy: 0.001)
        XCTAssertLessThan(s.medianWords, 40)
        let line = GmailStyleHeuristics.summary(s)
        XCTAssertTrue(line.contains("greets with \"Hey <name>,\""), line)
        XCTAssertTrue(line.contains("signs off \"Thanks,\""), line)
        XCTAssertTrue(line.contains("short"), line)
        XCTAssertTrue(line.contains("no emoji"), line)
        XCTAssertTrue(line.contains("\"let me know\""), line)
    }

    func testStyleEdgeCases() {
        XCTAssertEqual(GmailStyleHeuristics.summary(GmailStyleHeuristics.stats([])), "Not enough sent email to learn from")
        XCTAssertEqual(GmailStyleHeuristics.greeting(in: "Hi,"), "Hi,")
        XCTAssertEqual(GmailStyleHeuristics.greeting(in: "Dear Ms. Smith,"), "Dear <name>,")
        XCTAssertNil(GmailStyleHeuristics.greeting(in: "Highway closed today"))
        XCTAssertEqual(GmailStyleHeuristics.closing(in: ["Body", "Best regards,", "Raoul"]), "Best regards,")
        XCTAssertNil(GmailStyleHeuristics.closing(in: ["Body text only"]))
        let casual = GmailStyleHeuristics.stats(["yo 😀 can't wait", "lol ok 😀", "sure, i'm in"])
        XCTAssertEqual(casual.tone, "casual")
        XCTAssertGreaterThan(casual.emojiShare, 0.5)
    }

    // MARK: Assistant context

    func testMentionsEmail() {
        for t in ["Check my email", "anything in my inbox?", "Draft a reply to Sam", "what did Gmail say", "Reply to Jen's email"] {
            XCTAssertTrue(GmailContext.mentionsEmail(t), t)
        }
        for t in ["log my workout", "remind me to call mom", "voicemail from Sam", "emailing is hard"] {
            XCTAssertFalse(GmailContext.mentionsEmail(t), t)
        }
    }

    func testContextLineAndRecentBlock() {
        XCTAssertNil(GmailContext.line(connected: false, email: "a@b.co", style: nil))
        let style = GmailStyleProfile(summary: "greets with \"Hey <name>,\"", sampleCount: 4, updatedAt: Date(), source: "heuristic")
        let line = GmailContext.line(connected: true, email: "me@gmail.com", style: style) ?? ""
        XCTAssertTrue(line.hasPrefix("Gmail: connected (me@gmail.com)"))
        XCTAssertTrue(line.contains("Email style: greets with"))

        let rows = (0..<15).map { i in
            GmailContext.Row(id: "18c\(i)abcdef", threadId: "t\(i)", from: "Sam Lee <sam@example.com>", subject: "Quote \(i)",
                             date: Date(timeIntervalSince1970: 1_766_600_000), snippet: String(repeating: "word ", count: 40), unread: i == 0)
        }
        let block = GmailContext.block(rows, limit: 1500, timeZone: TimeZone(identifier: "America/Chicago")!) ?? ""
        XCTAssertTrue(block.hasPrefix("Recent emails"))
        XCTAssertTrue(block.contains("[m:18c0abcdef] Sam Lee <sam@example.com> · \"Quote 0\""))
        XCTAssertTrue(block.contains("unread"))
        XCTAssertLessThanOrEqual(block.count, 1500)
        XCTAssertNil(GmailContext.block([]))
        XCTAssertEqual(GmailContext.decodeEntities("it&#39;s &amp; you"), "it's & you")
        // An escaped entity is decoded once, whatever order the replacements run in.
        XCTAssertEqual(GmailContext.decodeEntities("a &amp;lt;b&amp;gt; &amp;quot;"), "a &lt;b&gt; &quot;")
    }

    // MARK: Cards

    func testGmailProposalsDecodeAndRead() throws {
        let json = """
        {"reply": "Drafted. Tap Confirm to apply.", "tool_calls": [],
         "device_actions": [
           {"type": "gmail.draft.create", "id": "g1", "needs_confirmation": true, "summary": "Save a Gmail draft to \\"Sam\\"",
            "payload": {"to": ["sam@example.com"], "subject": "Saturday", "body": "Hey Sam,\\nSaturday works.", "reply_to_message_id": "18c9f2a3"}},
           {"type": "gmail.send", "id": "g2", "needs_confirmation": true, "summary": "", "payload": {"draft_id": "r-123"}}
         ]}
        """
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        let reply = try d.decode(AgentClient.Reply.self, from: Data(json.utf8))
        let p = ProposedAction.from(reply.deviceActions)
        XCTAssertEqual(p.map(\.kind), [.gmailDraftCreate, .gmailSend])
        XCTAssertTrue(p.allSatisfy { $0.kind.isGmail && !$0.kind.isHevy && !$0.kind.isLawnBros })
        XCTAssertEqual(p[0].string("reply_to_message_id"), "18c9f2a3", "snake_case keys survive the decoder")
        XCTAssertEqual(p[0].detail(), "To sam@example.com · \"Saturday\" · Hey Sam, Saturday works.")
        XCTAssertEqual(p[0].symbol, "envelope")
        XCTAssertEqual(p[1].summary, "Send this email?", "empty summary falls back")
        XCTAssertEqual(p[1].detail(), "Sends your saved draft")
        XCTAssertEqual(GmailActions.addresses(p[0], "to"), ["sam@example.com"])
        let comma = ProposedAction(id: "x", kind: .gmailDraftCreate, summary: "s", payload: ["to": .string("a@b.co, c@d.co")])
        XCTAssertEqual(GmailActions.addresses(comma, "to"), ["a@b.co", "c@d.co"])
    }

    func testSendTimeoutWarnsInsteadOfOfferingABlindRetry() {
        let send = ProposedAction(id: "s", kind: .gmailSend, summary: "Send email to \"Sam\"?", payload: [:])
        XCTAssertTrue(ChatStore.proposalError(URLError(.timedOut), for: send).contains("Sent folder"))
        XCTAssertEqual(GmailCardText.running(.gmailSend), "Sending")
        XCTAssertTrue(GmailCardText.confirmHint(.gmailDraftCreate).contains("Nothing is sent"))
    }
}
