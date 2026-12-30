import Foundation

/// Goals with milestones: the parent's progress is the share of its milestones done, the same rule as the
/// database trigger `rollup_parent_progress` (round(100 · done / total); a started goal turns in progress).
/// Used to update the goal on screen the moment a milestone is ticked, before the trigger's row arrives. Pure.
enum GoalRollup {
    static func progress(children: [Item]) -> Int? {
        guard !children.isEmpty else { return nil }
        let done = children.filter(\.isDone).count
        return Int((100.0 * Double(done) / Double(children.count)).rounded())
    }

    /// The parent after its milestones changed (unchanged when it has none).
    static func parent(_ parent: Item, children: [Item]) -> Item {
        guard let p = progress(children: children) else { return parent }
        var out = parent
        out.progress = p
        if out.status != "done", children.contains(where: \.isDone) { out.status = "in_progress" }
        return out
    }
}
