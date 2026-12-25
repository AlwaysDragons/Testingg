import Foundation

/// Loose name matching for Siri and Shortcuts: "Jake" finds "Jake Miller", "dan" finds "Daniel Ortiz",
/// "Danial" (a mis-heard name) still finds "Daniel". Pure, so it's unit tested (SiriNameMatchTests).
/// Writes use `strong` matches straight away and ask before using a `weak` (spelling-only) one.
enum SiriNameMatch {
    /// Scores, best first. Equal top scores between different names mean it's ambiguous.
    enum Strength: Int, Comparable, Sendable {
        /// Only close in spelling ("Danial" ~ "Daniel"). Confirm before writing.
        case weak = 1
        /// Contained in the name ("iel" in "Daniel"), or every word starts a word of the name ("dan" → "Daniel Ortiz").
        case partial = 2
        /// A whole word of the name ("Jake" → "Jake Miller").
        case word = 3
        /// The same name, ignoring case, accents and punctuation.
        case exact = 4

        static func < (a: Strength, b: Strength) -> Bool { a.rawValue < b.rawValue }
        /// Good enough to use without asking.
        var isStrong: Bool { self >= .word }
    }

    enum Outcome<T> {
        /// One best candidate, and how good the match is.
        case match(T, Strength)
        /// Several candidates tie for best (ask which one).
        case ambiguous([T])
        case none
    }

    // MARK: Normalising

    /// Lowercased, accents folded, "'s" dropped, punctuation turned into spaces, single-spaced.
    static func normalize(_ s: String) -> String {
        var t = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        t = t.replacingOccurrences(of: "’", with: "'")
        t = t.replacingOccurrences(of: "'s ", with: " ")
        if t.hasSuffix("'s") { t.removeLast(2) }
        let mapped = t.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(mapped).split(separator: " ").joined(separator: " ")
    }

    static func words(_ s: String) -> [String] { normalize(s).split(separator: " ").map(String.init) }

    // MARK: Scoring

    /// How well `query` matches `name`, or nil when it doesn't.
    static func strength(_ query: String, _ name: String) -> Strength? {
        let q = normalize(query), n = normalize(name)
        guard !q.isEmpty, !n.isEmpty else { return nil }
        if q == n { return .exact }
        let qw = q.split(separator: " ").map(String.init), nw = n.split(separator: " ").map(String.init)
        // Every spoken word is a whole word of the name ("jake", "jake miller" for "Jake A Miller").
        if qw.allSatisfy({ nw.contains($0) }) { return .word }
        // Every spoken word starts a word of the name ("dan" → "daniel ortiz"); 2+ letters so "d" alone doesn't.
        if qw.allSatisfy({ w in w.count >= 2 && nw.contains { $0.hasPrefix(w) } }) { return .partial }
        if q.count >= 3, n.contains(q) { return .partial }
        // Spelling: the whole name, or each spoken word against some word of the name.
        if isClose(q, n) { return .weak }
        if qw.allSatisfy({ w in nw.contains { isClose(w, $0) } }) { return .weak }
        return nil
    }

    /// Edits allowed for a word of this length: none up to 3 letters, 1 up to 6, then 2.
    static func allowedEdits(_ length: Int) -> Int { length <= 3 ? 0 : length <= 6 ? 1 : 2 }

    static func isClose(_ a: String, _ b: String) -> Bool {
        let allowed = allowedEdits(min(a.count, b.count))
        guard allowed > 0, abs(a.count - b.count) <= allowed else { return false }
        return distance(a, b) <= allowed
    }

    /// Levenshtein distance.
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        var cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            cur[0] = i
            for j in 1...y.count {
                cur[j] = Swift.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[y.count]
    }

    // MARK: Picking

    /// Candidates that match at all, best first (ties keep their order). For Shortcuts / Siri search lists.
    static func ranked<T>(_ query: String, in items: [T], name: (T) -> String) -> [T] {
        items.enumerated()
            .compactMap { pair -> (Int, Strength, T)? in strength(query, name(pair.element)).map { (pair.offset, $0, pair.element) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
            .map(\.2)
    }

    /// The one best candidate, a tie, or nothing. Candidates with the same normalised name count once
    /// only if they're the same name twice (then it's still ambiguous: two people called "Jake").
    static func best<T>(_ query: String, in items: [T], name: (T) -> String) -> Outcome<T> {
        let scored = items.compactMap { item in strength(query, name(item)).map { (item, $0) } }
        guard let top = scored.map(\.1).max() else { return .none }
        let winners = scored.filter { $0.1 == top }.map(\.0)
        return winners.count == 1 ? .match(winners[0], top) : .ambiguous(winners)
    }

    /// What a write should do with a spoken name.
    enum Pick<T> {
        /// A clear match: use it.
        case use(T)
        /// Only close in spelling: ask "Did you mean …?" first.
        case confirm(T)
        /// Nobody like it: treat it as someone new.
        case new
        /// Several fit equally: ask for the full name.
        case ask([T])
    }

    static func pick<T>(_ query: String, in items: [T], name: (T) -> String) -> Pick<T> {
        switch best(query, in: items, name: name) {
        case .match(let t, let s): return s.isStrong ? .use(t) : .confirm(t)
        case .ambiguous(let list): return .ask(list)
        case .none: return .new
        }
    }
}

/// Small helpers for what Siri says back.
enum SiriSpeech {
    /// "a", "a and b", "a, b and c".
    static func list(_ parts: [String]) -> String {
        switch parts.count {
        case 0: return ""
        case 1: return parts[0]
        default: return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
        }
    }

    /// "1 job", "3 jobs".
    static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    /// A name as said ("daniel ortiz" → "Daniel Ortiz"), keeping capitals that were already there ("McKenzie").
    static func titleCased(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map { w in
            w.first.map { String($0).uppercased() + w.dropFirst() } ?? ""
        }.joined(separator: " ")
    }
}
