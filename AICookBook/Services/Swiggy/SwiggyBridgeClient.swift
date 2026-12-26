//
//  SwiggyBridgeClient.swift
//  CraveCircle (AICookBook)
//
//  Talks to the Swiggy MCP bridge (tools/swiggy-bridge/bridge.py), which runs on the homelab
//  behind import.cravecircle.cc/swiggy, so no Mac has to be on. Every request says which
//  person is asking (SwiggyAccount); the bridge uses that person's own Swiggy sign-in. The bridge holds the user's Swiggy sign-in and calls Swiggy's MCP servers
//  (Instamart, Food, Dineout); the app only sends ingredient names or a dish and shows results.
//  Prototype for Swiggy Food for Thought 2.0. Nothing here places an order: checkout stays in
//  the Swiggy app with the user.
//

import Foundation

enum SwiggyBridgeClient {
    /// The homelab bridge (import.cravecircle.cc/swiggy) when this build has its key in
    /// Config/Local.xcconfig; otherwise a bridge running on this Mac, which the Simulator reaches
    /// at localhost. UserDefaults `swiggy_bridge_url` overrides both for testing.
    static var baseURL: URL {
        if let saved = UserDefaults.standard.string(forKey: "swiggy_bridge_url"), let url = URL(string: saved) {
            return url
        }
        if bridgeKey != nil, let configured = plistValue("SwiggyBridgeURL"), let url = URL(string: configured) {
            return url
        }
        return URL(string: "http://localhost:8787")!
    }

    /// Sent as X-Bridge-Key. Nil when the build has no key (local bridge needs none).
    private static var bridgeKey: String? { plistValue("SwiggyBridgeKey") }

    private static func plistValue(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed.hasPrefix("$(") ? nil : trimmed
    }

    enum BridgeError: LocalizedError {
        /// This person hasn't signed in to their Swiggy account (or the sign-in expired).
        case notConnected
        case unreachable
        /// The bridge's server (the homelab, or its Cloudflare tunnel) is down. Not Swiggy.
        case offline
        case timedOut
        /// Swiggy is rate-limiting; the bridge pauses calls for `retryAfter` seconds.
        case busy(retryAfter: Int)
        /// Their Swiggy account has no delivery address yet.
        case noAddress
        /// Swiggy itself turns CraveCircle away (403 at its front door, since 2026-12-24): our
        /// server is fine and waiting a few minutes won't help.
        case swiggyRefused
        case server(String)

        var errorDescription: String? {
            switch self {
            case .notConnected: return "Connect your Swiggy account to fill your cart."
            case .unreachable: return "Couldn't connect. Check your internet and try again."
            case .offline: return "The CraveCircle cart server is offline right now, so the cart can't fill. Your list is saved. Try again in a few minutes."
            case .timedOut: return "Swiggy is taking too long to answer. Try again in a minute."
            case .busy: return "Swiggy is busy right now. We'll fill your cart as soon as it answers."
            case .noAddress: return "Add a delivery address in Swiggy first."
            case .swiggyRefused: return "Swiggy isn't taking carts from CraveCircle right now. Your list is saved here, so you can shop it in the Swiggy app or try again later."
            case .server(let message): return message
            }
        }

        /// How long to wait before trying again on our own; nil when retrying won't help.
        var retryDelay: Duration? {
            switch self {
            case .busy(let seconds): return .seconds(max(seconds, 30) + 5)
            case .timedOut, .unreachable, .offline: return .seconds(60)
            case .server, .notConnected, .noAddress, .swiggyRefused: return nil
            }
        }
    }

    private struct BusyBody: Decodable { let retryAfter: Int? }
    private struct NotConnectedBody: Decodable { let code: String? }
    private struct ErrorCodeBody: Decodable { let code: String?; let error: String? }

    // MARK: Swiggy sign-in (each user's own account)

    private struct ConnectReply: Decodable { let loginUrl: String }
    private struct StatusReply: Decodable { let connected: Bool? }

    /// Swiggy's sign-in page for this device, started by the bridge.
    static func connectURL() async throws -> URL {
        let reply: ConnectReply = try await post("connect", body: [:])
        guard let url = URL(string: reply.loginUrl) else { throw BridgeError.server("Couldn't start Swiggy sign-in.") }
        return url
    }

    static func connectionStatus() async throws -> Bool {
        let reply: StatusReply = try await send("status", method: "GET", body: nil)
        return reply.connected ?? false
    }

    static func disconnect() async throws {
        let _: StatusReply = try await post("disconnect", body: [:])
    }

    struct SavedAddress: Codable, Hashable, Identifiable {
        let id: String
        let label: String
        let addressLine: String
        let isDefault: Bool

        var displayLabel: String {
            label.isEmpty ? "Saved address" : label
        }
    }

    struct AddressesReply: Codable, Equatable {
        let addresses: [SavedAddress]
        let selectedId: String?
    }

    static func addresses() async throws -> AddressesReply {
        try await send("addresses", method: "GET", body: nil)
    }

    struct BillLine: Codable, Hashable {
        let label: String
        let value: String
    }

