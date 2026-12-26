import Foundation

/// What a carrier's tracking API says about one package.
struct CarrierUpdate: Equatable, Sendable {
    var status: PackageStatus?
    var statusDate: Date?
    var detail: String?
    var eta: Date?
    var deliveredAt: Date?
    var events: [TrackedOrder.Event] = []
}

enum CarrierTrackingError: LocalizedError, Equatable {
    case notSetUp
    case auth
    case notFound
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .notSetUp: return "Add your USPS consumer key and secret in Settings → Orders."
        case .auth: return "USPS didn't accept your consumer key and secret."
        case .notFound: return "USPS has no record of that number yet."
        case .http(let c): return "USPS tracking failed (\(c))."
        }
    }
}

/// A live tracking source for one carrier. Add a type and list it in `CarrierTrackers.all` to support more.
@MainActor
protocol CarrierTracker {
    var carrier: PackageCarrier { get }
    /// Ready to call (keys saved, etc.).
    var isConfigured: Bool { get }
    func track(_ number: String) async throws -> CarrierUpdate
}

@MainActor
enum CarrierTrackers {
    static var all: [any CarrierTracker] { [USPSTracker.shared] }
    static func tracker(for c: PackageCarrier) -> (any CarrierTracker)? { all.first { $0.carrier == c && $0.isConfigured } }
}

/// Public tracking pages (no keys), for carriers without a free API and as the "Track" button everywhere.
enum CarrierLinks {
    static func url(carrier: PackageCarrier, tracking: String?, orderNumber: String?) -> URL? {
        let t = tracking.map(TrackingNumbers.normalize)?.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        switch carrier {
        case .usps: return t.flatMap { URL(string: "https://tools.usps.com/go/TrackConfirmAction?tLabels=\($0)") }
        case .ups: return t.flatMap { URL(string: "https://www.ups.com/track?tracknum=\($0)") }
        case .fedex: return t.flatMap { URL(string: "https://www.fedex.com/fedextrack/?trknbr=\($0)") }
        case .dhl: return t.flatMap { URL(string: "https://www.dhl.com/us-en/home/tracking.html?tracking-id=\($0)") }
        case .amazon:
            if let o = orderNumber?.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-"))) {
                return URL(string: "https://www.amazon.com/gp/your-account/order-details?orderID=\(o)")
            }
            return URL(string: "https://www.amazon.com/gp/css/order-history")
        case .other, .unknown: return nil
        }
    }
}

// MARK: - USPS

/// USPS Tracking API v3 (apis.usps.com) with your own free consumer key + secret from developer.usps.com
/// (Keychain, this phone only; never logged). OAuth client credentials; the token is kept in memory.
@MainActor
final class USPSTracker: CarrierTracker {
    static let shared = USPSTracker()
    static let keyAccount = "usps.consumerKey"
    static let secretAccount = "usps.consumerSecret"
    static let base = "https://apis.usps.com"

    let carrier = PackageCarrier.usps
    private var token: String?
    private var tokenExpiry = Date.distantPast

    var consumerKey: String { Keychain.get(Self.keyAccount) }
    var isConfigured: Bool { !consumerKey.isEmpty && !Keychain.get(Self.secretAccount).isEmpty }

    func save(key: String, secret: String) {
        Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: Self.keyAccount)
        Keychain.set(secret.trimmingCharacters(in: .whitespacesAndNewlines), for: Self.secretAccount)
        token = nil
    }

    func clear() {
        Keychain.set("", for: Self.keyAccount)
        Keychain.set("", for: Self.secretAccount)
        token = nil
    }

    /// Settings → "Test": gets a token, nothing else. A short line for the row.
    func verify() async -> String {
        token = nil
        do { _ = try await accessToken(); return "Connected to USPS" } catch let e as CarrierTrackingError {
            return e.errorDescription ?? "USPS sign-in failed"
        } catch { return "Couldn't reach USPS" }
    }

    private func accessToken() async throws -> String {
        if let token, tokenExpiry > Date().addingTimeInterval(60) { return token }
        let key = consumerKey, secret = Keychain.get(Self.secretAccount)
        guard !key.isEmpty, !secret.isEmpty, let url = URL(string: Self.base + "/oauth2/v3/token") else { throw CarrierTrackingError.notSetUp }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["grant_type": "client_credentials", "client_id": key, "client_secret": secret])
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw code == 400 || code == 401 || code == 403 ? CarrierTrackingError.auth : CarrierTrackingError.http(code) }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any], let t = obj["access_token"] as? String else {
            throw CarrierTrackingError.auth
        }
        let seconds = (obj["expires_in"] as? Double) ?? Double(obj["expires_in"] as? String ?? "") ?? 3600
        token = t
        tokenExpiry = Date().addingTimeInterval(seconds)
        return t
    }

    func track(_ number: String) async throws -> CarrierUpdate {
        try await track(number, retried: false)
    }

    private func track(_ number: String, retried: Bool) async throws -> CarrierUpdate {
        let n = TrackingNumbers.normalize(number)
        guard let url = URL(string: Self.base + "/tracking/v3/tracking/\(n)?expand=DETAIL") else { throw CarrierTrackingError.notFound }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("Bearer " + (try await accessToken()), forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401, !retried { token = nil; return try await track(number, retried: true) }
        if code == 404 { throw CarrierTrackingError.notFound }
        guard (200..<300).contains(code) else { throw CarrierTrackingError.http(code) }
        guard let update = USPSMapping.update(from: data) else { throw CarrierTrackingError.notFound }
        return update
    }
}

