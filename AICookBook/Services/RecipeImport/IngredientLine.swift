//
//  IngredientLine.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Is this line in an ingredient list really an ingredient? Captions run the list straight into the
//  method, and "How to make" with a paragraph of steps ended up as checkboxes under the food
//  (2026-12-21). Pure, tested.
//

import Foundation

enum IngredientLine: Equatable {
    case ingredient
    /// "Ingredients", "How to make", "Method": says what follows, is not food.
    case heading(startsMethod: Bool)
    /// Something to do: it belongs in the steps.
    case step

    /// `inMethod`: a "How to make" was seen above, so only a line with an amount is still food.
    static func kind(_ line: String, inMethod: Bool = false) -> IngredientLine {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = text.lowercased().trimmingCharacters(in: CharacterSet.letters.union(.nonBaseCharacters).inverted)
        if methodHeadings.contains(bare) { return .heading(startsMethod: true) }
        if listHeadings.contains(bare) { return .heading(startsMethod: false) }

        // "1. Mix the flour": a numbered step. "1.5 cups" and "2 cups" are amounts.
        let numbered = text.range(of: #"^\s*(?:step\s*)?\d{1,2}\s*[.):]\s+(?=\D)"#, options: [.regularExpression, .caseInsensitive])
        let body = numbered.map { String(text[$0.upperBound...]) } ?? text
        let words = body.lowercased().split { $0.isWhitespace || $0 == "," }.map(String.init)
        let hasAmount = body.range(of: #"^\s*(?:\d|[½¼¾⅓⅔⅛]|(?:an?|one|two|three|four|half|pinch|handful)\b)"#,
                                   options: [.regularExpression, .caseInsensitive]) != nil
        guard !hasAmount else { return .ingredient }
        if inMethod, words.count >= 3 { return .step }

        // Two sentences or more is writing, in any language ("।" ends a Hindi sentence).
        let sentences = body.split { ".!?।".contains($0) }.filter { $0.split(separator: " ").count >= 3 }.count
        if sentences >= 2, words.count >= 10 { return .step }
        if body.contains("।"), words.count >= 5 { return .step }

        guard let first = words.first?.trimmingCharacters(in: CharacterSet.letters.inverted), words.count >= 4 else { return .ingredient }
        let second = words[1].trimmingCharacters(in: CharacterSet.letters.inverted)
        if openers.contains(first) || (first == "let" && second.hasPrefix("us")) || first == "let's" || first == "let’s" { return .step }
        // "Mix vegetables, 1 cup" and "Bake beans" are foods; "Mix the flour" is not.
        if verbs.contains(first), pointers.contains(second) || (words.count >= 7 && !mixedFoods.contains(second)) { return .step }
        return .ingredient
    }

    private static let methodHeadings: Set<String> = [
        "how to make", "how to make it", "how to cook", "how to prepare", "method", "the method", "directions", "direction",
        "instructions", "instruction", "steps", "preparation", "procedure", "recipe steps", "cooking method", "making",
        "विधि", "बनाने की विधि", "बनाने का तरीका", "तरीका", "कैसे बनाएं", "कृती", "செய்முறை", "తయారీ విధానం", "প্রণালী",
    ]
    private static let listHeadings: Set<String> = [
        "ingredients", "ingredient", "ingredients list", "you will need", "you'll need", "what you need", "what you'll need",
        "recipe", "full recipe", "सामग्री", "साहित्य", "பொருட்கள்", "కావలసినవి", "উপকরণ",
    ]
    private static let openers: Set<String> = ["first", "firstly", "then", "next", "now", "finally", "lastly", "meanwhile", "afterwards"]
    private static let verbs: Set<String> = [
        "add", "mix", "stir", "heat", "pour", "cook", "bake", "boil", "whisk", "combine", "preheat", "put", "place", "take",
        "remove", "serve", "let", "knead", "cover", "transfer", "spread", "sprinkle", "garnish", "blend", "grind", "marinate",
        "simmer", "repeat", "keep", "melt", "fold", "roll", "fry", "chop", "cut", "drain", "rinse", "soak", "wash", "beat",
        "bring", "turn", "divide", "shape", "chill", "refrigerate", "rest", "set", "saute", "sauté", "grease", "line",
    ]
    private static let pointers: Set<String> = ["the", "a", "an", "it", "them", "this", "all", "in", "into", "on", "to", "until",
                                                "for", "with", "everything", "your", "some", "well", "together", "over", "up"]
    private static let mixedFoods: Set<String> = ["vegetable", "vegetables", "veg", "veggies", "herb", "herbs", "spice", "spices",
                                                  "nuts", "fruit", "fruits", "berries", "greens", "salad", "dal", "seeds"]
}
