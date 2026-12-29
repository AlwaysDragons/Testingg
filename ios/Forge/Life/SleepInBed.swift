import Foundation
import HealthKit
import Observation

/// Sleep fallback: when a night has no "asleep" samples (no Apple Watch, iPhone Bedtime only writes
/// "in bed"), use time in bed for that night, labelled "(time in bed)". It is shown on the Health page
/// only. It is never written to the database or fed to the readiness score: time in bed isn't sleep.
/// Reads HealthKit itself with the sleep permission the existing `HealthKitManager` already asks for,
/// so that manager stays untouched.
/// Which night a sleep sample belongs to. A night is keyed to the day you wake up, and the day turns over
/// at 6 pm (as Apple Health's sleep day does): a segment that ends at 11:50 pm (you woke briefly before
/// midnight) belongs to the same night as the one that ends at 7 am, instead of being split onto yesterday.
enum SleepNight {
    static let eveningCutoffHours = 6

    static func wakeDay(end: Date, calendar: Calendar = .current) -> Date {
        let shifted = calendar.date(byAdding: .hour, value: eveningCutoffHours, to: end) ?? end
        return calendar.startOfDay(for: shifted)
    }
}

enum SleepInBed {
    enum Kind: Hashable { case asleep, inBed, other }

    /// One sleep sample, independent of HealthKit (so the selection is testable).
    struct Sample: Hashable {
        let start: Date
        let end: Date
        let kind: Kind
        let source: String
    }

    /// Nights (keyed to the wake-up day) with time in bed but no asleep data. Same rules as the
    /// existing asleep calculation: best single source per night (no iPhone + Watch double count),
    /// nights of half an hour or less dropped. Overlapping samples from one source count once.
    static func fallbackNights(_ samples: [Sample], calendar: Calendar = .current) -> [DailyMetric] {
        var asleepNights: Set<Date> = []
        var inBed: [Date: [String: [(Date, Date)]]] = [:]
        for s in samples where s.end > s.start {
            let night = SleepNight.wakeDay(end: s.end, calendar: calendar)
            switch s.kind {
            case .asleep: asleepNights.insert(night)
            case .inBed: inBed[night, default: [:]][s.source, default: []].append((s.start, s.end))
            case .other: break
            }
        }
        return inBed.compactMap { night, sources -> DailyMetric? in
            guard !asleepNights.contains(night) else { return nil }
            guard let best = sources.values.map(unionHours).max(), best > 0.5 else { return nil }
            return DailyMetric(date: night, value: best)
        }
        .sorted { $0.date < $1.date }
    }

    /// Total hours covered by the intervals, overlaps counted once.
    static func unionHours(_ intervals: [(Date, Date)]) -> Double {
        var total: TimeInterval = 0
        var current: (Date, Date)?
        for i in intervals.sorted(by: { $0.0 < $1.0 }) {
            if let c = current, i.0 <= c.1 {
                current = (c.0, max(c.1, i.1))
            } else {
                if let c = current { total += c.1.timeIntervalSince(c.0) }
                current = i
            }
        }
        if let c = current { total += c.1.timeIntervalSince(c.0) }
        return total / 3600
    }

    /// The health snapshot for display: asleep nights as read, plus in-bed nights that have no asleep data.
    static func displayHealth(_ health: HealthData, fallback: [DailyMetric], calendar: Calendar = .current) -> HealthData {
        let asleepDays = Set(health.sleepHours.map { calendar.startOfDay(for: $0.date) })
        let extra = fallback.filter { !asleepDays.contains(calendar.startOfDay(for: $0.date)) }
        guard !extra.isEmpty else { return health }
        var h = health
        h.sleepHours = (health.sleepHours + extra).sorted { $0.date < $1.date }
        return h
    }

    /// True when the sleep signal's reading is a time-in-bed night (label it "(time in bed)").
    static func isTimeInBed(_ s: HealthStatus.Signal, health: HealthData, fallback: [DailyMetric], calendar: Calendar = .current) -> Bool {
        guard s.metric == "sleep_hours", let d = s.latestDate else { return false }
        let day = calendar.startOfDay(for: d)
        if health.sleepHours.contains(where: { calendar.startOfDay(for: $0.date) == day }) { return false }
        return fallback.contains { calendar.startOfDay(for: $0.date) == day }
    }

    static let label = "(time in bed)"
}

/// Loads the in-bed fallback nights from HealthKit. Reloaded after every Apple Health sync.
@MainActor
@Observable
final class SleepInBedStore {
    static let shared = SleepInBedStore()

    private(set) var nights: [DailyMetric] = []
    private let store = HKHealthStore()

    func reload(days: Int = 60) async {
        guard HKHealthStore.isHealthDataAvailable(),
              let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return }
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: Date())) ?? Date()
        let predicate = HKQuery.predicateForSamples(withStart: start, end: Date())
        let samples: [SleepInBed.Sample] = await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, s, _ in
                let list = (s as? [HKCategorySample]) ?? []
                cont.resume(returning: list.map {
                    SleepInBed.Sample(start: $0.startDate, end: $0.endDate, kind: Self.kind($0.value),
                                      source: $0.sourceRevision.source.bundleIdentifier)
                })
            }
            store.execute(q)
        }
        nights = SleepInBed.fallbackNights(samples, calendar: cal)
    }

    nonisolated private static func kind(_ value: Int) -> SleepInBed.Kind {
        switch value {
        case HKCategoryValueSleepAnalysis.inBed.rawValue: return .inBed
        case HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue, HKCategoryValueSleepAnalysis.asleepCore.rawValue,
             HKCategoryValueSleepAnalysis.asleepDeep.rawValue, HKCategoryValueSleepAnalysis.asleepREM.rawValue:
            return .asleep
        default: return .other
        }
    }
}
