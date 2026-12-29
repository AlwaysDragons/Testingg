import EventKit
import Foundation
import Observation

/// YMCA paycheck estimates from shifts in the iPhone Calendar (on-device EventKit, read-only).
/// Calendar permission is asked through the existing `CalendarService.requestAccess()`; this store
/// only reads. Settings live in UserDefaults as JSON under `PaySettings.storageKey` (the same
/// storage `@AppStorage` uses), so the screen, the Home card and the widget all agree.
@Observable
@MainActor
final class PaycheckStore {
    static let shared = PaycheckStore()

    var settings: PaySettings {
        didSet {
            guard settings != oldValue else { return }
            UserDefaults.standard.set(settings.encoded, forKey: PaySettings.storageKey)
            reload()
        }
    }
    private(set) var authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    /// The paycheck that comes next (payday today or later).
    private(set) var next: PaycheckEstimate?
    /// The paycheck after it (the period being worked now: shifts so far + scheduled).
    private(set) var following: PaycheckEstimate?
    /// The last two paychecks, newest first.
    private(set) var recent: [PaycheckEstimate] = []
    /// Timed events in the read range that matched no job (for the keyword hint).
    private(set) var unmatchedCount = 0

    @ObservationIgnored private var observer: NSObjectProtocol?

    init() {
        settings = PaySettings.decode(UserDefaults.standard.string(forKey: PaySettings.storageKey) ?? "")
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: PayCalendar.store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        reload()
    }

    /// Rereads the four pay periods around now. Cheap; call on appear and after access changes.
    func reload(now: Date = Date()) {
        let wasAuthorized = authorized
        authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        if authorized && !wasAuthorized { PayCalendar.store.reset() }   // a store made before access was granted sees nothing
        guard authorized, let r = PayCalendar.estimates(settings: settings, now: now) else {
            next = nil; following = nil; recent = []; unmatchedCount = 0
            WidgetBridge.updatePaycheck(nil, weekendEarly: false)
            return
        }
        next = r.next
        following = r.following
        recent = r.recent
        unmatchedCount = r.unmatched
        WidgetBridge.updatePaycheck(r.next, weekendEarly: settings.weekendEarly)
    }

    func resetSettings() { settings = PaySettings() }
}

/// Reads shift events from EventKit and turns them into estimates. Shared by the store and the widget bridge.
@MainActor
enum PayCalendar {
    static let store = EKEventStore()

    struct Result {
        var next: PaycheckEstimate
        var following: PaycheckEstimate
        var recent: [PaycheckEstimate]
        var unmatched: Int
    }

    /// Timed and all-day events in [start, end) from the chosen calendar (or all event calendars).
    static func events(from start: Date, to end: Date, calendarId: String?) -> [PayEvent] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        var calendars: [EKCalendar]? = nil
        if let calendarId {
            guard let c = store.calendar(withIdentifier: calendarId) else { return [] }   // chosen calendar was deleted
            calendars = [c]
        }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        return store.events(matching: predicate).map { e in
            PayEvent(id: (e.eventIdentifier ?? UUID().uuidString) + "@\(Int(e.startDate.timeIntervalSince1970))",
                     title: e.title ?? "", start: e.startDate, end: e.endDate, isAllDay: e.isAllDay,
                     calendarId: e.calendar?.calendarIdentifier ?? "", calendarTitle: e.calendar?.title ?? "",
                     isFree: e.availability == .free, isCancelled: e.status == .canceled)
        }
    }

    /// The next paycheck, the one after, and the last two. Nil without Calendar access.
    static func estimates(settings: PaySettings, now: Date = Date(), calendar: Calendar = .current) -> Result? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let nextPeriod = PaycheckLogic.nextPaidPeriod(now: now, calendar: calendar)
        let periods = [nextPeriod.previous.previous, nextPeriod.previous, nextPeriod, nextPeriod.next]
        // EventKit returns events overlapping the range; shifts are kept by their start day.
        let raw = events(from: periods[0].start(calendar: calendar), to: periods[3].end(calendar: calendar), calendarId: settings.calendarId)
            .filter { e in periods.contains(PayPeriod(containing: e.start, calendar: calendar)) }
        let shifts = PaycheckLogic.shifts(raw, settings: settings)
        let est = periods.map { PaycheckLogic.estimate($0, shifts: shifts, settings: settings, calendar: calendar) }
        return Result(next: est[2], following: est[3], recent: [est[1], est[0]],
                      unmatched: PaycheckLogic.unmatched(raw, settings: settings).count)
    }
}
