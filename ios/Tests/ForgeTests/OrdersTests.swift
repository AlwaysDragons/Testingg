import XCTest
@testable import Forge

/// Orders and packages: tracking number detection (and what must not count), status words, Claude JSON
/// validation, merging emails without duplicates, forward-only status, USPS mapping (fixture), the widget
/// summary and the assistant line. Pure functions only: no network, no Gmail, no Supabase.
@MainActor
final class OrdersTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// Saturday 2026-12-26 12:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_798_286_400)

    // MARK: Tracking numbers

    func testCarrierFromFormat() {
        XCTAssertEqual(TrackingNumbers.carrier(for: "1Z999AA10123456784"), .ups)
        XCTAssertEqual(TrackingNumbers.carrier(for: "1z999aa10123456784"), .ups)
        XCTAssertEqual(TrackingNumbers.carrier(for: "TBA123456789012"), .amazon)
        XCTAssertEqual(TrackingNumbers.carrier(for: "9400111899223197428490"), .usps)
        XCTAssertEqual(TrackingNumbers.carrier(for: "9205 5000 0000 0000 0000 00"), .usps)
        XCTAssertEqual(TrackingNumbers.carrier(for: "9361289878700317633795"), .usps)
        XCTAssertEqual(TrackingNumbers.carrier(for: "420902109400111899223197428490"), .usps)
        XCTAssertEqual(TrackingNumbers.carrier(for: "EA123456789US"), .usps)
        XCTAssertEqual(TrackingNumbers.carrier(for: "123456789012"), .fedex)
        XCTAssertEqual(TrackingNumbers.carrier(for: "123456789012345"), .fedex)
        XCTAssertEqual(TrackingNumbers.carrier(for: "JD014600006281166824"), .dhl)
        XCTAssertEqual(TrackingNumbers.carrier(for: "hello"), .unknown)
        XCTAssertEqual(TrackingNumbers.carrier(for: "205-555-1234"), .unknown)
        XCTAssertEqual(TrackingNumbers.carrier(for: "112-1234567-1234567"), .unknown)
    }

    func testZipPrefixIsStripped() {
        XCTAssertEqual(TrackingNumbers.stripZipPrefix("420902109400111899223197428490"), "9400111899223197428490")
        XCTAssertEqual(TrackingNumbers.stripZipPrefix("9400111899223197428490"), "9400111899223197428490")
    }

    func testFindsStrongFormatsAnywhere() {
        XCTAssertEqual(TrackingNumbers.find(in: "Your UPS tracking number is 1Z999AA10123456784."),
                       [.init(number: "1Z999AA10123456784", carrier: .ups)])
        XCTAssertEqual(TrackingNumbers.find(in: "Tracking ID: TBA123456789012"), [.init(number: "TBA123456789012", carrier: .amazon)])
        XCTAssertEqual(TrackingNumbers.find(in: "Track your package: 9400 1118 9922 3197 4284 90"),
                       [.init(number: "9400111899223197428490", carrier: .usps)])
        XCTAssertEqual(TrackingNumbers.find(in: "Scan 420902109400111899223197428490 here"),
                       [.init(number: "9400111899223197428490", carrier: .usps)])
    }

    func testBareDigitsNeedTrackingContext() {
        XCTAssertEqual(TrackingNumbers.find(in: "FedEx tracking number: 123456789012"), [.init(number: "123456789012", carrier: .fedex)])
        XCTAssertEqual(TrackingNumbers.find(in: "Tracking: 123456789012", hint: .fedex), [.init(number: "123456789012", carrier: .fedex)])
        XCTAssertEqual(TrackingNumbers.find(in: "USPS tracking 70191120000012345678"), [.init(number: "70191120000012345678", carrier: .usps)])
        // Same digits with no tracking words, or right after "order": not a package.
        XCTAssertTrue(TrackingNumbers.find(in: "Reference 123456789012 for your records").isEmpty)
        XCTAssertTrue(TrackingNumbers.find(in: "Order number 123456789012 has shipped").isEmpty)
    }

    func testPhoneNumbersOrderNumbersAndPricesAreNotTracking() {
        XCTAssertTrue(TrackingNumbers.find(in: "Call us at 1-800-555-1234 or (205) 555-0199").isEmpty)
        XCTAssertTrue(TrackingNumbers.find(in: "Questions? Call 2055550199 about tracking").isEmpty)
        XCTAssertTrue(TrackingNumbers.find(in: "Order #112-1234567-1234567 total $45.99").isEmpty)
        XCTAssertTrue(TrackingNumbers.find(in: "Your order 123456789012345 is here").isEmpty)
    }

    func testOrderNumbers() {
        XCTAssertEqual(TrackingNumbers.orderNumber(in: "Your Amazon.com order #112-1234567-1234567"), "112-1234567-1234567")
        XCTAssertEqual(TrackingNumbers.orderNumber(in: "Order #W123456789 confirmed"), "W123456789")
        XCTAssertEqual(TrackingNumbers.orderNumber(in: "Order number: 12345"), "12345")
        XCTAssertNil(TrackingNumbers.orderNumber(in: "Order confirmed"))
        XCTAssertNil(TrackingNumbers.orderNumber(in: "Order Total: $20.00"))
        XCTAssertNil(TrackingNumbers.orderNumber(in: "Your order now ships"))
    }

    // MARK: Status words

    func testStatusKeywords() {
        XCTAssertEqual(OrderEmailParser.status(in: "Your package has been delivered"), .delivered)
        XCTAssertEqual(OrderEmailParser.status(in: "Delivered: Your Amazon package"), .delivered)
        XCTAssertEqual(OrderEmailParser.status(in: "Out for delivery: AirPods Pro"), .outForDelivery)
        XCTAssertEqual(OrderEmailParser.status(in: "Your order has shipped"), .shipped)
        XCTAssertEqual(OrderEmailParser.status(in: "Your package is on its way"), .shipped)
        XCTAssertEqual(OrderEmailParser.status(in: "Order confirmed: thanks for your order"), .ordered)
        XCTAssertEqual(OrderEmailParser.status(in: "We're preparing your order"), .processing)
        XCTAssertEqual(OrderEmailParser.status(in: "Your delivery is delayed"), .exception)
        XCTAssertEqual(OrderEmailParser.status(in: "Your order has been cancelled"), .cancelled)
        XCTAssertNotEqual(OrderEmailParser.status(in: "It will be delivered by 8 pm Monday"), .delivered)
        XCTAssertEqual(OrderEmailParser.status(in: "Estimated delivery Friday. Your order has shipped"), .shipped)
        XCTAssertNil(OrderEmailParser.status(in: "Meeting notes from Tuesday"))
        // Past tense with "by" is still delivered; only the future "delivered by" phrasing is ignored.
        XCTAssertEqual(OrderEmailParser.status(in: "Your package was delivered by USPS at 2:14 PM"), .delivered)
        XCTAssertEqual(OrderEmailParser.status(in: "Your item has been delivered by the carrier"), .delivered)
        XCTAssertNotEqual(OrderEmailParser.status(in: "Arriving Tuesday. Delivered by 8 PM"), .delivered)
    }

    private func email(from: String, subject: String, body: String = "", labels: [String] = [], date: Date? = nil, id: String = "m1") -> OrderEmailInput {
        OrderEmailInput(id: id, from: from, subject: subject, date: date ?? now, snippet: "", body: body, labels: labels)
    }

    func testLocalParserReadsAnAmazonShippingEmail() {
        let p = OrderEmailParser.parse(email(from: "Amazon.com <shipment-tracking@amazon.com>",
                                             subject: "Your Amazon.com order #112-1234567-1234567 has shipped",
                                             body: "Tracking ID: TBA123456789012\nArriving Monday"))
        XCTAssertEqual(p?.merchant, "Amazon")
        XCTAssertEqual(p?.orderNumber, "112-1234567-1234567")
        XCTAssertEqual(p?.trackingNumber, "TBA123456789012")
        XCTAssertEqual(p?.carrier, .amazon)
        XCTAssertEqual(p?.status, .shipped)
    }

    func testMarketingIsSkipped() {
        XCTAssertNil(OrderEmailParser.parse(email(from: "Target <deals@target.com>", subject: "50% off everything, shop now")))
        XCTAssertNil(OrderEmailParser.parse(email(from: "Shop <hi@shop.com>", subject: "Your order of savings is waiting", labels: ["CATEGORY_PROMOTIONS"])))
        XCTAssertNil(OrderEmailParser.parse(email(from: "Sam <sam@x.com>", subject: "Lunch tomorrow?")))
    }

    func testMerchantFromSender() {
        XCTAssertEqual(OrderEmailParser.merchant(fromSender: "Best Buy <BestBuyInfo@emailinfo.bestbuy.com>"), "Best Buy")
        XCTAssertEqual(OrderEmailParser.merchant(fromSender: "orders@target.com"), "Target")
        XCTAssertEqual(OrderEmailParser.merchant(fromSender: "Amazon.com <ship-confirm@amazon.com>"), "Amazon")
        XCTAssertNil(OrderEmailParser.merchant(fromSender: "USPS Informed Delivery <USPSInformeddelivery@email.informeddelivery.usps.com>"))
        XCTAssertEqual(OrderEmailParser.carrier(fromSender: "UPS <mcinfo@ups.com>"), .ups)
    }

    // MARK: Claude JSON

    func testClaudeJSONIsValidatedAgainstTheEmail() {
        let e = email(from: "Nike <orders@nike.com>", subject: "Your order shipped", body: "Order C0123456789. Track: 1Z999AA10123456784")
        let reply = """
        Here you go:
        {"is_order_email": true, "merchant": "Nike", "items": ["Pegasus 41", ""], "order_number": "C0123456789",
         "tracking_number": "1Z999AA10123456784", "carrier": "ups", "status": "shipped", "eta": "2026-12-29", "delivered_at": null}
        """
        let p = OrderAI.parse(reply, email: e)
        XCTAssertEqual(p?.merchant, "Nike")
        XCTAssertEqual(p?.items, ["Pegasus 41"])
        XCTAssertEqual(p?.orderNumber, "C0123456789")
        XCTAssertEqual(p?.trackingNumber, "1Z999AA10123456784")
        XCTAssertEqual(p?.carrier, .ups)
        XCTAssertEqual(p?.status, .shipped)
        XCTAssertEqual(p.flatMap { $0.eta }.map { Calendar.current.component(.day, from: $0) }, 29)
        XCTAssertEqual(p?.parsedBy, "claude")
    }

    func testClaudeNumbersNotInTheEmailAreDropped() {
        let e = email(from: "Nike <orders@nike.com>", subject: "Your order shipped", body: "Thanks for shopping")
        let reply = #"{"is_order_email": true, "merchant": "Nike", "items": [], "order_number": "C999", "tracking_number": "1Z999AA10123456784", "carrier": "ups", "status": "bogus", "eta": "soon", "delivered_at": null}"#
        let p = OrderAI.parse(reply, email: e)
        XCTAssertNotNil(p)
        XCTAssertNil(p?.trackingNumber)
        XCTAssertNil(p?.orderNumber)
        XCTAssertNil(p?.status)
        XCTAssertNil(p?.eta)
    }

    func testClaudeNotAnOrderOrGarbage() {
        let e = email(from: "x@y.com", subject: "Hi")
        XCTAssertNil(OrderAI.parse(#"{"is_order_email": false}"#, email: e))
        XCTAssertNil(OrderAI.parse("I can't tell", email: e))
        XCTAssertNil(OrderAI.parse("{not json}", email: e))
    }

    func testCombineKeepsLocalNumbersWhenClaudeHasNone() {
        var local = ParsedOrderEmail(messageId: "m", date: now)
        local.trackingNumber = "TBA123456789012"; local.carrier = .amazon; local.status = .shipped
        var ai = ParsedOrderEmail(messageId: "m", date: now)
        ai.merchant = "Amazon"; ai.items = ["Headphones"]; ai.status = .outForDelivery
        let c = OrderAI.combine(local: local, ai: ai)
        XCTAssertEqual(c?.trackingNumber, "TBA123456789012")
        XCTAssertEqual(c?.carrier, .amazon)
        XCTAssertEqual(c?.status, .outForDelivery)
        XCTAssertEqual(c?.items, ["Headphones"])
    }

    // MARK: Status order

    func testStatusOnlyMovesForward() {
        XCTAssertEqual(PackageStatus.advance(.shipped, to: .processing), .shipped)
        XCTAssertEqual(PackageStatus.advance(.ordered, to: .shipped), .shipped)
        XCTAssertEqual(PackageStatus.advance(.delivered, to: .shipped), .delivered)
        XCTAssertEqual(PackageStatus.advance(.delivered, to: .exception), .delivered)
        XCTAssertEqual(PackageStatus.advance(.outForDelivery, to: .exception), .exception)
        XCTAssertEqual(PackageStatus.advance(.exception, to: .delivered), .delivered)
        XCTAssertEqual(PackageStatus.advance(.exception, to: .processing), .exception)
        XCTAssertEqual(PackageStatus.advance(.processing, to: .cancelled), .cancelled)
        XCTAssertEqual(PackageStatus.advance(.cancelled, to: .shipped), .cancelled)
    }

    // MARK: Merge

    private func parsed(_ id: String, _ daysAgo: Double, status: PackageStatus?, order: String? = nil, tracking: String? = nil,
                        merchant: String? = "Amazon", carrier: PackageCarrier? = nil) -> ParsedOrderEmail {
        var p = ParsedOrderEmail(messageId: id, date: now.addingTimeInterval(-daysAgo * 86_400))
        p.status = status; p.orderNumber = order; p.trackingNumber = tracking; p.merchant = merchant; p.carrier = carrier
        p.summary = status?.title
        return p
    }

    func testEmailsAboutOneOrderMergeIntoOne() {
        let emails = [
            parsed("c", 0.5, status: .delivered, tracking: "TBA123456789012"),
            parsed("a", 4, status: .ordered, order: "112-1234567-1234567"),
            parsed("b", 2, status: .shipped, order: "112-1234567-1234567", tracking: "TBA123456789012", carrier: .amazon),
        ]
        let r = OrderMerge.merge(emails, into: [], now: now)
        XCTAssertEqual(r.orders.count, 1)
        let o = r.orders[0]
        XCTAssertEqual(o.status, .delivered)
        XCTAssertEqual(o.orderNumber, "112-1234567-1234567")
        XCTAssertEqual(o.trackingNumber, "TBA123456789012")
        XCTAssertEqual(Set(o.gmailMessageIds), ["a", "b", "c"])
        XCTAssertEqual(o.events.first?.status, .delivered)   // newest first
        XCTAssertEqual(o.orderedAt, now.addingTimeInterval(-4 * 86_400))
        XCTAssertEqual(r.arrivals[o.id], .delivered)          // delivered 12 hours ago: alert

        // Reading the same emails again changes nothing.
        let again = OrderMerge.merge(emails, into: r.orders, now: now)
        XCTAssertTrue(again.changed.isEmpty)
        XCTAssertEqual(again.orders, r.orders)
    }

    func testOlderNewsNeverMovesStatusBack() {
        let first = OrderMerge.merge([parsed("b", 1, status: .outForDelivery, tracking: "1Z999AA10123456784", carrier: .ups)], into: [], now: now)
        let r = OrderMerge.merge([parsed("a", 3, status: .processing, tracking: "1Z999AA10123456784")], into: first.orders, now: now)
        XCTAssertEqual(r.orders.count, 1)
        XCTAssertEqual(r.orders[0].status, .outForDelivery)
        XCTAssertTrue(r.arrivals.isEmpty)
    }

    func testSplitShipmentMakesASecondOrder() {
        let r = OrderMerge.merge([
            parsed("a", 2, status: .shipped, order: "112-1234567-1234567", tracking: "TBA111111111111"),
            parsed("b", 1, status: .shipped, order: "112-1234567-1234567", tracking: "TBA222222222222"),
        ], into: [], now: now)
        XCTAssertEqual(r.orders.count, 2)
        XCTAssertEqual(Set(r.orders.compactMap(\.trackingNumber)), ["TBA111111111111", "TBA222222222222"])
    }

    func testMerchantAndDateMatchWithoutNumbers() {
        let base = OrderMerge.merge([parsed("a", 2, status: .ordered, order: "W123456", merchant: "Target")], into: [], now: now)
        let r = OrderMerge.merge([parsed("b", 1, status: .shipped, merchant: "target.com")], into: base.orders, now: now)
        XCTAssertEqual(r.orders.count, 1)
        XCTAssertEqual(r.orders[0].status, .shipped)
        // Old news (a week later than the order) with no numbers doesn't attach or create anything.
        let far = OrderMerge.merge([parsed("c", -6, status: .shipped, merchant: "Target")], into: base.orders, now: now)
        XCTAssertEqual(far.orders.count, 1)
        XCTAssertTrue(far.changed.isEmpty)
    }

    func testOldDeliveriesDontAlert() {
        let r = OrderMerge.merge([parsed("a", 10, status: .delivered, tracking: "1Z999AA10123456784")], into: [], now: now)
        XCTAssertEqual(r.orders.first?.status, .delivered)
        XCTAssertTrue(r.arrivals.isEmpty)
    }

    // MARK: USPS

    static let uspsDelivered = """
    {
      "trackingNumber": "9400111899223197428490",
      "statusCategory": "Delivered",
      "status": "Delivered, In/At Mailbox",
      "statusSummary": "Your item was delivered in or at the mailbox at 1:12 pm on December 24, 2026 in BIRMINGHAM, AL 35203.",
      "trackingEvents": [
        {"eventType": "Delivered, In/At Mailbox", "eventTimestamp": "2026-12-24T13:12:00", "GMTTimestamp": "2026-12-24T19:12:00Z",
         "eventCity": "BIRMINGHAM", "eventState": "AL", "eventCode": "01"},
        {"eventType": "Out for Delivery", "eventTimestamp": "2026-12-24T07:10:00", "GMTTimestamp": "2026-12-24T13:10:00Z",
         "eventCity": "BIRMINGHAM", "eventState": "AL", "eventCode": "OF"},
        {"eventType": "Departed USPS Regional Facility", "GMTTimestamp": "2026-12-23T04:00:00Z", "eventCity": "ATLANTA GA NETWORK DISTRIBUTION CENTER"}
      ]
    }
    """

    static let uspsInTransit = """
    {"trackingNumber": "9400111899223197428490", "statusCategory": "In Transit", "status": "In Transit to Next Facility",
     "expectedDeliveryTimeStamp": "2026-12-28T20:00:00Z",
     "trackingEvents": [{"eventType": "Arrived at USPS Regional Facility", "GMTTimestamp": "2026-12-25T10:00:00Z"}]}
    """

    func testUSPSDeliveredFixture() throws {
        let u = try XCTUnwrap(USPSMapping.update(from: Data(Self.uspsDelivered.utf8)))
        XCTAssertEqual(u.status, .delivered)
        XCTAssertEqual(u.events.count, 3)
        XCTAssertEqual(u.deliveredAt, ISO8601DateFormatter().date(from: "2026-12-24T19:12:00Z"))
        XCTAssertEqual(u.detail, "Delivered, In/At Mailbox")
        XCTAssertEqual(u.events.first { $0.status == .outForDelivery }?.text, "Out for Delivery · Birmingham, Al")
        XCTAssertEqual(u.events.filter { $0.status == .shipped }.count, 1)
    }

    func testUSPSInTransitFixtureAndMerge() throws {
        let u = try XCTUnwrap(USPSMapping.update(from: Data(Self.uspsInTransit.utf8)))
        XCTAssertEqual(u.status, .shipped)
        XCTAssertEqual(u.eta, ISO8601DateFormatter().date(from: "2026-12-28T20:00:00Z"))
        var o = TrackedOrder(id: UUID(), merchant: "", trackingNumber: "9400111899223197428490", carrier: .usps, status: .outForDelivery, lastUpdated: now)
        XCTAssertTrue(OrderMerge.apply(u, to: &o))
        XCTAssertEqual(o.status, .outForDelivery)   // USPS's older "in transit" doesn't move it back
        XCTAssertEqual(o.events.count, 1)
    }

    func testUSPSCategories() {
        XCTAssertEqual(USPSMapping.status(category: "Pre-Shipment", eventType: nil, eventCode: nil), .processing)
        XCTAssertEqual(USPSMapping.status(category: "Accepted", eventType: nil, eventCode: nil), .shipped)
        XCTAssertEqual(USPSMapping.status(category: "Out for Delivery", eventType: nil, eventCode: nil), .outForDelivery)
        XCTAssertEqual(USPSMapping.status(category: "Alert", eventType: nil, eventCode: nil), .exception)
        XCTAssertEqual(USPSMapping.status(category: nil, eventType: "Delivery Attempted - No Access to Delivery Location", eventCode: nil), .exception)
        XCTAssertEqual(USPSMapping.status(category: nil, eventType: "Whatever", eventCode: "01"), .delivered)
        XCTAssertNil(USPSMapping.update(from: Data("[]".utf8)))
    }

    // MARK: Storage

    func testOrderRoundTripsThroughItemData() {
        let d = Date(timeIntervalSince1970: 1_798_000_000)
        var o = TrackedOrder(id: UUID(), merchant: "Amazon", items: ["Headphones"], orderNumber: "112-1234567-1234567",
                             trackingNumber: "TBA123456789012", carrier: .amazon, status: .shipped, statusDetail: "On the way",
                             orderedAt: d, shippedAt: d, eta: d.addingTimeInterval(86_400), lastUpdated: d, source: .gmail, gmailMessageIds: ["m1"])
        o.addEvent(.init(date: d, status: .shipped, text: "Shipped"))
        XCTAssertEqual(TrackedOrder(id: o.id, json: o.json, fallbackDate: now), o)
        XCTAssertNil(TrackedOrder(id: o.id, json: .object(["list": .string("Groceries")]), fallbackDate: now))
        // camelCase keys (a key-converting decoder) still read.
        let camel = JSONValue.object(["kind": .string("order"), "merchant": .string("Target"), "trackingNumber": .string("1Z999AA10123456784")])
        XCTAssertEqual(TrackedOrder(id: o.id, json: camel, fallbackDate: now)?.trackingNumber, "1Z999AA10123456784")
    }

    func testItemFieldsMarkFinishedOrdersDone() {
        var o = TrackedOrder(id: UUID(), merchant: "Amazon", status: .delivered, deliveredAt: now, lastUpdated: now)
        XCTAssertEqual(OrdersStore.fields(o, now: now)["status"], .string("done"))
        o.status = .shipped
        XCTAssertEqual(OrdersStore.fields(o, now: now)["status"], .string("in_progress"))
        XCTAssertEqual(OrdersStore.fields(o, now: now)["completed_at"], .null)
        o.archived = true
        XCTAssertEqual(OrdersStore.fields(o, now: now)["status"], .string("done"))
    }

    func testManualEntry() {
        let ups = OrdersStore.manualOrder(input: " 1Z999AA10123456784 ", merchant: "", items: "", carrier: nil, now: now)
        XCTAssertEqual(ups?.carrier, .ups)
        XCTAssertEqual(ups?.status, .shipped)
        let usps = OrdersStore.manualOrder(input: "9400 1118 9922 3197 4284 90", merchant: "Etsy", items: "Mug, Print", carrier: nil, now: now)
        XCTAssertEqual(usps?.trackingNumber, "9400111899223197428490")
        XCTAssertEqual(usps?.items, ["Mug", "Print"])
        let amazon = OrdersStore.manualOrder(input: "112-1234567-1234567", merchant: "Amazon", items: "", carrier: nil, now: now)
        XCTAssertEqual(amazon?.orderNumber, "112-1234567-1234567")
        XCTAssertNil(amazon?.trackingNumber)
        XCTAssertEqual(amazon?.carrier, .amazon)
        XCTAssertNil(OrdersStore.manualOrder(input: "ABC123", merchant: "", items: "", carrier: nil, now: now))
    }

    func testGmailQueries() {
        let first = OrdersStore.gmailQueries(since: nil)
        XCTAssertEqual(first.count, 2)
        XCTAssertTrue(first.allSatisfy { $0.hasPrefix("newer_than:45d") })
        XCTAssertTrue(first[0].contains("-category:promotions"))
        XCTAssertTrue(first[1].contains("from:(usps OR ups OR fedex OR amazon"))
        let later = OrdersStore.gmailQueries(since: now)
        XCTAssertTrue(later[0].hasPrefix("after:\(Int(now.timeIntervalSince1970) - 86_400)"))
    }

    func testThrottle() {
        XCTAssertTrue(OrdersStore.isDue(nil, now: now))
        XCTAssertFalse(OrdersStore.isDue(now.addingTimeInterval(-10 * 60), now: now))
        XCTAssertTrue(OrdersStore.isDue(now.addingTimeInterval(-31 * 60), now: now))
    }

    func testAlertsGroupWhenMany() {
        let a = TrackedOrder(id: UUID(), merchant: "Amazon", items: ["Headphones"], status: .delivered, lastUpdated: now)
        XCTAssertEqual(OrdersStore.alerts([a], arrivals: [a.id: .delivered]).first?.title, "Delivered")
        XCTAssertEqual(OrdersStore.alerts([a], arrivals: [a.id: .delivered]).first?.body, "Amazon · Headphones")
        let b = TrackedOrder(id: UUID(), merchant: "Target", status: .outForDelivery, lastUpdated: now)
        let c = TrackedOrder(id: UUID(), merchant: "Nike", status: .outForDelivery, lastUpdated: now)
        let grouped = OrdersStore.alerts([a, b, c], arrivals: [a.id: .delivered, b.id: .outForDelivery, c.id: .outForDelivery])
        XCTAssertEqual(grouped.count, 1)
        XCTAssertEqual(grouped.first?.body, "2 packages out for delivery, 1 package delivered")
    }

    // MARK: Summary (widget + assistant)

    private var sample: [TrackedOrder] {
        [
            TrackedOrder(id: UUID(), merchant: "Amazon", items: ["headphones"], trackingNumber: "TBA123456789012", carrier: .amazon,
                         status: .outForDelivery, lastUpdated: now),
            TrackedOrder(id: UUID(), merchant: "", trackingNumber: "9400111899223197428490", carrier: .usps, status: .shipped,
                         eta: now.addingTimeInterval(2 * 86_400), lastUpdated: now),
            TrackedOrder(id: UUID(), merchant: "Target", status: .processing, lastUpdated: now),
            TrackedOrder(id: UUID(), merchant: "Nike", status: .delivered, deliveredAt: now.addingTimeInterval(-3600), lastUpdated: now),
            TrackedOrder(id: UUID(), merchant: "Old", status: .delivered, deliveredAt: now.addingTimeInterval(-30 * 86_400), lastUpdated: now),
            TrackedOrder(id: UUID(), merchant: "Gone", status: .shipped, lastUpdated: now, archived: true),
        ]
    }

    func testSummarySections() {
        let s = PackagesSummary.build(sample, now: now, calendar: utc)
        XCTAssertEqual(s.arrivingToday.map(\.merchant), ["Amazon"])
        XCTAssertEqual(s.inTransit.count, 1)
        XCTAssertEqual(s.processing.map(\.merchant), ["Target"])
        XCTAssertEqual(s.deliveredRecently.map(\.merchant), ["Nike"])   // older than 14 days drops off
        XCTAssertEqual(s.archived.map(\.merchant), ["Gone"])
        XCTAssertEqual(s.deliveredToday, 1)
        XCTAssertEqual(s.hero.value, 1)
        XCTAssertEqual(s.hero.label, "arriving today")
        XCTAssertEqual(s.nearest?.merchant, "Amazon")
        XCTAssertEqual(s.detailLine(now: now, calendar: utc), "Amazon · headphones · Out for delivery")
    }

    func testWidgetHeroFallsBackToOnTheWay() {
        let s = PackagesSummary.build(Array(sample.dropFirst()), now: now, calendar: utc)
        XCTAssertEqual(s.hero.value, 1)
        XCTAssertEqual(s.hero.label, "on the way")
        XCTAssertEqual(PackagesSummary.statusLine(s.inTransit[0], now: now, calendar: utc), "Shipped · ETA Mon")
        XCTAssertFalse(PackagesSummary.build([], now: now, calendar: utc).hasContent)
    }

    func testAssistantContextLine() {
        let line = PackagesSummary.build(sample, now: now, calendar: utc).contextLine(now: now, calendar: utc)
        XCTAssertEqual(line, "Packages: 2 in transit (Amazon · headphones — out for delivery today; USPS …8490 — shipped, ETA Mon); 1 processing (Target); 1 delivered today")
        XCTAssertNil(PackagesSummary.build([], now: now).contextLine(now: now))
    }
    /// A package marked out for delivery days ago (the delivered email/scan never came) isn't "arriving today" forever.
    func testStaleOutForDeliveryIsNotArrivingToday() {
        var o = TrackedOrder(id: UUID(), merchant: "Target", status: .outForDelivery, lastUpdated: now.addingTimeInterval(-3 * 86_400))
        o.events = [.init(date: now.addingTimeInterval(-3 * 86_400), status: .outForDelivery, text: "Out for delivery")]
        let s = PackagesSummary.build([o], now: now, calendar: utc)
        XCTAssertTrue(s.arrivingToday.isEmpty)
        XCTAssertEqual(s.inTransit.map(\.merchant), ["Target"])
        XCTAssertEqual(s.contextLine(now: now, calendar: utc), "Packages: 1 in transit (Target — out for delivery)")
        // Same order with today's news still leads.
        o.events = [.init(date: now.addingTimeInterval(-3600), status: .outForDelivery, text: "Out for delivery")]
        XCTAssertEqual(PackagesSummary.build([o], now: now, calendar: utc).arrivingToday.count, 1)
    }
    /// An 8 PM Central email is dated that local day in the prompt (UTC would say the next day, so "tomorrow" slips).
    func testClaudePromptUsesLocalDay() {
        let chicago = TimeZone(identifier: "America/Chicago")!
        let evening = Date(timeIntervalSince1970: 1_798_336_800)   // 2026-12-27 02:00 UTC = Dec 26, 8 PM CST
        let e = OrderEmailInput(id: "m1", from: "Target <orders@target.com>", subject: "Arriving tomorrow", date: evening,
                                snippet: "", body: "")
        let p = OrderAI.prompt(e, now: evening, timeZone: chicago)
        XCTAssertTrue(p.contains("Today is 2026-12-26."), p)
        XCTAssertTrue(p.contains("Date: 2026-12-26"), p)
    }
}
