import Foundation
import Observation

/// "Skip or push today?" from the existing readiness score (HRV, resting HR, sleep, training load).
enum SkipOrPush {
    static func verdict(_ readiness: Int?) -> (label: String, status: Summaries.Status)? {
        guard let r = readiness else { return nil }
        switch r {
        case 70...: return ("Go hard today", .good)   // "Push" is the split name (Push day), so effort uses other words
        case 50..<70: return ("Train light today", .behind)
        default: return ("Rest or recover today", .overdue)
        }
    }
}

/// Notices new PRs from the existing Hevy analysis, once each.
enum PRWatcher {
    private static let key = "life.seenPRs"

    static func id(_ pr: PRRecord) -> String { "\(pr.title)|\(Int(pr.date.timeIntervalSince1970))" }

    /// PRs not seen before. The first run marks everything as seen (no backlog of celebrations).
    static func newPRs(_ prs: [PRRecord], seen: Set<String>?, now: Date = Date()) -> [PRRecord] {
        guard let seen else { return [] }
        return prs.filter { !seen.contains(id($0)) && now.timeIntervalSince($0.date) < 7 * 86_400 }
    }

    static func check(_ prs: [PRRecord]) -> [PRRecord] {
        let stored = UserDefaults.standard.stringArray(forKey: key).map(Set.init)
        let fresh = newPRs(prs, seen: stored)
        UserDefaults.standard.set(Array((stored ?? []).union(prs.map(id))), forKey: key)
        return fresh
    }
}

/// Daily nutrition targets live in the Nutrition area's config: {"targets": {"water_ml": 2500, "protein_g": 150, "calories": 2400},
/// "supplements": ["Creatine", "Vitamin D"]}.
enum Nutrition {
    struct Target: Equatable, Sendable, Identifiable {
        var id: String { metric }
        var metric: String
        var label: String
        var unit: String
        var goal: Double
        var today: Double
        var progress: Double { goal > 0 ? min(1, today / goal) : 0 }

        /// Water (stored in ml) in fl oz when imperial is on, rounded to whole ounces; other targets unchanged.
        func inDisplayUnits(imperial: Bool) -> Target {
            guard WaterUnits.isMl(unit), imperial else { return self }
            var t = self
            t.unit = WaterUnits.unit(imperial: true)
            t.goal = WaterUnits.display(ml: goal, imperial: true).rounded()
            t.today = WaterUnits.display(ml: today, imperial: true).rounded()
            return t
        }
    }

    static let defaults: [(String, String, String, Double)] = [
        ("water_ml", "Water", "ml", 2500), ("protein_g", "Protein", "g", 140), ("calories", "Calories", "kcal", 2400),
    ]

    static func targets(config: JSONValue, metrics: [Metric], now: Date = Date(), calendar: Calendar = .current) -> [Target] {
        defaults.map { metric, label, unit, fallback in
            let goal = config["targets"]?[metric]?.double ?? fallback
            let today = metrics.filter { $0.name == metric && calendar.isDate($0.recordedAt, inSameDayAs: now) }.map(\.value).reduce(0, +)
            return Target(metric: metric, label: label, unit: unit, goal: goal, today: today)
        }
    }

    static func supplements(config: JSONValue) -> [String] {
        config["supplements"]?.array.compactMap(\.string) ?? []
    }

    /// Supplements already logged today (logs with data.supplement).
    static func takenToday(_ logs: [LogEntry], now: Date = Date(), calendar: Calendar = .current) -> Set<String> {
        Set(logs.filter { calendar.isDate($0.loggedAt, inSameDayAs: now) }.compactMap { $0.data["supplement"]?.string })
    }
}

struct Measurement: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var type: String
    var value: Double
    var unit: String
    var recordedAt: Date
    var photoPath: String?
}