/// USPS v3 tracking JSON → our statuses. Tolerant: every field is optional, camelCase or not. Pure.
enum USPSMapping {
    static func update(from data: Data) -> CarrierUpdate? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // Some responses wrap the package ("trackingResults"/"trackResults").
        if obj["trackingEvents"] == nil, obj["statusCategory"] == nil,
           let inner = (obj["trackingResults"] as? [[String: Any]])?.first ?? (obj["trackResults"] as? [[String: Any]])?.first {
            return update(from: inner)
        }
        return update(from: obj)
    }

    static func update(from obj: [String: Any]) -> CarrierUpdate? {
        func s(_ d: [String: Any], _ k: String) -> String? {
            let v = (d[k] ?? d[k.prefix(1).uppercased() + k.dropFirst()]) as? String
            return v.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        }
        let rawEvents = (obj["trackingEvents"] as? [[String: Any]]) ?? (obj["TrackingEvents"] as? [[String: Any]]) ?? []
        let events: [TrackedOrder.Event] = rawEvents.compactMap { e in
            guard let date = (s(e, "GMTTimestamp") ?? s(e, "gmtTimestamp")).flatMap(parseDate) ?? s(e, "eventTimestamp").flatMap(parseDate) else { return nil }
            let type = s(e, "eventType") ?? ""
            let st = status(category: nil, eventType: type, eventCode: s(e, "eventCode")) ?? .shipped
            let place = [s(e, "eventCity"), s(e, "eventState")].compactMap { $0?.capitalized(with: nil) }.joined(separator: ", ")
            let text = [type.isEmpty ? st.title : type, place].filter { !$0.isEmpty }.joined(separator: " · ")
            return TrackedOrder.Event(date: date, status: st, text: String(text.prefix(160)))
        }
        let newest = events.max { $0.date < $1.date }
        let category = s(obj, "statusCategory")
        let statusText = s(obj, "status")
        guard category != nil || statusText != nil || !events.isEmpty else { return nil }
        var u = CarrierUpdate()
        u.status = status(category: category, eventType: statusText, eventCode: nil) ?? newest?.status
        u.statusDate = newest?.date
        u.detail = statusText ?? s(obj, "statusSummary")
        u.eta = (s(obj, "expectedDeliveryTimeStamp") ?? s(obj, "expectedDeliveryDate") ?? s(obj, "predictedDeliveryDate")).flatMap(parseDate)
        if u.status == .delivered { u.deliveredAt = events.first(where: { $0.status == .delivered }).map(\.date) ?? newest?.date }
        u.events = events
        return u
    }

    /// statusCategory ("Delivered", "Out for Delivery", "In Transit", "Accepted", "Pre-Shipment", "Alert",
    /// "Available for Pickup", "Return to Sender", "Delivery Attempt") or the event text / code.
    static func status(category: String?, eventType: String?, eventCode: String?) -> PackageStatus? {
        if let code = eventCode?.uppercased() {
            if code == "01" { return .delivered }
            if code == "OF" { return .outForDelivery }
        }
        for raw in [category, eventType].compactMap({ $0?.lowercased() }) {
            if raw.contains("out for delivery") { return .outForDelivery }
            if raw.contains("delivery attempt") || raw.contains("notice left") || raw.contains("alert") || raw.contains("return to sender")
                || raw.contains("available for pickup") || raw.contains("undeliverable") || raw.contains("missed") || raw.contains("exception") {
                return .exception
            }
            if raw.hasPrefix("delivered") || raw.contains(", delivered") || raw == "delivered" { return .delivered }
            if raw.contains("pre-shipment") || raw.contains("label created") || raw.contains("shipping label") || raw.contains("pre shipment") {
                return .processing
            }
            if raw.contains("in transit") || raw.contains("accepted") || raw.contains("arrived") || raw.contains("departed")
                || raw.contains("processed") || raw.contains("picked up") || raw.contains("transit") || raw.contains("moving") {
                return .shipped
            }
        }
        return nil
    }

    /// "2026-12-24T14:05:00Z", "2026-12-24T14:05:00.000-06:00" or a zoneless local "2026-12-24T14:05:00" / "2026-12-24".
    static func parseDate(_ s: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for f in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss"] {
            df.dateFormat = f
            if let d = df.date(from: s) { return d }
        }
        return OrderAI.day(s)
    }
}
