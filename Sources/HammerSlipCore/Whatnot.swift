import Foundation

/// Gets sales straight from Whatnot's Seller API.
///
///  * The seller creates a personal access token in Whatnot's developer dashboard (with
///    permission to read orders, shows and customers) and pastes it into HammerSlip.
///  * A background task asks Whatnot for the newest orders about once a second. Every order
///    it hasn't seen before is a new sale: buyer username, item title(s), price, and whether
///    it was an auction, Buy It Now or giveaway.
///  * A label only prints once Whatnot says the payment went through. An order starts out
///    unpaid; about 2 seconds later Whatnot marks it "pending_fulfillment" (paid) or "failed"
///    (card declined). Failed orders are listed, never printed.
///  * Orders that were already there when it started are only remembered, not printed.
///  * By default only orders from a show that's live (or ended in the last 15 minutes) print.
///
/// Whatnot allows about 2 requests a second per seller; this stays under that.

public enum ConnLevel: String { case ok, warn, bad }

public struct WhatnotApiError: LocalizedError {
    public let status: Int
    public let message: String
    public let retryAfter: Double?
    public var errorDescription: String? { message }
}

/// Saved connection settings: the token in the Keychain, "only my live show" in whatnot.json
/// in the settings folder.
public struct WhatnotSettings: Equatable {
    public var token: String
    public var liveOnly: Bool
    public init(token: String, liveOnly: Bool) {
        self.token = token
        self.liveOnly = liveOnly
    }

    static var url: URL { AppInfo.settingsDir.appendingPathComponent("whatnot.json") }

    static func read(_ url: URL) -> WhatnotSettings? {
        guard let d = try? Data(contentsOf: url),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        return WhatnotSettings(token: (j["token"] as? String) ?? "",
                               liveOnly: (j["live_only"] as? Bool) != false)
    }

    static func fileSays(_ url: URL, _ key: String) -> Bool {
        guard let d = try? Data(contentsOf: url),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (j[key] as? Bool) == true
    }

    /// The saved settings. The first time, if the Python version of HammerSlip is connected on
    /// this Mac, its token is used (and saved here), so there's nothing to paste again.
    public static func load() -> WhatnotSettings {
        let file = read(url)
        if let t = Keychain.read(), !t.isEmpty {
            return WhatnotSettings(token: t, liveOnly: file?.liveOnly ?? true)
        }
        // Saved by an earlier version: macOS asks for the Mac's password once (Always Allow).
        if fileSays(url, "keychain"), let t = Keychain.read(allowPrompt: true), !t.isEmpty {
            return WhatnotSettings(token: t, liveOnly: file?.liveOnly ?? true)
        }
        if let s = file, !s.token.isEmpty {          // kept in the file by 2.0.0: move it
            s.save()
            return s
        }
        if AppInfo.env("HAMMERSLIP_SETTINGS_DIR") == nil,
           let s = read(AppInfo.pythonSettingsDir.appendingPathComponent("whatnot.json")),
           !s.token.isEmpty {
            WhatnotSettings(token: s.token, liveOnly: file?.liveOnly ?? s.liveOnly).save()
            return WhatnotSettings(token: s.token, liveOnly: file?.liveOnly ?? s.liveOnly)
        }
        return WhatnotSettings(token: "", liveOnly: file?.liveOnly ?? true)
    }

    public func save() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The token goes in the Keychain; only if that fails is it kept in the file.
        let inKeychain = Keychain.save(token) && Keychain.read() == token
        var obj: [String: Any] = ["live_only": liveOnly, "keychain": inKeychain && !token.isEmpty]
        if !inKeychain { obj["token"] = token }
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) else { return }
        let tmp = Self.url.appendingPathExtension("tmp")
        fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600])
        _ = try? fm.replaceItemAt(Self.url, withItemAt: tmp)
        if !fm.fileExists(atPath: Self.url.path) { try? fm.moveItem(at: tmp, to: Self.url) }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.url.path)
    }
}

// MARK: - reading Whatnot's JSON

func str(_ value: Any?) -> String {
    guard let v = value else { return "" }
    switch v {
    case is NSNull: return ""
    case let s as String: return s
    case let n as NSNumber: return n.stringValue
    default: return "\(v)"
    }
}

func nonEmpty(_ s: String) -> String? { s.isEmpty ? nil : s }

