import Foundation
import XCTest
@testable import HammerSlipCore

/// A stand-in for Whatnot's Seller API that the tests control.
final class FakeWhatnot {
    private let lock = NSLock()
    private var orders: [[String: Any]] = []      // oldest first
    var shows: [[String: Any]] = []
    var unauthorized = false
    private(set) var requests: [String] = []

    func add(_ id: Int, status: String = "pending", buyer: String? = nil, show: String = "s1",
             type: String = "auction", amount: Any = "12.00") {
        lock.lock(); defer { lock.unlock() }
        var o: [String: Any] = [
            "id": "\(id)", "status": status, "show_id": show, "transaction_type": type,
            "created_at": String(format: "2026-12-12T10:%02d:%02dZ", id / 60, id % 60),
            "amounts": ["subtotal": ["amount": amount]],
        ]
        o["buyer"] = ["username": buyer ?? "buyer\(id)"]
        orders.append(o)
    }

    func set(_ ids: [Int], status: String) {
        lock.lock(); defer { lock.unlock() }
        for i in orders.indices where ids.contains(Int(orders[i]["id"] as! String)!) { orders[i]["status"] = status }
    }

    func setShows(_ s: [[String: Any]]) { lock.lock(); shows = s; lock.unlock() }

    func respond(_ url: URL) -> (Int, Any) {
        lock.lock(); defer { lock.unlock() }
        requests.append(url.path)
        if unauthorized { return (401, [:]) }
        let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") })
        let parts = url.path.split(separator: "/").map(String.init)   // ["v2", "orders", "5", "items"]
        guard parts.count >= 2 else { return (404, [:]) }
        switch Array(parts.dropFirst()) {
        case ["users", "me"]:
            return (200, ["username": "seller1"])
        case ["shows"]:
            return (200, ["data": shows])
        case ["orders"]:
            let limit = Int(q["limit"] ?? "20") ?? 20, start = Int(q["cursor"] ?? "0") ?? 0
            let newest = Array(orders.reversed())
            let page = Array(newest.dropFirst(start).prefix(limit))
            let next: Any = start + limit < newest.count ? "\(start + limit)" : NSNull()
            return (200, ["data": page, "next_cursor": next])
        default:
            let rest = Array(parts.dropFirst())
            if rest.count >= 2, rest[0] == "orders", let o = orders.first(where: { ($0["id"] as! String) == rest[1] }) {
                if rest.count == 3 && rest[2] == "items" {
                    return (200, ["data": [["purchased_item": ["title": "Item \(rest[1])"], "quantity": 1]]])
                }
                return (200, o)
            }
            return (404, [:])
        }
    }