/// Body measurements + progress photos. Photos stay on this device unless you turn on cloud backup
/// (then they go to the private "photos" bucket, shown through signed URLs only).
@Observable
@MainActor
final class MeasurementStore {
    private(set) var measurements: [Measurement] = []
    private var client: SupabaseClient?
    private var signed: [String: (URL, Date)] = [:]
    /// On-device by default; cloud backup is opt-in. An explicit earlier choice is kept.
    var photosOnDevice: Bool = UserDefaults.standard.object(forKey: "measurements.photosOnDevice") as? Bool ?? true {
        didSet { UserDefaults.standard.set(photosOnDevice, forKey: "measurements.photosOnDevice") }
    }
    private var localPhotos: [String: String] = UserDefaults.standard.dictionary(forKey: "measurements.localPhotos") as? [String: String] ?? [:]
    var lastError: String?

    func connect(_ client: SupabaseClient?) async {
        self.client = client
        await reload()
    }

    func reload() async {
        guard let client else { measurements = []; return }
        // Offline: keep what's shown.
        if let list: [Measurement] = try? await LifeRepository(client: client).get("body_measurements", ["select": "id,type,value,unit,recorded_at,photo_path", "order": "recorded_at.desc", "limit": "500"]), self.client === client { measurements = list }
    }

    var types: [String] { Array(Set(measurements.map(\.type))).sorted() }

    @discardableResult
    func add(type: String, value: Double, unit: String, photo: Data?, at date: Date? = nil) async -> Bool {
        guard let client else { return false }
        var path: String?
        var localName: String?
        if let photo {
            let name = UUID().uuidString.lowercased() + ".jpg"
            if photosOnDevice {
                if Self.saveLocal(photo, name: name) { localName = name }
            } else if let uid = await client.userId {
                path = "\(uid)/\(name)"
                do { try await client.upload(bucket: "photos", path: path!, data: photo, contentType: "image/jpeg") } catch {
                    lastError = "Couldn't upload the photo. Nothing was saved; try again."   // don't save the value without its photo
                    return false
                }
            }
        }
        struct Recorded: Decodable { struct M: Decodable { var id: UUID }; var measurement: M }
        var ok = false
        do {
            let r: Recorded = try await LifeRepository(client: client).rpc("ai_log_measurement", [
                "p_type": .string(type), "p_value": .number(value), "p_unit": .string(unit), "p_recorded_at": .of(date), "p_photo_path": .of(path),
            ])
            if let localName {
                localPhotos[r.measurement.id.uuidString] = localName
                UserDefaults.standard.set(localPhotos, forKey: "measurements.localPhotos")
            }
            lastError = nil
            ok = true
        } catch {
            lastError = PlainError.message(error)
            // Don't leave an orphaned photo behind.
            if let path { try? await client.removeObject(bucket: "photos", path: path) }
            if let localName { try? FileManager.default.removeItem(at: Self.localURL(localName)) }
        }
        await reload()
        return ok
    }

    func delete(_ m: Measurement) async {
        guard let client else { return }
        // Delete the row first: if that fails, the measurement must keep its photo (and the user is told).
        do {
            try await LifeRepository(client: client).delete("body_measurements", id: m.id)
            lastError = nil
        } catch {
            lastError = "Couldn't delete it. Check your connection."
            return
        }
        if let p = m.photoPath { try? await client.removeObject(bucket: "photos", path: p) }
        if let name = localPhotos.removeValue(forKey: m.id.uuidString) {
            try? FileManager.default.removeItem(at: Self.localURL(name))
            UserDefaults.standard.set(localPhotos, forKey: "measurements.localPhotos")
        }
        await reload()
    }

    /// A URL to show the photo: a local file, or a fresh signed URL (cached for ~50 minutes).
    func photoURL(_ m: Measurement) async -> URL? {
        if let name = localPhotos[m.id.uuidString] { return Self.localURL(name) }
        guard let path = m.photoPath, let client else { return nil }
        if let (url, at) = signed[path], Date().timeIntervalSince(at) < 3000 { return url }
        guard let url = try? await client.signedURL(bucket: "photos", path: path) else { return nil }
        signed[path] = (url, Date())
        return url
    }