// MARK: - the API

public final class WhatnotClient {
    public typealias Transport = (URLRequest) async throws -> (Data, HTTPURLResponse)

    public static let tokenHelpURL = "https://developers.whatnot.com/getting-started/authentication"
    public static var defaultBase: String {
        // A stand-in server can be used for testing, never in the built app.
        (!AppInfo.isPackaged ? AppInfo.env("HAMMERSLIP_WHATNOT_API") : nil)
            ?? "https://api.whatnot.com/seller-api/rest/v2"
    }

    let token: String
    let base: String
    let minGap: Double
    let transport: Transport
    private let gate = RateGate()

    public init(token: String, base: String = WhatnotClient.defaultBase, minGap: Double = 0.55,
                transport: Transport? = nil) {
        self.token = token.trimmed
        self.base = base
        self.minGap = minGap
        self.transport = transport ?? { req in
            let (d, r) = try await URLSession.shared.data(for: req)
            guard let h = r as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (d, h)
        }
    }

    actor RateGate {
        private var last = -Double.infinity
        /// Wait so requests are at least `gap` seconds apart (keeps under Whatnot's limit).
        func wait(_ gap: Double) async {
            let now = ProcessInfo.processInfo.systemUptime
            let next = last + gap
            if next > now {
                last = next
                try? await Task.sleep(nanoseconds: UInt64((next - now) * 1_000_000_000))
            } else {
                last = now
            }
        }
    }

    public func get(_ path: String, _ params: [(String, String)] = []) async throws -> [String: Any] {
        if minGap > 0 { await gate.wait(minGap) }
        var comps = URLComponents(string: base + path)!
        if !params.isEmpty { comps.queryItems = params.map { URLQueryItem(name: $0.0, value: $0.1) } }
        var req = URLRequest(url: comps.url!, timeoutInterval: 15)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("HammerSlip/\(AppInfo.version) (Mac)", forHTTPHeaderField: "User-Agent")
        let result: (Data, HTTPURLResponse)
        do {
            result = try await transport(req)
        } catch {
            throw WhatnotApiError(status: 0, message: "Couldn't reach Whatnot. Check your internet connection.",
                                  retryAfter: nil)
        }
        let (data, resp) = result
        switch resp.statusCode {
        case 200..<300:
            if data.isEmpty { return [:] }
            guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw WhatnotApiError(status: 0, message: "Couldn't reach Whatnot. Check your internet connection.",
                                      retryAfter: nil)
            }
            return obj
        case 401:
            throw WhatnotApiError(status: 401, message: "Whatnot didn't accept the token. Check it in "
                                  + "Whatnot API… (it may have been deleted or mistyped).", retryAfter: nil)
        case 403:
            throw WhatnotApiError(status: 403, message: "The token doesn't have permission for this. "
                                  + "Give it read access to orders, shows and customers.", retryAfter: nil)
        case 429:
            let h = resp.value(forHTTPHeaderField: "Retry-After")
                ?? resp.value(forHTTPHeaderField: "ratelimit-reset")
            throw WhatnotApiError(status: 429, message: "Whatnot asked us to slow down.",
                                  retryAfter: Double(h ?? "") ?? 2)
        default:
            throw WhatnotApiError(status: resp.statusCode,
                                  message: "Whatnot answered with an error (\(resp.statusCode)).", retryAfter: nil)
        }
    }

    public func me() async throws -> [String: Any] { try await get("/users/me") }

    public func orders(limit: Int = 20, cursor: String? = nil) async throws -> [String: Any] {
        var p = [("limit", "\(limit)")]
        if let c = cursor { p.append(("cursor", c)) }
        p.append(("reverse", "true"))
        return try await get("/orders", p)
    }

    public func order(_ id: String) async throws -> [String: Any] {
        let r = try await get("/orders/\(id)")
        if r["id"] == nil, let d = r["data"] as? [String: Any] { return d }
        return r
    }

    public func orderItems(_ id: String) async throws -> [String: Any] {
        try await get("/orders/\(id)/items", [("limit", "50")])
    }

    public func liveShows() async throws -> [String: Any] {
        try await get("/shows", [("status", "live"), ("limit", "10")])
    }

    /// Check a token: (username, warning or nil). Throws WhatnotApiError.
    public static func testToken(_ token: String, client: WhatnotClient? = nil) async throws -> (String, String?) {
        let c = client ?? WhatnotClient(token: token)
        let me = try await c.me()
        var warning: String?
        let data = (try await c.orders(limit: 5))["data"] as? [[String: Any]] ?? []
        if !data.isEmpty && !data.contains(where: { !str(($0["buyer"] as? [String: Any])?["username"]).isEmpty }) {
            warning = "This token can't see buyer usernames, so labels would be blank. Give it permission to read customers."
        }
        do {
            _ = try await c.liveShows()
        } catch let e as WhatnotApiError where e.status == 403 {
            warning = "This token can't read your shows. Give it permission to read shows."
        }
        return (nonEmpty(str(me["username"])) ?? nonEmpty(str(me["display_name"])) ?? "?", warning)
    }
}

