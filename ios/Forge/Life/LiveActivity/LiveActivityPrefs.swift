import Foundation

/// The kinds of Live Activity Forge can show, each with its own switch in Settings → Live Activities.
enum LiveActivityKind: String, CaseIterable, Identifiable, Sendable {
    case shift, packages, routeDay, lawnJob, nextEvent, focus, workout

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shift: return "YMCA shift"
        case .packages: return "Packages"
        case .routeDay: return "Lawn Bros route day"
        case .lawnJob: return "Lawn Bros job"
        case .nextEvent: return "Next up"
        case .focus: return "Focus timer"
        case .workout: return "Workouts"
        }
    }

    var detail: String {
        switch self {
        case .shift: return "Time left and pay so far, from 30 minutes before a shift"
        case .packages: return "The package out for delivery or due today"
        case .routeDay: return "Next stop, jobs done and earned today, once you start a route"
        case .lawnJob: return "Customer, time on the job and the next job, while a job timer runs"
        case .nextEvent: return "Your next event or reminder, from an hour before it starts"
        case .focus: return "Time left in a focus session"
        case .workout: return "Next set, rest timer and Log set"
        }
    }

    var symbol: String {
        switch self {
        case .shift: return "figure.pool.swim"
        case .packages: return "shippingbox"
        case .routeDay: return "leaf"
        case .lawnJob: return "timer"
        case .nextEvent: return "calendar"
        case .focus: return "timer"
        case .workout: return "dumbbell"
        }
    }

    /// Everything is on until you turn it off, except the event countdown (opt-in).
    var defaultOn: Bool { self != .nextEvent }
}

/// Per-type switches, saved on this phone only (Live Activities are per device).
enum LiveActivityPrefs {
    static func key(_ kind: LiveActivityKind) -> String { "liveActivity." + kind.rawValue }

    static func isOn(_ kind: LiveActivityKind, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key(kind)) as? Bool ?? kind.defaultOn
    }

    static func set(_ kind: LiveActivityKind, _ on: Bool, defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: key(kind))
    }

    /// Start the Lawn Bros job card when a job is marked In progress (new, so off until turned on).
    static let lawnJobAutoStartKey = "liveActivity.lawnJob.autoStart"

    static func lawnJobAutoStart(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: lawnJobAutoStartKey) as? Bool ?? false
    }

    static func setLawnJobAutoStart(_ on: Bool, defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: lawnJobAutoStartKey)
    }
}
