import CoreGraphics
import Foundation

/// Pure rules for voice mode: what an assistant reply sounds like read aloud, when you've stopped
/// talking, how loud the mic is on a 0...1 scale, and the hold-to-talk cancel gesture. No audio here,
/// so all of it is unit tested.
enum VoiceText {
    /// Said after a reply that has a change waiting for Confirm.
    static let confirmPrompt = "I've got a change ready. Tap Confirm."

    /// A reply as words to speak: Markdown markers, links, bare URLs, code, source markers ("[1]"),
    /// the trailing "More" line and emoji are dropped; bullets become sentences.
    static func spoken(_ markdown: String) -> String {
        var text = ChatTextSplit.withoutMore(markdown)
        // Fenced code isn't read out.
        text = replace(#"```[\s\S]*?(```|$)"#, in: text, with: " ")
        // [label](url) → label; images go entirely.
        text = replace(#"!\[[^\]]*\]\([^)]*\)"#, in: text, with: "")
        text = replace(#"\[([^\]]+)\]\((?:[^)(]|\([^)]*\))*\)"#, in: text, with: "$1")
        // Source markers: [1], [2, 3], 【1】, [^1].
        text = replace(#"\[\^?\d+(?:\s*[,–-]\s*\d+)*\]"#, in: text, with: "")
        text = replace(#"【[^】]*】"#, in: text, with: "")
        // Bare URLs are said as "the link" (the full address is in the chat).
        text = replace(#"(?i)\b(?:https?://|www\.)[^\s)]+"#, in: text, with: "the link")
        text = replace(#"<[^>\s]+>"#, in: text, with: "")

        var lines: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { lines.append(""); continue }
            // Horizontal rules and table separators.
            if line.count >= 3, line.allSatisfy({ "-*_=|: ".contains($0) }) { continue }
            line = replace(#"^#{1,6}\s*"#, in: line, with: "")
            line = replace(#"^>\s*"#, in: line, with: "")
            line = replace(#"^[-•*+]\s+(\[[ xX]\]\s+)?"#, in: line, with: "")
            line = replace(#"^(\d{1,2})[.)]\s+"#, in: line, with: "")
            // Table rows read as a list of cells.
            if line.hasPrefix("|") || line.hasSuffix("|") {
                line = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
            }
            lines.append(line)
        }

        // Join: a list item or a line without end punctuation gets a period, so the voice pauses.
        var sentences: [String] = []
        for line in lines where !line.isEmpty {
            var l = line
            if let last = l.last, !".!?:;…".contains(last) { l += "." }
            sentences.append(l)
        }
        text = sentences.joined(separator: " ")

        // Inline emphasis and code markers.
        text = replace(#"(\*\*|__)(.+?)\1"#, in: text, with: "$2")
        text = replace(#"(?<![\w*])[*_](?!\s)(.+?)(?<!\s)[*_](?![\w*])"#, in: text, with: "$1")
        text = replace(#"~~(.+?)~~"#, in: text, with: "$1")
        text = text.replacingOccurrences(of: "`", with: "")
        text = text.replacingOccurrences(of: "**", with: "")
        // Arrows and symbols the voice reads oddly.
        text = text.replacingOccurrences(of: "→", with: ", ")
        text = text.replacingOccurrences(of: "->", with: ", ")
        text = text.replacingOccurrences(of: " & ", with: " and ")
        text = text.replacingOccurrences(of: " · ", with: ", ")
        text = String(text.unicodeScalars.filter { !isEmoji($0) }.map(Character.init))
        // Tidy spacing and punctuation left behind by removals.
        text = replace(#"\s+([.,!?;:])"#, in: text, with: "$1")
        text = replace(#"\(\s*\)"#, in: text, with: "")
        text = replace(#"([.!?])\.+"#, in: text, with: "$1")
        text = replace(#",\s*\."#, in: text, with: ".")
        text = replace(#"\s{2,}"#, in: text, with: " ")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What voice mode says for one reply: the reply itself (or what was done when the reply has no words)
    /// and, when a change waits for Confirm, the prompt to tap it.
    static func utterance(reply: String?, actions: [String], hasPendingProposal: Bool) -> String {
        var said = spoken(reply ?? "")
        if said.isEmpty, !actions.isEmpty { said = spoken(actions.joined(separator: ". ")) }
        if hasPendingProposal { said = said.isEmpty ? confirmPrompt : said + " " + confirmPrompt }
        return said
    }

    /// Mic loudness (RMS of samples in -1...1) as 0...1 for the orb: -50 dB is silent, -10 dB is full.
    static func meterLevel(rms: Float) -> Double {
        guard rms > 0, rms.isFinite else { return 0 }
        let db = 20 * log10(Double(rms))
        return min(1, max(0, (db + 50) / 40))
    }

    private static func isEmoji(_ s: Unicode.Scalar) -> Bool {
        // Pictographs and the joiners and selectors that glue them; plain digits and # stay.
        if s.value == 0x200D || s.value == 0xFE0F { return true }
        return s.properties.isEmojiPresentation || (s.value >= 0x1F000 && s.properties.isEmoji)
    }

    private static func replace(_ pattern: String, in text: String, with template: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}

/// The reply's trailing "More" line (see `ChatText.splitMore`), without SwiftUI so tests stay pure.
enum ChatTextSplit {
    static func withoutMore(_ text: String) -> String {
        var lines = text.components(separatedBy: .newlines)
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        guard lines.count > 1, let last = lines.last else { return text }
        let marker = last.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "*_.…"))
        guard marker.caseInsensitiveCompare("More") == .orderedSame else { return text }
        lines.removeLast()
        return lines.joined(separator: "\n")
    }
}

/// Decides when you've finished talking in voice mode. Feed it the live transcript and mic level;
/// ask `decision(at:)` a few times a second.
///
/// - You're done once you've said something and then ~1.2 s pass with no new words and no loud audio.
/// - Steady background noise can't keep it open forever: 3 s without a new word also ends it.
/// - Nothing said for 10 s: it stops listening (`noSpeech`) instead of waiting forever.
/// - The recognizer handles about a minute, so a turn ends at 55 s whatever happens.
struct EndOfSpeechDetector: Equatable {
    enum Decision: Equatable { case keepListening, endOfSpeech, noSpeech }

    var silence: TimeInterval = 1.2
    var wordTimeout: TimeInterval = 3.0
    var noSpeechTimeout: TimeInterval = 10
    var maxDuration: TimeInterval = 55
    /// RMS above this counts as you speaking (about -34 dB).
    var loudRMS: Float = 0.02

    private(set) var startedAt: Date
    private(set) var lastText = ""
    private(set) var lastWordAt: Date?
    private(set) var lastSoundAt: Date?

    init(startedAt: Date) { self.startedAt = startedAt }

    var heardWords: Bool { lastWordAt != nil }

    mutating func transcript(_ text: String, at date: Date) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != lastText else { return }
        lastText = t
        lastWordAt = date
        lastSoundAt = date
    }

    mutating func level(rms: Float, at date: Date) {
        if rms >= loudRMS { lastSoundAt = date }
    }

    func decision(at now: Date) -> Decision {
        guard let word = lastWordAt else {
            return now.timeIntervalSince(startedAt) >= noSpeechTimeout ? .noSpeech : .keepListening
        }
        if now.timeIntervalSince(startedAt) >= maxDuration { return .endOfSpeech }
        let quietFor = now.timeIntervalSince(max(word, lastSoundAt ?? word))
        if quietFor >= silence { return .endOfSpeech }
        if now.timeIntervalSince(word) >= wordTimeout { return .endOfSpeech }
        return .keepListening
    }
}

/// Press and hold the composer's mic: release sends, sliding away cancels.
enum HoldToTalk {
    /// How long a press must last before it records (shorter is a tap: plain dictation).
    static let holdDelay: TimeInterval = 0.35
    /// Slide at least this far from the button (any direction) to cancel.
    static let cancelDistance: CGFloat = 70

    static func cancels(_ translation: CGSize) -> Bool {
        (translation.width * translation.width + translation.height * translation.height).squareRoot() >= cancelDistance
    }
}
