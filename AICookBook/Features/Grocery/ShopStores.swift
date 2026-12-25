//
//  ShopStores.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  "Shop this list" (owner call 2026-12-25, when Swiggy closed its MCP to unapproved apps): the
//  grocery list goes to the store the person picks, one item at a time, through each store's own
//  public search link. No sign-in, no partner approval, nothing anyone can switch off. The link
//  opens the store's app when it's installed, else its website.
//

import Foundation

enum ShopStore: String, CaseIterable, Identifiable {
    case instamart, zepto, blinkit, bigbasket

    var id: String { rawValue }

    var title: String {
        switch self {
        case .instamart: "Instamart"
        case .zepto: "Zepto"
        case .blinkit: "Blinkit"
        case .bigbasket: "BigBasket"
        }
    }

    /// The store's own search page for one item.
    func searchURL(for term: String) -> URL? {
        var parts: URLComponents?
        switch self {
        case .instamart: parts = URLComponents(string: "https://www.swiggy.com/instamart/search")
        case .zepto: parts = URLComponents(string: "https://www.zeptonow.com/search")
        case .blinkit: parts = URLComponents(string: "https://blinkit.com/s/")
        case .bigbasket: parts = URLComponents(string: "https://www.bigbasket.com/ps/")
        }
        let key = (self == .instamart || self == .zepto) ? "query" : "q"
        parts?.queryItems = [URLQueryItem(name: key, value: term)]
        return parts?.url
    }

    static let storageKey = "shop_store"
    static var saved: ShopStore { UserDefaults.standard.string(forKey: storageKey).flatMap(ShopStore.init) ?? .instamart }
}

/// The list as you'd shop it: one line per food (salt from three dishes is one line), what to type
/// in a store's search, and how much the recipes need. Ticked rows (bought, or kept at home) stay out.
enum ShopList {
    struct Line: Identifiable, Equatable {
        let id: String
        /// What the store search gets: the food in English, no amounts or prep words.
        let term: String
        /// What the row shows next to it: "500 g", "2 + 1 tbsp", or "".
        let amount: String
    }

    static func lines(_ items: [GroceryItem]) -> [Line] {
        GrocerySort.merged(items.filter { !$0.checked }).compactMap { row in
            let term = searchTerm(GrocerySort.mergeKey(row.items[0].shoppingName))
            guard !term.isEmpty else { return nil }
            let amount = GrocerySort.combinedAmount(row.items.map { GrocerySort.splitQuantity($0.shoppingName).qty })
            return Line(id: row.id, term: term, amount: amount)
        }
    }

    /// "ghee or butter" finds nothing as one search: the first choice is searched.
    static func searchTerm(_ food: String) -> String {
        let first = food.components(separatedBy: " or ").first ?? food
        return first.trimmingCharacters(in: .whitespaces)
    }

    /// Plain text to paste into a store's search box, WhatsApp or notes.
    static func text(_ lines: [Line]) -> String {
        lines.map { $0.amount.isEmpty ? "• \($0.term)" : "• \($0.term) (\($0.amount))" }.joined(separator: "\n")
    }
}