    func client() -> WhatnotClient {
        WhatnotClient(token: "t", base: "https://fake.test/v2", minGap: 0) { [self] req in
            let (code, body) = self.respond(req.url!)
            let data = try JSONSerialization.data(withJSONObject: body)
            return (data, HTTPURLResponse(url: req.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
    }
}

/// Collects what the watcher reports.
final class Collector {
    private let lock = NSLock()
    private var _sales: [WhatnotSale] = []
    private var _states: [(String, ConnLevel)] = []
    func sale(_ s: WhatnotSale) { lock.lock(); _sales.append(s); lock.unlock() }
    func state(_ t: String, _ l: ConnLevel) { lock.lock(); _states.append((t, l)); lock.unlock() }
    var sales: [WhatnotSale] { lock.lock(); defer { lock.unlock() }; return _sales }
    var states: [(String, ConnLevel)] { lock.lock(); defer { lock.unlock() }; return _states }
    var paid: [WhatnotSale] { sales.filter { $0.outcome == .paid } }
    func outcomes() -> [String] { sales.map { "\($0.id):\($0.outcome.rawValue)" } }
}

final class WhatnotFeedTests: XCTestCase {
    var fake: FakeWhatnot!
    var got: Collector!
    var feed: WhatnotFeed?

    override func setUp() {
        fake = FakeWhatnot()
        got = Collector()
    }

    override func tearDown() { feed?.stop() }

    func timing() -> WhatnotFeed.Timing {
        var t = WhatnotFeed.Timing()
        t.pollEvery = 0.05
        t.showsEvery = 0.2
        t.showWaitingAfter = 0.4
        t.recheckAfter = 0.2
        return t
    }

    func start(liveOnly: Bool = false, timing t: WhatnotFeed.Timing? = nil) {
        feed = WhatnotFeed(client: fake.client(), liveOnly: liveOnly, timing: t ?? timing(),
                           onSale: { [got] in got!.sale($0) }, onState: { [got] in got!.state($0, $1) }).start()
    }

    func waitUntil(_ timeout: Double = 5, _ cond: @escaping () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if cond() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return cond()
    }

    func connected() async {
        let ok = await waitUntil { self.got.states.contains { $0.0.hasPrefix("Connected ✓") } }
        XCTAssertTrue(ok, "never connected: \(got.states)")
    }

    func testOldOrdersNeverPrintAndNewOnesPrintOncePaid() async {
        fake.add(1, status: "pending_fulfillment")
        fake.add(2, status: "pending")
        start()
        await connected()
        XCTAssertTrue(got.states.last!.0.contains("@seller1"))
        fake.add(3)
        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertTrue(got.sales.isEmpty, "printed before payment: \(got.outcomes())")
        fake.set([3], status: "pending_fulfillment")
        let ok = await waitUntil { self.got.sales.count == 1 }
        XCTAssertTrue(ok)
        XCTAssertEqual(got.outcomes(), ["3:paid"])
        let s = got.sales[0]
        XCTAssertEqual(s.user, "buyer3")
        XCTAssertEqual(s.title, "Item 3")
        XCTAssertEqual(s.price, "$12.00")
        XCTAssertFalse(s.giveaway)
        fake.set([2], status: "pending_fulfillment")          // an old order getting paid: no label
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(got.outcomes(), ["3:paid"])
    }

    func testDeclinedPaymentIsListedNotPrinted() async {
        start()
        await connected()
        fake.add(4)
        fake.set([4], status: "failed")
        let ok = await waitUntil { !self.got.sales.isEmpty }
        XCTAssertTrue(ok)
        XCTAssertEqual(got.outcomes(), ["4:failed"])
    }

    func testSlowPaymentShowsWaitingThenPrints() async {
        start()
        await connected()
        fake.add(5)
        let waiting = await waitUntil { self.got.outcomes() == ["5:waiting"] }
        XCTAssertTrue(waiting, "\(got.outcomes())")
        fake.set([5], status: "pending_fulfillment")
        let paid = await waitUntil { self.got.outcomes() == ["5:waiting", "5:paid"] }
        XCTAssertTrue(paid, "\(got.outcomes())")
    }

    func testARushPrintsInTheOrderItSold() async {
        start()
        await connected()
        for id in 10...19 { fake.add(id) }                 // ten sales, unpaid
        try? await Task.sleep(nanoseconds: 150_000_000)
        fake.set(Array((10...19).reversed()), status: "pending_fulfillment")
        let ok = await waitUntil { self.got.paid.count == 10 }
        XCTAssertTrue(ok, "\(got.outcomes())")
        XCTAssertEqual(got.paid.map(\.id), (10...19).map { "\($0)" })
    }

    func testPagesBackForAWaitingOrderThatScrolledOff() async {
        start()
        await connected()
        for id in 30...60 { fake.add(id) }                // 31 sales, so the first is on page 2
        try? await Task.sleep(nanoseconds: 200_000_000)
        fake.set(Array(30...60), status: "pending_fulfillment")
        let ok = await waitUntil { self.got.paid.count == 31 }
        XCTAssertTrue(ok, "\(got.outcomes())")
        XCTAssertEqual(got.paid.map(\.id), (30...60).map { "\($0)" })
    }

    func testLiveShowOnly() async {
        fake.setShows([["id": "live1", "title": "Friday Night Rips"]])
        start(liveOnly: true)
        let ok = await waitUntil { self.got.states.contains { $0.0.contains("Watching your live show: Friday Night Rips") } }
        XCTAssertTrue(ok, "\(got.states)")
        fake.add(40, status: "pending_fulfillment", show: "other")
        fake.add(41, status: "pending_fulfillment", show: "live1")
        let printed = await waitUntil { !self.got.sales.isEmpty }
        XCTAssertTrue(printed)
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(got.outcomes(), ["41:paid"])
    }

    func testGiveawayAndQuantity() {
        let order: [String: Any] = ["id": 7, "status": "pending_fulfillment", "transaction_type": "giveaway",
                                    "buyer": ["username": " winner "], "amounts": ["subtotal": ["amount": 0]]]
        let items: [[String: Any]] = [["purchased_item": ["title": "FREE XBOX"], "quantity": 1],
                                      ["purchased_item": ["title": "Sticker"], "quantity": 3],
                                      ["purchased_item": ["title": "  "], "quantity": 1]]
        let s = Payment.sale(order, items: items)
        XCTAssertEqual(s.id, "7")
        XCTAssertEqual(s.user, "winner")
        XCTAssertTrue(s.giveaway)
        XCTAssertEqual(s.price, "Giveaway")
        XCTAssertEqual(s.title, "FREE XBOX + Sticker (x3)")
        XCTAssertEqual(Payment.state(["status": "pending"]), .waiting)
        XCTAssertEqual(Payment.state(["status": "shipped"]), .paid)
        XCTAssertEqual(Payment.state(["status": "pending_fulfillment", "cancelled_at": "2026-12-12"]), .failed)
        XCTAssertEqual(Payment.state(["status": "PAYMENT_FAILED"]), .failed)
    }

    func testRejectedTokenSaysSo() async {
        fake.unauthorized = true
        start()
        let ok = await waitUntil { self.got.states.contains { $0.1 == .bad && $0.0.contains("didn't accept the token") } }
        XCTAssertTrue(ok, "\(got.states)")
    }

    func testTokenCheck() async throws {
        fake.add(1, status: "pending_fulfillment")
        let (user, warning) = try await WhatnotClient.testToken("t", client: fake.client())
        XCTAssertEqual(user, "seller1")
        XCTAssertNil(warning)
    }
}
