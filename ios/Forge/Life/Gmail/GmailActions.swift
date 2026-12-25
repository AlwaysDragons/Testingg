import Foundation
import UIKit

/// Runs confirmed Gmail cards: `gmail.draft.create` saves a draft (Undo deletes it); `gmail.send` sends, and only
/// ever from its own Confirm tap. A sent email can't be undone.
@MainActor
enum GmailActions {
    /// Draft made for a send card, by proposal id: "Try again" after a dropped connection sends that same draft,
    /// which Gmail refuses once it's sent, so a retry can't send the email twice.
    private static var draftForSend: [String: String] = [:]

    static func run(_ p: ProposedAction, auth: GmailAuth = .shared) async throws -> ProposalRunner.Outcome {
        guard auth.isConnected else { throw CalendarService.ProposalError.other(GmailError.notConnected.errorDescription ?? "") }
        do {
            let client = GmailClient(auth: auth)
            switch p.kind {
            case .gmailDraftCreate:
                let draft = try await makeDraft(p, client: client)
                return ProposalRunner.Outcome(message: "Draft saved", undo: .gmailDraft(id: draft.id))
            case .gmailSend:
                let draftId: String
                if let id = p.string("draft_id") { draftId = id }
                else if let id = draftForSend[p.id] { draftId = id }
                else {
                    draftId = try await makeDraft(p, client: client).id
                    draftForSend[p.id] = draftId
                }
                do {
                    _ = try await client.sendDraft(id: draftId)
                } catch GmailError.http(let code) where code == 404 || code == 400 {
                    throw GmailError.google("Gmail couldn't find that draft. If you tried before, it may already be sent: check your Sent folder.")
                }
                draftForSend[p.id] = nil
                return ProposalRunner.Outcome(message: "Sent — can't be undone", undo: nil)
            default:
                throw GmailError.google("This change can't run here.")
            }
        } catch let e as GmailError {
            throw CalendarService.ProposalError.other(e.errorDescription ?? "Gmail request failed.")
        }
    }

    static func undo(draftId: String, auth: GmailAuth = .shared) async throws {
        do { try await GmailClient(auth: auth).deleteDraft(id: draftId) } catch let e as GmailError {
            throw CalendarService.ProposalError.other(e.errorDescription ?? "Couldn't delete the draft.")
        }
    }

    private static func makeDraft(_ p: ProposedAction, client: GmailClient) async throws -> GmailClient.Draft {
        let fields = try await outgoing(p, client: client)
        return try await client.createDraft(raw: GmailCoding.rfc2822(fields.message), threadId: fields.threadId)
    }

    /// The message to save: for a reply, threaded under the original (In-Reply-To, References, its thread, "Re:").
    static func outgoing(_ p: ProposedAction, client: GmailClient) async throws -> (message: GmailCoding.Outgoing, threadId: String?) {
        var m = GmailCoding.Outgoing(to: addresses(p, "to"), cc: addresses(p, "cc"), subject: p.string("subject") ?? "", body: p.payload["body"]?.string ?? "")
        var threadId: String?
        if let replyId = p.string("reply_to_message_id") {
            let original = try await client.message(replyId)
            threadId = original.threadId
            if let mid = original.header("Message-ID") {
                m.inReplyTo = mid
                m.references = original.header("References")
            }
            if m.subject.isEmpty { m.subject = GmailCoding.replySubject(original.header("Subject") ?? "") }
            if m.to.isEmpty, let back = original.header("Reply-To") ?? original.header("From") { m.to = [back] }
        }
        guard !m.to.isEmpty else { throw GmailError.google("The email needs someone to send to.") }
        guard m.to.allSatisfy(GmailCoding.isAddress), m.cc.allSatisfy(GmailCoding.isAddress) else {
            throw GmailError.google("One of the addresses doesn't look right.")
        }
        return (m, threadId)
    }

    /// An array of addresses or one comma-separated string.
    nonisolated static func addresses(_ p: ProposedAction, _ key: String) -> [String] {
        // JSONValue.array is [] for non-arrays, so check the case: a "a@b.co, c@d.co" string falls through.
        if case .array(let list)? = p.payload[key] { return list.compactMap { $0.string?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        return (p.string(key) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Opens the Gmail app's drafts if it's installed, else Gmail on the web.
    static func openDrafts() {
        guard let app = URL(string: "googlegmail:///"), let web = URL(string: "https://mail.google.com/mail/u/0/#drafts") else { return }
        UIApplication.shared.open(app, options: [:]) { ok in
            if !ok { Task { @MainActor in UIApplication.shared.open(web) } }
        }
    }
}

extension ProposedAction.Kind {
    var isGmail: Bool { rawValue.hasPrefix("gmail.") }
}

/// Card wording for Gmail proposals (`ProposedAction.detail` and `ProposalCard`).
enum GmailCardText {
    /// "To sam@x.com · Cc … · "Subject" · first words of the body", so you read what goes out before you tap Confirm.
    static func detail(_ p: ProposedAction) -> String? {
        var parts: [String] = []
        let to = GmailActions.addresses(p, "to")
        if !to.isEmpty { parts.append("To " + to.joined(separator: ", ")) }
        else if p.string("reply_to_message_id") != nil { parts.append("Reply in the same thread") }
        let cc = GmailActions.addresses(p, "cc")
        if !cc.isEmpty { parts.append("Cc " + cc.joined(separator: ", ")) }
        if let s = p.string("subject") { parts.append("\"\(s.count > 80 ? String(s.prefix(79)) + "…" : s)\"") }
        if let body = p.string("body") {
            let flat = body.replacingOccurrences(of: "\n", with: " ")
            parts.append(flat.count > 160 ? String(flat.prefix(159)) + "…" : flat)
        }
        if p.kind == .gmailSend, p.string("draft_id") != nil, p.string("body") == nil { parts.append("Sends your saved draft") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func confirmHint(_ kind: ProposedAction.Kind) -> String {
        kind == .gmailSend ? "Sends this email now. It can't be undone" : "Saves this draft in your Gmail. Nothing is sent"
    }

    static func running(_ kind: ProposedAction.Kind) -> String {
        kind == .gmailSend ? "Sending" : "Saving to Gmail"
    }
}
