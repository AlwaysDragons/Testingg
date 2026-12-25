import Foundation

/// The People screen shows each person once: someone already in "Catch up" is left out of "Reach out".
enum PeopleScreenDedupe {
    /// How many nudges "Catch up" lists (`CatchUpSection` shows the first five).
    static let catchUpLimit = 5

    /// Due friends for "Reach out", minus anyone "Catch up" already shows.
    static func reachOut(_ friends: [Friend], shownInCatchUp: Set<UUID>) -> [Friend] {
        friends.filter { $0.due && !shownInCatchUp.contains($0.id) }
    }
}