    struct CartLine: Codable, Hashable, Identifiable {
        let query: String
        let spinId: String
        let skuId: String
        let name: String
        let variant: String?            // Swiggy's pack size ("200 g"); nil in demo
        let need: String?               // what the recipe needs ("300g"), from the grocery list
        let packAmount: Double?         // one pack in g or ml ("200 g x 2" -> 400); nil if unreadable
        let packUnit: String?           // "g" or "ml"
        let needAmount: Double?         // `need` in the same unit (spoons/cups ~1 ml = 1 g); nil for counts
        var quantity: Int
        let maxQuantity: Int?
        /// "Only 1 in stock": Swiggy had fewer than asked. The rest, if anything else matched, is
        /// another line for the same food.
        var stockNote: String? = nil
        let price: Double
        let mrp: Double
        let imageUrl: String?
        var id: String { spinId }
    }

    struct InstamartCart: Codable {
        let mode: String
        var addressId: String? = nil
        let address: String
        let eta: String?                // "12 mins", from Instamart's delivery estimate
        let lines: [CartLine]
        let notFound: [String]
        let skipped: [String]?          // past the bridge's per-cart limit; add these in Swiggy
        let bill: [BillLine]
        let toPay: String?
        let warnings: [String]
        var isDemo: Bool { mode != "live" }
        var itemTotal: Double { lines.reduce(0) { $0 + $1.price * Double($1.quantity) } }
        var savings: Double { lines.reduce(0) { $0 + max(0, $1.mrp - $1.price) * Double($1.quantity) } }
    }

    struct FoodItem: Codable, Hashable, Identifiable {
        let name: String
        let restaurant: String
        let price: Double?
        let rating: String?
        let imageUrl: String?
        var id: String { restaurant + name }
    }

    struct FoodResults: Codable {
        let mode: String
        let items: [FoodItem]
        var isDemo: Bool { mode != "live" }
    }

    struct DineoutPlace: Codable, Hashable, Identifiable {
        let name: String
        let area: String
        let cuisine: String
        let rating: String
        let costForTwo: String
        let distance: String
        let offer: String?
        let imageUrl: String?
        var id: String { name + area }
    }

    struct DineoutResults: Codable {
        let mode: String
        let places: [DineoutPlace]
        var isDemo: Bool { mode != "live" }
    }

    /// Turns a grocery-list name into what you'd type in Instamart's search box:
    /// "inch ginger piece" -> "ginger", "garlic clove" -> "garlic". Nil for things you don't buy (water).
    static func searchTerm(for name: String) -> String? {
        let fillers: Set<String> = [
            "inch", "inches", "piece", "pieces", "clove", "cloves", "sprig", "sprigs", "pod", "pods",
            "pinch", "handful", "few", "some", "bunch", "stalk", "stalks", "leaf", "leaves", "leave",
            "taste", "to", "of", "a", "an", "for", "garnish", "optional", "as", "needed", "required",
            // Words that send Instamart's search the wrong way ("canned tomato" -> canned fish).
            "artisan", "canned", "tinned", "ball", "balls", "store", "bought", "good", "quality",
        ]
        // Phrases where the leaf IS the product. Merged names arrive singular ("curry leave").
        let keepPhrases: [(match: String, search: String)] = [
            ("bay lea", "bay leaf"), ("curry lea", "curry leaves"), ("coriander lea", "coriander leaves"),
            ("mint lea", "mint leaves"), ("fenugreek lea", "fenugreek leaves"), ("basil lea", "basil leaves"),
            ("kasuri methi", "kasuri methi"), ("cinnamon stick", "cinnamon stick"), ("spring onion", "spring onion"),
        ]
        let lower = name.lowercased()
        if let phrase = keepPhrases.first(where: { lower.contains($0.match) }) { return phrase.search }
        let words = lower.split { !$0.isLetter }.map(String.init).filter { !fillers.contains($0) }
        let term = words.joined(separator: " ")
        let notBought: Set<String> = ["water", "hot water", "warm water", "cold water", "ice", "ice cubes"]
        guard !term.isEmpty, !notBought.contains(term) else { return nil }
        return term
    }

    /// One thing to buy: the search name and how much the recipe needs ("ginger", "100g").
    struct WantedItem: Hashable {
        let name: String
        let need: String?
        /// How many people the dish is for, when its recipe gives no amount for this food. The
        /// bridge turns it into a typical amount, so more people means more packs.
        var people: Int? = nil
        /// Servings cooked over the dish's own servings (made for 4, cooking for 11: 2.75). For a
        /// food the bridge can't weigh (a spice), its pack is bought that many times.
        var scale: Double? = nil
    }