    private static func localURL(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("progress-photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    private static func saveLocal(_ data: Data, name: String) -> Bool {
        #if os(iOS)
        return (try? data.write(to: localURL(name), options: [.atomic, .completeFileProtection])) != nil
        #else
        return (try? data.write(to: localURL(name), options: [.atomic])) != nil
        #endif
    }
}

/// Latest reading per Apple Health signal, and whether it's recent enough to show as current.
/// Combines the on-device snapshot (last 60 days) with what's stored in the Health area, so an
/// old last reading still shows its date after it falls out of the HealthKit query window.
enum HealthStatus {
    struct Signal: Identifiable, Hashable {
        var id: String { metric }
        let metric: String        // stored metric name, e.g. "hrv"
        let name: String          // display name, e.g. "HRV"
        let latestDate: Date?
        let latestValue: Double?  // in the stored unit (kg for bodyweight)
        let isFresh: Bool
    }

    /// (metric name, key path into the HealthKit snapshot, days a reading stays current).
    static let tracked: [(String, KeyPath<HealthData, [DailyMetric]>, Int)] = [
        ("sleep_hours", \.sleepHours, 2), ("steps", \.steps, 2), ("active_energy", \.activeEnergy, 2),
        ("resting_hr", \.restingHr, 2), ("hrv", \.hrv, 2), ("bodyweight", \.bodyMassKg, 7),
    ]

    static func signals(health: HealthData, stored: [Metric], now: Date = Date(), calendar: Calendar = .current) -> [Signal] {
        tracked.map { metric, path, days in
            var date: Date? = nil
            var value: Double? = nil
            if let l = health[keyPath: path].latest { date = l.date; value = l.value }
            if let m = stored.filter({ $0.name == metric }).max(by: { $0.recordedAt < $1.recordedAt }), m.recordedAt > (date ?? .distantPast) {
                date = m.recordedAt; value = m.value
            }
            return Signal(metric: metric, name: MetricNames.name(metric), latestDate: date, latestValue: value,
                          isFresh: isFresh(date, days: days, now: now, calendar: calendar))
        }
    }

    /// A reading from today or the last `days` calendar days.
    static func isFresh(_ date: Date?, days: Int, now: Date, calendar: Calendar) -> Bool {
        guard let date else { return false }
        let cutoff = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? now
        return date >= cutoff
    }

    /// "Apple Health has no HRV, resting heart rate or active energy since Oct 29." for stale signals that once had data.
    static func staleLine(_ signals: [Signal]) -> String? {
        let stale = signals.filter { !$0.isFresh && $0.latestDate != nil && $0.metric != "bodyweight" }
        guard let newest = stale.compactMap(\.latestDate).max() else { return nil }
        let words = stale.map { $0.name == $0.name.uppercased() ? $0.name : $0.name.lowercased() }
        let names = words.count > 1 ? words.dropLast().joined(separator: ", ") + " or " + words[words.count - 1] : words[0]
        return "Apple Health has no \(names) since \(newest.formatted(.dateTime.month(.abbreviated).day()))."
    }
}

/// Length and weight conversions for measurements (so "change since last time" works across cm and in).
enum MeasurementUnits {
    static func convert(_ v: Double, from: String, to: String) -> Double? {
        let f = from.lowercased(), t = to.lowercased()
        if f == t { return v }
        switch (f, t) {
        case ("cm", "in"): return v / 2.54
        case ("in", "cm"): return v * 2.54
        case ("kg", "lb"): return v * Fmt.kgToLb
        case ("lb", "kg"): return v / Fmt.kgToLb
        default: return nil
        }
    }

    /// Units offered for a type: lengths for tape measurements, weight for weight, % for body fat.
    static func choices(_ type: String) -> [String] {
        switch type {
        case "body_fat": return ["%"]
        case "weight": return ["lb", "kg"]
        default: return ["in", "cm"]
        }
    }

    /// Fits width × height inside `maxLong` on the long side (never enlarges); whole pixels.
    static func scaledSize(width: Double, height: Double, maxLong: Double) -> (width: Double, height: Double) {
        let long = max(width, height)
        guard long > 0, width > 0, height > 0, maxLong > 0 else { return (0, 0) }
        let scale = min(1, maxLong / long)
        return (max(1, (width * scale).rounded()), max(1, (height * scale).rounded()))
    }

    /// Default unit for a measurement type in the user's units.
    static func defaultUnit(_ type: String, lbs: Bool) -> String {
        switch type {
        case "body_fat": return "%"
        case "weight": return lbs ? "lb" : "kg"
        default: return lbs ? "in" : "cm"
        }
    }
}
