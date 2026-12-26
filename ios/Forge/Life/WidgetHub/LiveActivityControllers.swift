import ActivityKit
import Foundation
import Observation
import UIKit

/// Starts the YMCA shift Live Activity while a shift from the YMCA pay settings is running, updates
/// "earned so far" whenever the app runs, and ends it when the shift ends. Started from the app only
/// (no push server): if Forge isn't opened or refreshed during a shift, it doesn't appear on its own.
@MainActor
final class ShiftActivityController {
    static let shared = ShiftActivityController()
    private var observer: NSObjectProtocol?

    /// Called on every snapshot write; also hooks the foreground so a shift that started while Forge was
    /// in the background shows up as soon as you open it.
    func refresh(_ shifts: [WidgetSnapshot.ShiftWindow], now: Date = Date()) {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    ShiftActivityController.shared.refresh(WidgetSnapshot.load()?.shifts ?? [])
                    await WidgetActionSync.shared.drain()
                }
            }
        }
        let running = Activity<ShiftActivityAttributes>.activities
            .filter { $0.activityState == .active || $0.activityState == .stale }
        // Settings → Live Activities → YMCA shift turned off: nothing on the Lock Screen.
        guard LiveActivityPrefs.isOn(.shift) else {
            Task { for a in running { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        // The shift on now, or one starting within the next 30 minutes (the card counts down to it).
        let current = shifts.first { $0.start.addingTimeInterval(-Self.lead) <= now && $0.end > now }
        // Keep one activity for that shift; end the rest: shifts that are over (also ones left running
        // when Forge was killed, ended here on the next launch), other shifts, and duplicates of this one.
        let keep = running.first { $0.attributes.shiftId == current?.id && $0.attributes.end > now }
        Task {
            for a in running where a.id != keep?.id {
                let last = ShiftActivityAttributes.ContentState(earned: a.attributes.pay, asOf: a.attributes.end)
                // A finished shift shows "Done" for 15 minutes after its end, then goes; anything else goes now.
                let finished = a.attributes.end <= now
                let policy: ActivityUIDismissalPolicy = finished ? .after(a.attributes.end.addingTimeInterval(15 * 60)) : .immediate
                await a.end(ActivityContent(state: last, staleDate: nil), dismissalPolicy: policy)
            }
        }
        guard let shift = current else { return }
        let state = ShiftActivityAttributes.ContentState(
            earned: ShiftEarnings.earned(pay: shift.pay, start: shift.start, end: shift.end, at: now), asOf: now)
        // Before the start the card redraws at the start (countdown → time left); during it, at the end ("Done").
        let content = ActivityContent(state: state, staleDate: now < shift.start ? shift.start : shift.end)
        if let existing = keep {
            Task { await existing.update(content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            let attrs = ShiftActivityAttributes(shiftId: shift.id, jobName: shift.jobName, start: shift.start, end: shift.end, pay: shift.pay)
            _ = try? Activity.request(attributes: attrs, content: content)
        }
    }

    /// How long before a shift its card appears.
    static let lead: TimeInterval = 30 * 60
}

/// The Lawn Bros job timer: start / stop from the job screen; stop also from the Live Activity.
/// Keeps the start time on this phone so the timer survives the app closing.
@Observable
@MainActor
final class LawnJobTimer {
    static let shared = LawnJobTimer()

    private(set) var jobId: String?
    private(set) var startedAt: Date?

    private enum Keys {
        static let job = "lawnbros.timer.job"
        static let started = "lawnbros.timer.started"
        static let last = "lawnbros.timer.last."   // + job id → seconds of the last timed run
    }

    init() {
        jobId = UserDefaults.standard.string(forKey: Keys.job)
        startedAt = UserDefaults.standard.object(forKey: Keys.started) as? Date
        if jobId == nil || startedAt == nil { jobId = nil; startedAt = nil }
    }

    func isRunning(_ job: String) -> Bool { jobId == job && startedAt != nil }

    /// Length of the last timed run of this job, if any.
    func lastDuration(_ job: String) -> TimeInterval? {
        let v = UserDefaults.standard.double(forKey: Keys.last + job)
        return v > 0 ? v : nil
    }

    func start(jobId id: String, customer: String, service: String, price: Double? = nil) async {
        if jobId != nil { await stop() }
        let now = Date()
        jobId = id
        startedAt = now
        UserDefaults.standard.set(id, forKey: Keys.job)
        UserDefaults.standard.set(now, forKey: Keys.started)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attrs = LawnJobActivityAttributes(jobId: id, customer: LawnBrosLogic.firstName(customer), service: service,
                                              price: LiveActivityFormat.jobPrice(price))
        _ = try? Activity.request(attributes: attrs, content: ActivityContent(state: LawnJobActivityAttributes.ContentState(startedAt: now), staleDate: nil))
    }

    /// Ends job Live Activities this phone isn't timing (Forge killed before a stop finished, or the timer was
    /// cleared) and duplicates of the running one. Called on every snapshot write, so on each launch too.
    func endOrphanedActivities() async {
        var keptRunning = false
        for a in Activity<LawnJobActivityAttributes>.activities {
            if !keptRunning, startedAt != nil, a.attributes.jobId == jobId, a.activityState == .active || a.activityState == .stale {
                keptRunning = true
                continue
            }
            await a.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// Stops the timer and returns how long it ran.
    @discardableResult
    func stop() async -> TimeInterval? {
        let elapsed = startedAt.map { Date().timeIntervalSince($0) }
        if let jobId, let elapsed { UserDefaults.standard.set(elapsed, forKey: Keys.last + jobId) }
        jobId = nil
        startedAt = nil
        UserDefaults.standard.removeObject(forKey: Keys.job)
        UserDefaults.standard.removeObject(forKey: Keys.started)
        for a in Activity<LawnJobActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
        return elapsed
    }
}
