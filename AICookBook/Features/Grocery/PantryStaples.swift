//
//  PantryStaples.swift
//  AICookBook
//
//  Most kitchens already have salt, oil and the everyday masalas. When the person ticks one,
//  the grocery screen asks once, "Always have salt at home?", so the long-press option is
//  found at the moment it is useful instead of being hidden.
//

import Foundation

enum PantryStaples {
    /// Word or two-word names, matched as whole words in the core name ("mustard oil" -> "oil").
    private static let names: Set<String> = [
        "salt", "sugar", "oil", "ghee", "water", "turmeric", "haldi", "cumin", "jeera", "hing",
        "asafoetida", "mustard seeds", "rai", "garam masala", "chilli powder", "chili powder",
        "red chilli powder", "mirchi powder", "coriander powder", "dhania powder", "black pepper",
        "pepper powder", "kasuri methi", "bay leaf", "bay leaves",
    ]

    /// Phrases where a staple word is not the staple: "sugar snap peas", "unsalted butter".
    private static let notIt = ["sugar snap", "unsalted"]

    static func isStaple(_ core: String) -> Bool {
        let words = core.lowercased().split { !$0.isLetter }.map(String.init)
        let text = words.joined(separator: " ")
        guard !notIt.contains(where: { text.contains($0) }) else { return false }
        for i in words.indices {
            if names.contains(words[i]) { return true }
            if i + 1 < words.count, names.contains(words[i] + " " + words[i + 1]) { return true }
            if i + 2 < words.count, names.contains(words[i...i + 2].joined(separator: " ")) { return true }
        }
        return false
    }
}
