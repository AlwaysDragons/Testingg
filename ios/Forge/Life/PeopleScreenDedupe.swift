import Foundation

/// The People screen shows each person once: someone already in "Catch up" is left out of "Reach out".
enum PeopleScreenDedupe {
    /// How many nudges "Catch up" lists (`CatchUpSection` shows the first five).
    static let catchUpLimit = 5

    /// Due friends for "Reach out", minus anyone "Catch up" already shows.
    static func reachOut(_ friends: [Friend], shownInCatchUp: Set<UUID>) -> [Friend] {
        friends.filter { $0.due && !shownInCatchUp.contains($0.id) }
    }

    /// "jake  miller", "Jake Miller." and "Jáke Miller" are the same person typed twice: case, accents,
    /// extra spaces and trailing punctuation don't count, so quick-log finds them instead of adding a duplicate.
    static func key(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let trimmed = words.trimmingCharacters(in: CharacterSet(charactersIn: " .,;:!-"))
        return trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func sameName(_ a: String, _ b: String) -> Bool { !key(a).isEmpty && key(a) == key(b) }

    /// The existing friend a typed name means, if any.
    static func existing(_ typed: String, in friends: [Friend]) -> Friend? {
        friends.first { sameName($0.name, typed) }
    }
}