// MARK: - one sale

public struct WhatnotSale {
    public enum Outcome: String { case paid, failed, waiting, gaveUp = "gave_up" }

    public var id: String
    public var user: String
    public var title: String
    public var price: String
    public var giveaway: Bool
    public var showID: String
    public var type: String
    public var status: String
    public var createdAt: String
    public var outcome: Outcome = .paid

    public init(id: String, user: String, title: String, price: String, giveaway: Bool, showID: String,
                type: String, status: String, createdAt: String, outcome: Outcome = .paid) {
        self.id = id
        self.user = user
        self.title = title
        self.price = price
        self.giveaway = giveaway
        self.showID = showID
        self.type = type
        self.status = status
        self.createdAt = createdAt
        self.outcome = outcome
    }
}

public enum Payment {
    // Seen on real orders: an order is created when the auction ends, then a couple of
    // seconds later becomes "pending_fulfillment" (paid) or "failed" (payment declined).
    // Later on it moves through shipping. Anything else is "not paid yet" and checked again.
    static let paid: Set<String> = ["pending_fulfillment", "fulfilled", "shipped", "in_transit",
                                    "delivered", "completed", "complete", "ready_to_ship",
                                    "awaiting_shipment", "label_created"]
    static let failed: Set<String> = ["failed", "payment_failed", "cancelled", "canceled",
                                      "refunded", "voided", "expired"]

    public static func state(_ order: [String: Any]) -> WhatnotSale.Outcome {
        let status = str(order["status"]).lowercased()
        if !str(order["cancelled_at"]).isEmpty || failed.contains(status)
            || status.contains("fail") || status.contains("cancel") {
            return .failed
        }
        if paid.contains(status) || ["ship", "deliver", "fulfil", "complete"].contains(where: { status.contains($0) }) {
            return .paid
        }
        return .waiting
    }

    /// The label details for one order.
    public static func sale(_ order: [String: Any], items: [[String: Any]]) -> WhatnotSale {
        let buyer = order["buyer"] as? [String: Any] ?? [:]
        var titles: [String] = []
        for it in items {
            let t = str((it["purchased_item"] as? [String: Any])?["title"]).trimmed
            if t.isEmpty { continue }
            var qty = Int(str(it["quantity"])) ?? 1
            if qty == 0 { qty = 1 }
            titles.append(qty > 1 ? "\(t) (x\(qty))" : t)
        }
        let kind = str(order["transaction_type"])
        let giveaway = kind == "giveaway"
        let sub = str(((order["amounts"] as? [String: Any])?["subtotal"] as? [String: Any])?["amount"])
        let price = giveaway ? "Giveaway" : (sub.isEmpty ? "" : "$\(sub)")
        return WhatnotSale(id: str(order["id"]), user: str(buyer["username"]).trimmed,
                           title: titles.joined(separator: " + "), price: price, giveaway: giveaway,
                           showID: str(order["show_id"]), type: kind, status: str(order["status"]),
                           createdAt: str(order["created_at"]))
    }
}

// MARK: - the watcher

