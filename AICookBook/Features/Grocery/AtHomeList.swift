//
//  AtHomeList.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  "I have this at home" on the grocery list, as plain rules the screen and the tests share.
//  A food marked at home (salt, haldi, oil) arrives ticked in every dish, keeps its "At home" tag
//  in its place on the list, and never goes in a cart. The list's At home button picks them.
//

import Foundation

enum AtHomeList {
    /// One row per food on the list (salt from three dishes is one row), everyday staples first,
    /// then the rest in list order, with every row of that food so a tick changes them all.
    static func foods(_ rows: [GroceryItem]) -> [(core: String, items: [GroceryItem])] {
        var order: [String] = []
        var byCore: [String: [GroceryItem]] = [:]
        for row in rows {
            let core = GrocerySort.coreName(row.ingredientName)
            guard !core.isEmpty else { continue }
            if byCore[core] == nil { order.append(core) }
            byCore[core, default: []].append(row)
        }
        let staples = order.filter(PantryStaples.isStaple)
        let rest = order.filter { !PantryStaples.isStaple($0) }
        return (staples + rest).map { ($0, byCore[$0] ?? []) }
    }

    /// A name typed in "Things I keep at home", in the same form the list uses to match rows
    /// ("2 tbsp Mustard Oil" -> "mustard oil"). Empty when there's nothing to keep.
    static func core(ofTyped text: String) -> String {
        GrocerySort.coreName(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