    /// Builds a real Instamart cart in the user's Swiggy account. The bridge picks the pack and
    /// count that covers each `need` when it can read both amounts.
    static func instamartCart(for items: [WantedItem], mode: ShopMode = .value,
                              addressId: String? = nil) async throws -> InstamartCart {
        let body: [[String: Any]] = items.map { item in
            var entry: [String: Any] = ["name": item.name]
            if let need = item.need, !need.isEmpty { entry["need"] = need }
            if let people = item.people, people > 0 { entry["people"] = people }
            if let scale = item.scale, scale > 0 { entry["scale"] = (scale * 100).rounded() / 100 }
            return entry
        }
        var payload: [String: Any] = ["items": body, "mode": mode.rawValue]
        if let addressId, !addressId.isEmpty { payload["addressId"] = addressId }
        return try await post("instamart/cart", body: payload)
    }

    struct CartPeek: Decodable, Equatable {
        let spinIds: [String]
        let demo: Bool?

        /// True when the bridge answered in demo mode (no live Swiggy cart exists).
        var isDemo: Bool { demo == true }

        /// Only live peeks with missing lines should invalidate the cached cart.
        func needsRebuild(for lineSpinIds: [String]) -> Bool {
            !isDemo && !Set(lineSpinIds).isSubset(of: Set(spinIds))
        }
    }

    /// The products Swiggy really holds in this person's cart right now.
    static func cartSpinIDs() async throws -> CartPeek {
        try await post("instamart/peek", body: [:])
    }

    /// The whole cart with new quantities; a line left out (or at 0) is removed.
    static func updateCart(_ lines: [CartLine], addressId: String? = nil) async throws -> InstamartCart {
        let items: [[String: Any]] = lines.map { ["spinId": $0.spinId, "skuId": $0.skuId, "quantity": $0.quantity] }
        var payload: [String: Any] = ["items": items]
        if let addressId, !addressId.isEmpty { payload["addressId"] = addressId }
        return try await post("instamart/update", body: payload)
    }

    static func food(for dish: String) async throws -> FoodResults {
        try await post("food/search", body: ["query": dish])
    }

    static func dineout(for dish: String) async throws -> DineoutResults {
        try await post("dineout/search", body: ["query": dish])
    }

    private struct ErrorBody: Decodable { let error: String }

    private static func post<T: Decodable>(_ path: String, body: [String: Any]) async throws -> T {
        try await send(path, method: "POST", body: body)
    }

    private static func send<T: Decodable>(_ path: String, method: String, body: [String: Any]?) async throws -> T {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bridgeKey { request.setValue(bridgeKey, forHTTPHeaderField: "X-Bridge-Key") }
        // Which person's Swiggy account to use (see SwiggyAccount). Not a password or token.
        request.setValue(SwiggyAccount.deviceSecret(), forHTTPHeaderField: "X-Swiggy-User")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        request.timeoutInterval = 90          // a live cart searches each item in turn
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await AppNetwork.session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw BridgeError.timedOut
        } catch {
            throw error is CancellationError || (error as? URLError)?.code == .cancelled
                ? CancellationError() : BridgeError.unreachable
        }
        guard let http = response as? HTTPURLResponse else { throw BridgeError.unreachable }
        guard http.statusCode == 200 else {
            let err = classifyError(statusCode: http.statusCode, data: data)
            if case .notConnected = err {
                await SwiggyAccount.shared.markDisconnected()
            }
            throw err
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func classifyError(statusCode: Int, data: Data) -> BridgeError {
        // Swiggy refusing us: the new bridge says so; an older bridge passed Swiggy's 403 on as 502.
        let coded = try? JSONDecoder().decode(ErrorCodeBody.self, from: data)
        if coded?.code == "swiggy_refused" || (coded?.error ?? "").contains("Swiggy MCP HTTP 403") {
            return .swiggyRefused
        }
        if statusCode == 401,
           (try? JSONDecoder().decode(NotConnectedBody.self, from: data))?.code == "swiggy_not_connected" {
            return .notConnected
        }
        if statusCode == 409,
           (try? JSONDecoder().decode(NotConnectedBody.self, from: data))?.code == "no_address" {
            return .noAddress
        }
        if statusCode == 503 || statusCode == 429 {
            return .busy(retryAfter: (try? JSONDecoder().decode(BusyBody.self, from: data))?.retryAfter ?? 60)
        }
        let bridgeMessage = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // 502/504 and Cloudflare's 520-530 mean our server is down ONLY when the response came from
        // the gateway/tunnel (empty/HTML), not when bridge.py itself returned a Swiggy JSON error.
        if statusCode == 502 || statusCode == 504 || (520...530).contains(statusCode) {
            if let bridgeMessage, !bridgeMessage.isEmpty {
                return .server(friendlySwiggyMessage(bridgeMessage))
            }
            return .offline
        }
        if let bridgeMessage, !bridgeMessage.isEmpty {
            return .server(friendlySwiggyMessage(bridgeMessage))
        }
        return .server("Swiggy didn't answer (\(statusCode)). Try again.")
    }

    private static func friendlySwiggyMessage(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("all items in your cart are currently out of stock") || lower.contains("out of stock") {
            return "Instamart says these items are out of stock at your delivery address right now (the store may be closed). Try again later or check your address in Swiggy."
        }
        return raw.replacingOccurrences(
            of: #"^(?:update_cart|get_cart|search_products):\s*"#,
            with: "",
            options: .regularExpression
        )
    }
}