/// Watches Whatnot for new orders in the background. onSale is called for each new order once
/// its payment is settled, with outcome paid (print it), failed (declined: list it, don't
/// print), waiting (still unpaid after a while; a paid or failed for the same id follows) or
/// gaveUp (never paid). onState is called when the connection status changes. Both are called
/// from the background, in order.
public final class WhatnotFeed {
    public struct Timing {
        public var pollEvery = 1.0             // seconds between checks for new orders
        public var showsEvery = 20.0           // seconds between checks of which show is live
        public var recentShowGrace = 15.0 * 60 // keep printing a show's orders this long after it ends
        public var settlePerCheck = 6          // at most this many orders settled per check, so a
                                               // rush never holds up noticing the next sales
        public var waitLimit = 2.0 * 3600      // stop waiting for a payment after this long
        public var showWaitingAfter = 15.0     // list an order as "waiting for payment" after this
        public var recheckAfter = 5.0          // look up an order that scrolled off, this often
        public init() {}
        public static let standard = Timing()
    }

    let client: WhatnotClient
    let liveOnly: Bool
    let timing: Timing
    let onSale: (WhatnotSale) -> Void
    let onState: (String, ConnLevel) -> Void
    /// Called (from the background) when the shows that are live change: [(id, title)].
    public var onLive: (([(id: String, title: String)]) -> Void)?

    private var task: Task<Void, Never>?
    private var seen = Set<String>()            // settled (or skipped): never looked at again
    private struct Pending {
        var order: [String: Any]
        var since: Double
        var shown = false
        var checked: Double?
    }
    private var pending: [String: Pending] = [:]   // waiting for payment
    private var live: [(id: String, title: String)] = []   // shows live now
    private var recent: [String: Double] = [:]  // show id -> when it was last seen live
    private var showsAt = -Double.infinity
    private var lastState: (String, ConnLevel)?
    private var budget = 0
    public private(set) var username: String?

    public init(client: WhatnotClient, liveOnly: Bool, timing: Timing = .standard,
                onSale: @escaping (WhatnotSale) -> Void, onState: @escaping (String, ConnLevel) -> Void) {
        self.client = client
        self.liveOnly = liveOnly
        self.timing = timing
        self.onSale = onSale
        self.onState = onState
    }

    @discardableResult
    public func start() -> WhatnotFeed {
        task = Task.detached { [self] in await self.run() }
        return self
    }

    public func stop() { task?.cancel() }

    private func now() -> Double { ProcessInfo.processInfo.systemUptime }

    private func sleep(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }

    private func say(_ text: String, _ level: ConnLevel) {
        if let l = lastState, l.0 == text, l.1 == level { return }
        lastState = (text, level)
        onState(text, level)
    }

    private func run() async {
        var backoff = 2.0
        var started = false
        while !Task.isCancelled {
            do {
                if !started {
                    let me = try await client.me()
                    username = nonEmpty(str(me["username"])) ?? nonEmpty(str(me["display_name"])) ?? "?"
                    try await baseline()
                    started = true
                }
                if now() - showsAt > timing.showsEvery { try await checkShows() }
                try await poll()
                if Task.isCancelled { break }
                sayWatching()
                backoff = 2
                await sleep(timing.pollEvery)
            } catch let e as WhatnotApiError {
                if Task.isCancelled { break }
                if e.status == 401 || e.status == 403 {
                    say(e.message, .bad)
                    await sleep(30)                    // in case it's fixed meanwhile
                } else if e.status == 429 {
                    await sleep(max(1, e.retryAfter ?? 2))
                } else {
                    say(e.message + " Retrying…", .bad)
                    await sleep(backoff)
                    backoff = min(backoff * 2, 30)
                }
            } catch {
                if Task.isCancelled { break }
                say("Whatnot API problem: \(error.localizedDescription). Retrying…", .bad)
                await sleep(backoff)
                backoff = min(backoff * 2, 30)
            }
        }
    }

    /// Remember the orders that are already there, so they don't print.
    private func baseline() async throws {
        let data = (try await client.orders(limit: 50))["data"] as? [[String: Any]] ?? []
        for o in data { seen.insert(str(o["id"])) }
    }

    private func checkShows() async throws {
        showsAt = now()
        let data = (try await client.liveShows())["data"] as? [[String: Any]] ?? []
        let t = Date().timeIntervalSince1970
        let before = live.map(\.id) + live.map(\.title)
        live = data.map { (str($0["id"]), nonEmpty(str($0["title"])) ?? "your show") }
        if live.map(\.id) + live.map(\.title) != before { onLive?(live) }
        for s in live { recent[s.id] = t }
        recent = recent.filter { t - $0.value <= timing.recentShowGrace }
    }

