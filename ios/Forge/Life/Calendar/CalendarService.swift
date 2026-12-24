import EventKit
import CoreGraphics
import Foundation
import Observation

/// Calendar events for the Today timeline (EventKit, on-device only). You choose which calendars show.
/// Writes happen only after you approve a plan (time blocking).
@Observable
@MainActor
final class CalendarService {
    @ObservationIgnored private let eventStore = EKEventStore()
    private(set) var authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    private(set) var calendars: [EKCalendar] = []
    private(set) var today: [CalEvent] = []
    /// Calendar ids hidden from Today (all calendars show by default).
    private(set) var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey: Keys.hidden) ?? [])
    /// Where approved time blocks are written (default: the system default calendar).
    var blockCalendarId: String? = UserDefaults.standard.string(forKey: Keys.blocks) {
        didSet { UserDefaults.standard.set(blockCalendarId, forKey: Keys.blocks) }
    }
    var lastError: String?

    private enum Keys {
        static let hidden = "calendar.hidden"
        static let blocks = "calendar.blocks"
    }

    @ObservationIgnored private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: eventStore, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        reload()
    }

    func requestAccess() async -> Bool {
        do { authorized = try await eventStore.requestFullAccessToEvents() } catch { authorized = false; lastError = error.localizedDescription }
        reload()
        return authorized
    }

    func reload(day: Date = Date()) {
        authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        guard authorized else { calendars = []; today = []; return }
        calendars = eventStore.calendars(for: .event).sorted { $0.title < $1.title }
        let shown = calendars.filter { !hidden.contains($0.calendarIdentifier) }
        guard !shown.isEmpty else { today = []; return }
        let start = Calendar.current.startOfDay(for: day)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: shown)
        today = eventStore.events(matching: predicate).sorted { $0.startDate < $1.startDate }.map { e in
            // Occurrences of a repeating event share an identifier; the start time keeps list ids unique.
            CalEvent(id: (e.eventIdentifier ?? UUID().uuidString) + "@\(Int(e.startDate.timeIntervalSince1970))", title: e.title ?? "Event", start: e.startDate, end: e.endDate,
                     isAllDay: e.isAllDay, calendarTitle: e.calendar?.title ?? "", colorHex: Self.hex(e.calendar?.cgColor))
        }
    }

    /// The calendar's own color as "#RRGGBB" (nil if it isn't plain RGB).
    private static func hex(_ c: CGColor?) -> String? {
        guard let comps = c?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components,
              comps.count >= 3 else { return nil }
        return RGB(red: Double(comps[0]), green: Double(comps[1]), blue: Double(comps[2])).hex
    }

    func isShown(_ c: EKCalendar) -> Bool { !hidden.contains(c.calendarIdentifier) }

    func setShown(_ c: EKCalendar, _ shown: Bool) {
        if shown { hidden.remove(c.calendarIdentifier) } else { hidden.insert(c.calendarIdentifier) }
        UserDefaults.standard.set(Array(hidden), forKey: Keys.hidden)
        reload()
    }

    var writableCalendars: [EKCalendar] { calendars.filter(\.allowsContentModifications) }

    /// Writes approved time blocks as events. Returns how many were added.
    @discardableResult
    func add(blocks: [TimeBlockPlan.Block]) -> Int {
        guard authorized else { return 0 }
        let target = blockCalendarId.flatMap { eventStore.calendar(withIdentifier: $0) } ?? eventStore.defaultCalendarForNewEvents
        var added = 0
        for b in blocks {
            guard let start = LifeCoding.parse(b.start), let end = LifeCoding.parse(b.end), end > start else { continue }
            let e = EKEvent(eventStore: eventStore)
            e.title = b.title
            e.startDate = start
            e.endDate = end
            e.calendar = target
            e.notes = "Planned with Forge"
            do { try eventStore.save(e, span: .thisEvent, commit: false); added += 1 } catch { lastError = error.localizedDescription }
        }
        if added > 0 {
            do { try eventStore.commit() } catch { lastError = error.localizedDescription; eventStore.reset(); added = 0 }
        }
        reload()
        return added
    }
}

/// A drafted day plan (time blocks), returned by the `plan_day` task.
struct TimeBlockPlan: Codable, Equatable, Sendable {
    struct Block: Codable, Equatable, Sendable, Hashable { var title: String; var start: String; var end: String; var itemId: String? }
    var blocks: [Block]
    var note: String?
}
