import XCTest
@testable import Forge

/// A goal's progress from its milestones, matching the database trigger.
final class GoalRollupTests: XCTestCase {
    private func item(_ status: String, parent: UUID? = nil, progress: Int = 0) -> Item {
        Item(id: UUID(), areaId: UUID(), parentId: parent, title: "x", status: status, progress: progress, priority: 0,
             dueDate: nil, recurrence: nil, tags: [], data: .emptyObject, completedAt: nil, createdAt: Date(), updatedAt: Date())
    }

    func testShareOfMilestonesDoneRounded() {
        let goal = item("not_started")
        let kids = [item("done", parent: goal.id), item("not_started", parent: goal.id), item("not_started", parent: goal.id)]
        XCTAssertEqual(GoalRollup.progress(children: kids), 33)
        let two = [item("done"), item("done"), item("not_started")]
        XCTAssertEqual(GoalRollup.progress(children: two), 67)
        XCTAssertEqual(GoalRollup.progress(children: [item("done"), item("blocked")]), 50)
        XCTAssertNil(GoalRollup.progress(children: []))
    }

    func testStartedGoalTurnsInProgressButDoneStaysDone() {
        let goal = item("not_started", progress: 0)
        let updated = GoalRollup.parent(goal, children: [item("done"), item("not_started")])
        XCTAssertEqual(updated.progress, 50)
        XCTAssertEqual(updated.status, "in_progress")
        let finished = GoalRollup.parent(item("done", progress: 100), children: [item("done"), item("not_started")])
        XCTAssertEqual(finished.status, "done")
        XCTAssertEqual(finished.progress, 50)
        // No milestones: untouched.
        XCTAssertEqual(GoalRollup.parent(goal, children: []), goal)
    }
}