    private func sayWatching() {
        let who = username.map { "@\($0)" } ?? "your account"
        if let show = live.first {
            say("Connected ✓  Whatnot API (\(who)). Watching your live show: \(show.title)", .ok)
        } else if liveOnly {
            say("Connected ✓  Whatnot API (\(who)). Waiting for your show to go live…", .ok)
        } else {
            say("Connected ✓  Whatnot API (\(who)). Watching all new orders.", .ok)
        }
    }

    private func isLive(_ sid: String) -> Bool { live.contains { $0.id == sid } }

    private func wanted(_ order: [String: Any]) -> Bool {
        if !liveOnly { return true }
        let sid = str(order["show_id"])
        return !sid.isEmpty && (isLive(sid) || recent[sid] != nil)
    }

    private func poll() async throws {
        var new: [[String: Any]] = []
        var cursor: String?
        var listed: [String: [String: Any]] = [:]
        for _ in 0..<5 {           // up to 100 orders back
            let page = try await client.orders(limit: 20, cursor: cursor)
            let data = page["data"] as? [[String: Any]] ?? []
            for o in data { listed[str(o["id"])] = o }
            let fresh = data.filter { o in
                let id = str(o["id"])
                return !seen.contains(id) && pending[id] == nil
            }
            new.append(contentsOf: fresh)
            cursor = nonEmpty(str(page["next_cursor"]))
            // Keep going while this page was all new, or while orders waiting for payment are
            // further back (so they're settled in the order they sold).
            let moreNew = fresh.count == data.count
            let morePending = pending.keys.contains { listed[$0] == nil }
            if cursor == nil || data.isEmpty || !(moreNew || morePending) { break }
        }
        if !new.isEmpty && liveOnly && new.contains(where: { o in
            let sid = str(o["show_id"])
            return !sid.isEmpty && !isLive(sid)
        }) {
            try await checkShows()     // a show may have just started
        }
        let t = now()
        budget = timing.settlePerCheck
        for order in new.reversed() {  // oldest first, in the order they sold
            let oid = str(order["id"])
            if !wanted(order) {
                seen.insert(oid)
                continue
            }
            pending[oid] = Pending(order: order, since: t)
        }
        // Every order not settled yet, oldest first: paid, failed, or still waiting?
        let keys = pending.keys.sorted { a, b in
            let ca = str(pending[a]?.order["created_at"]), cb = str(pending[b]?.order["created_at"])
            if ca != cb { return ca < cb }
            return (Int(a) ?? 0) < (Int(b) ?? 0)
        }
        for oid in keys {
            guard var p = pending[oid] else { continue }
            if let o = listed[oid] {
                p.order = o
            } else if t - (p.checked ?? p.since) > timing.recheckAfter {
                // Scrolled off the newest orders: look it up by itself now and then.
                p.checked = t
                do {
                    p.order = try await client.order(oid)
                } catch let e as WhatnotApiError {
                    if [401, 403, 429].contains(e.status) { throw e }
                }
            }
            pending[oid] = p
            try await settle(oid, now: t)
        }
    }

    private func settle(_ oid: String, now t: Double) async throws {
        guard let p = pending[oid] else { return }
        let state = Payment.state(p.order)
        if state == .waiting {
            if !p.shown && t - p.since > timing.showWaitingAfter {
                pending[oid]?.shown = true
                var s = Payment.sale(p.order, items: try await items(oid))
                s.outcome = .waiting
                onSale(s)
            }
            if t - p.since > timing.waitLimit {
                var s = Payment.sale(p.order, items: try await items(oid))
                pending[oid] = nil
                seen.insert(oid)
                s.outcome = .gaveUp
                onSale(s)
            }
            return
        }
        if budget <= 0 { return }       // the next check (in a second) carries on with it
        budget -= 1
        var s = Payment.sale(p.order, items: try await items(oid))   // (may throw: tried again)
        pending[oid] = nil
        seen.insert(oid)
        s.outcome = state
        onSale(s)
    }

    private func items(_ oid: String) async throws -> [[String: Any]] {
        do {
            return (try await client.orderItems(oid))["data"] as? [[String: Any]] ?? []
        } catch let e as WhatnotApiError {
            if [401, 403, 429].contains(e.status) { throw e }
            return []
        }
    }
}
