import Foundation

// Lead pipeline numbers and follow-ups, computed on this phone from what's already loaded.
// Nothing here writes to the Lawn Bros backend or changes the Sheet layout, and nothing is sent:
// follow-up texts only open Messages with the words filled in.

enum LBPipeline {
    /// How many leads sit at each stage (tests left out).
    struct Summary: Equatable, Sendable {
        var new = 0, contacted = 0, quoted = 0, won = 0, lost = 0

        func count(_ s: LBLeadStage) -> Int {
            switch s {
            case .new: return new
            case .contacted: return contacted
            case .quoted: return quoted
            case .won: return won
            case .lost: return lost
            }
        }

        var open: Int { new + contacted + quoted }
        var decided: Int { won + lost }
        var total: Int { open + decided }
        /// Won out of leads that reached an answer (won or lost); nil until one has.
        var winRate: Double? { decided > 0 ? Double(won) / Double(decided) : nil }

        /// "Won 4 of 10 decided (40%)", or nil before any lead is decided.
        var winRateText: String? {
            guard let r = winRate else { return nil }
            return "Won \(won) of \(decided) decided (\(Int((r * 100).rounded()))%)"
        }
    }

    static func summary(_ stages: [LBLeadStage]) -> Summary {
        var s = Summary()
        for st in stages {
            switch st {
            case .new: s.new += 1
            case .contacted: s.contacted += 1
            case .quoted: s.quoted += 1
            case .won: s.won += 1
            case .lost: s.lost += 1
            }
        }
        return s
    }

    static func summary(quotes: [LBQuote], testIds: Set<String>) -> Summary {
        summary(LBLeadLogic.withoutTests(quotes, testIds: testIds).map { LBLeadLogic.stage($0) })
    }

    static func summary(leads: [LBNextdoorLead], localDone: Set<String>, quoted: Set<String>, testIds: Set<String>) -> Summary {
        summary(LBLeadLogic.withoutTests(leads, testIds: testIds).map {
            LBLeadLogic.stage($0, localDone: localDone, quotedLocally: quoted.contains($0.key))
        })
    }

    // MARK: Follow-ups

    /// A contacted or quoted lead that has gone quiet: worth a nudge (you still press send).
    struct FollowUp: Identifiable, Equatable, Sendable {
        enum Target: Equatable, Sendable { case quote(String), nextdoor(String) }
        var target: Target
        var name: String
        var phone: String
        var stage: LBLeadStage
        /// Hours since the last thing we know happened (status change, else when the lead came in).
        var hoursQuiet: Double
        /// The follow-up text, filled in for this lead.
        var text: String
        /// True when the time counts from the request itself (no reply time is known), so it reads "asked … ago".
        var sinceRequest = true
        var id: String {
            switch target {
            case .quote(let i): return "q:" + i
            case .nextdoor(let k): return "nd:" + k
            }
        }
        /// "Quoted · quiet 3d" (from the reply time) or "Contacted · asked 3d ago" (from the request).
        var detail: String {
            stage.label + (sinceRequest ? " · asked \(LBPipeline.quietLabel(hoursQuiet)) ago" : " · quiet " + LBPipeline.quietLabel(hoursQuiet))
        }
    }

    /// Quiet this long before a follow-up shows.
    static let followUpAfterHours: Double = 48
    /// Leads older than this are left alone (three weeks of silence is an answer).
    static let giveUpAfterHours: Double = 21 * 24

    static func quietLabel(_ hours: Double) -> String {
        hours < 48 ? "\(max(1, Int(hours.rounded())))h" : "\(Int((hours / 24).rounded(.down)))d"
    }

    static func isDue(hoursQuiet: Double?) -> Bool {
        guard let h = hoursQuiet else { return false }
        return h >= followUpAfterHours && h <= giveUpAfterHours
    }

    static func followUp(_ q: LBQuote, testIds: Set<String>, now: Date = Date()) -> FollowUp? {
        let stage = LBLeadLogic.stage(q)
        guard stage == .contacted || stage == .quoted, !testIds.contains(LBLeadLogic.id(quote: q)) else { return nil }
        let h = LBLeadLogic.hoursWaiting(q, now: now)
        guard isDue(hoursQuiet: h), let h else { return nil }
        let text = LawnBrosLogic.fill(LBConst.leadTemplates[2].text, first: LawnBrosLogic.firstName(q.name),
                                      service: q.services.lowercased().nilIfEmpty ?? "your project")
        return FollowUp(target: .quote(q.id), name: q.name.nilIfEmpty ?? "(no name)", phone: q.phone, stage: stage, hoursQuiet: h, text: text)
    }

    static func followUp(_ l: LBNextdoorLead, localDone: Set<String>, quoted: Set<String>, testIds: Set<String>, now: Date = Date()) -> FollowUp? {
        let stage = LBLeadLogic.stage(l, localDone: localDone, quotedLocally: quoted.contains(l.key))
        guard stage == .contacted || stage == .quoted, !testIds.contains(LBLeadLogic.id(lead: l)) else { return nil }
        // The reply time when the sheet has it; else when the post came in.
        let replied = LawnBrosLogic.parseTime(l.statusAt).map { now.timeIntervalSince($0) / 3600 }
        let since = replied ?? LawnBrosLogic.hoursWaiting(l, now: now)
        // Never chase a post that's past the give-up age, even if the reply was recent.
        if let age = LawnBrosLogic.hoursWaiting(l, now: now), age > giveUpAfterHours { return nil }
        guard isDue(hoursQuiet: since), let since else { return nil }
        let text = LawnBrosLogic.fill(LBConst.nextdoorTemplates[2].text, first: LawnBrosLogic.firstName(l.author),
                                      service: (l.services.split(separator: ",").first.map(String.init) ?? "yard work").lowercased())
        return FollowUp(target: .nextdoor(l.key), name: l.author.nilIfEmpty ?? "Neighbor", phone: l.phone, stage: stage, hoursQuiet: since, text: text,
                        sinceRequest: replied == nil)
    }

    /// Every follow-up due, quiet longest first.
    static func followUps(quotes: [LBQuote], leads: [LBNextdoorLead], localDone: Set<String>, quoted: Set<String>,
                          testIds: Set<String>, now: Date = Date()) -> [FollowUp] {
        let a = quotes.compactMap { followUp($0, testIds: testIds, now: now) }
        let b = leads.compactMap { followUp($0, localDone: localDone, quoted: quoted, testIds: testIds, now: now) }
        return (a + b).sorted { $0.hoursQuiet != $1.hoursQuiet ? $0.hoursQuiet > $1.hoursQuiet : $0.id < $1.id }
    }
}

extension LawnBrosStore {
    /// Follow-ups due right now (see `LBPipeline.followUps`).
    var followUps: [LBPipeline.FollowUp] {
        let f = LBLocalLeads.shared
        return LBPipeline.followUps(quotes: quotes, leads: leads, localDone: localDone, quoted: f.quoted, testIds: f.testIds)
    }
}
