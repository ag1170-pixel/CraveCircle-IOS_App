//
//  SwiggyBridgeClient.swift
//  CraveCircle (AICookBook)
//
//  Talks to the Swiggy MCP bridge (tools/swiggy-bridge/bridge.py) running on the Mac next to the
//  Simulator. The bridge holds the user's Swiggy sign-in and calls Swiggy's MCP servers
//  (Instamart, Food, Dineout); the app only sends ingredient names or a dish and shows results.
//  Prototype for Swiggy Food for Thought 2.0. Nothing here places an order: checkout stays in
//  the Swiggy app with the user.
//

import Foundation

enum SwiggyBridgeClient {
    /// The Simulator shares the Mac's localhost. A phone build can point this at the Mac's LAN
    /// address with `defaults`/UserDefaults key `swiggy_bridge_url`.
    static var baseURL: URL {
        let saved = UserDefaults.standard.string(forKey: "swiggy_bridge_url")
        return URL(string: saved ?? "http://localhost:8787") ?? URL(string: "http://localhost:8787")!
    }

    enum BridgeError: LocalizedError {
        case unreachable
        case server(String)

        var errorDescription: String? {
            switch self {
            case .unreachable: return "Couldn't reach Swiggy. Start the Swiggy bridge on your Mac and try again."
            case .server(let message): return message
            }
        }
    }

    struct BillLine: Codable, Hashable {
        let label: String
        let value: String
    }

    struct CartLine: Codable, Hashable, Identifiable {
        let query: String
        let name: String
        let variant: String?
        let quantity: Int
        let price: Double
        let mrp: Double
        let imageUrl: String?
        var id: String { query + name }
    }

    struct InstamartCart: Codable {
        let mode: String
        let address: String
        let lines: [CartLine]
        let notFound: [String]
        let skipped: [String]?          // past the bridge's per-cart limit; add these in Swiggy
        let bill: [BillLine]
        let toPay: String?
        let warnings: [String]
        var isDemo: Bool { mode != "live" }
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
            "pinch", "handful", "few", "some", "bunch", "stalk", "stalks", "leaf", "leaves", "taste",
            "to", "of", "a", "an", "for", "garnish", "optional", "as", "needed", "required",
        ]
        let keepPhrases = ["bay leaf", "curry leaves", "curry leaf", "coriander leaves", "mint leaves",
                           "fenugreek leaves", "kasuri methi", "cinnamon stick", "spring onion"]
        let lower = name.lowercased()
        if let phrase = keepPhrases.first(where: lower.contains) { return phrase }   // "inch cinnamon stick" -> "cinnamon stick"
        let words = lower.split { !$0.isLetter }.map(String.init).filter { !fillers.contains($0) }
        let term = words.joined(separator: " ")
        let notBought: Set<String> = ["water", "hot water", "warm water", "cold water", "ice", "ice cubes"]
        guard !term.isEmpty, !notBought.contains(term) else { return nil }
        return term
    }

    /// Builds a real Instamart cart in the user's Swiggy account from ingredient names.
    static func instamartCart(for names: [String]) async throws -> InstamartCart {
        try await post("instamart/cart", body: ["items": names])
    }

    static func food(for dish: String) async throws -> FoodResults {
        try await post("food/search", body: ["query": dish])
    }

    static func dineout(for dish: String) async throws -> DineoutResults {
        try await post("dineout/search", body: ["query": dish])
    }

    private struct ErrorBody: Decodable { let error: String }

    private static func post<T: Decodable>(_ path: String, body: [String: Any]) async throws -> T {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 90          // a live cart searches each item in turn
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw BridgeError.unreachable
        }
        guard let http = response as? HTTPURLResponse else { throw BridgeError.unreachable }
        guard http.statusCode == 200 else {
            let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error
            throw BridgeError.server(message ?? "Swiggy didn't answer (\(http.statusCode)). Try again.")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
