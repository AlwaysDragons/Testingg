import SwiftUI

/// Overdue, This week and Later, kept apart. The Lawn Bros season plan used to put November tasks
/// under "13 more this week". Pure grouping on "YYYY-MM-DD" day strings (the season plan's format).
enum DueBuckets {
    enum Bucket: String, CaseIterable, Sendable {
        case overdue, thisWeek, later

        var title: String {
            switch self {
            case .overdue: return "Overdue"
            case .thisWeek: return "This week"
            case .later: return "Later"
            }
        }
    }

    /// Days ahead (after today) that still count as this week: today plus the next 6 days.
    static let weekDays = 6

    /// Before today: overdue. Today through 6 days ahead: this week. After that: later.
    static func bucket(day: String, today: String) -> Bucket {
        if day < today { return .overdue }
        return day <= LawnBrosLogic.addDays(today, weekDays) ? .thisWeek : .later
    }

    struct Groups<T>: Sendable where T: Sendable {
        var overdue: [T] = []
        var thisWeek: [T] = []
        var later: [T] = []

        func items(_ b: Bucket) -> [T] {
            switch b {
            case .overdue: return overdue
            case .thisWeek: return thisWeek
            case .later: return later
            }
        }
    }

    static func group<T: Sendable>(_ values: [T], day: (T) -> String, today: String) -> Groups<T> {
        var g = Groups<T>()
        for v in values.sorted(by: { day($0) < day($1) }) {
            switch bucket(day: day(v), today: today) {
            case .overdue: g.overdue.append(v)
            case .thisWeek: g.thisWeek.append(v)
            case .later: g.later.append(v)
            }
        }
        return g
    }

    /// Season-plan tasks to show: open ones, plus this week's done ones (so a check-off doesn't vanish).
    /// Overdue reaches back to Nov 1 (the plan's start) so nothing silently drops off; later is the next 3 weeks.
    static func seasonGroups(_ tasks: [LBSeasonTask], done: Set<String>, today: String) -> Groups<LBSeasonTask> {
        let horizon = LawnBrosLogic.addDays(today, weekDays + 21)
        let shown = tasks.filter { t in
            t.date >= "2026-11-01" && t.date <= horizon && (!done.contains(t.key) || (t.date >= today && t.date <= LawnBrosLogic.addDays(today, weekDays)))
        }
        return group(shown, day: \.date, today: today)
    }
}

/// The season plan as three sections (Overdue, This week, Later), for the Lawn Bros overview.
/// Rows are the Lawn Bros `LBTaskRow` (tap to check off, long-press for details).
struct SeasonPlanBucketSections: View {
    let groups: DueBuckets.Groups<LBSeasonTask>
    let accent: Color
    /// Rows shown per section before "N more".
    var limit = 6
    @State private var expanded: Set<DueBuckets.Bucket> = []

    var body: some View {
        ForEach(DueBuckets.Bucket.allCases, id: \.self) { b in
            let tasks = groups.items(b)
            if !tasks.isEmpty {
                Section {
                    ForEach(expanded.contains(b) ? tasks : Array(tasks.prefix(limit))) { LBTaskRow(task: $0, accent: accent) }
                    if tasks.count > limit && !expanded.contains(b) {
                        Button("\(tasks.count - limit) more \(b == .overdue ? "overdue" : b == .thisWeek ? "this week" : "later")") { expanded.insert(b) }
                            .font(DS.Typo.caption)
                    }
                } header: { SectionHeader(title: "Season plan · " + b.title.lowercased()) }
                .listRowBackground(DS.Palette.surface)
            }
        }
    }
}
