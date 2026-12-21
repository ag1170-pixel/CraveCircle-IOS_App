//
//  RecipeFinish.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  The last check on every imported recipe, whichever door it came through (reel, photo, website,
//  server). After it: no blank ingredient or step, no empty group, steps numbered 1, 2, 3, the
//  ingredient list read back from the steps when a source had none, and a serving count that is
//  the source's own or a sensible guess. Pure, tested.
//

import Foundation

enum RecipeFinish {
    /// `source`: the caption, transcript and on-screen text, to read "serves 4" from.
    static func finish(_ recipe: Recipe, source: String = "", servingsKnown: Bool = false) -> Recipe {
        var out = clean(recipe)
        if out.ingredients.isEmpty { out = clean(RecipeExtractor.withIngredientsFromSteps(out)) }
        if let stated = statedServings(in: source) {
            out.servings = stated
        } else if !servingsKnown || out.servings == nil {
            out.servings = likelyServings(out)
        }
        return out
    }

    /// Fill what `recipe` is missing from a second reading of the same source.
    static func filled(_ recipe: Recipe, from second: Recipe) -> Recipe {
        var out = clean(recipe)
        let other = clean(second)
        if out.ingredients.isEmpty { out.ingredients = other.ingredients }
        if out.directions.isEmpty { out.directions = other.directions }
        return out
    }

    static func clean(_ recipe: Recipe) -> Recipe {
        var out = recipe
        let shown = recipe.ingredients.map(\.items), english = recipe.englishIngredients?.map(\.items)
        // The English copy is matched to the shown lines by position: drop from both together.
        let paired = english.map { $0.map(\.count) == shown.map(\.count) } ?? false
        var groups: [IngredientGroup] = [], englishGroups: [IngredientGroup] = []
        for (g, group) in recipe.ingredients.enumerated() {
            let keep = group.items.indices.filter { IngredientListFormat.isDisplayableIngredient(group.items[$0]) }
            guard !keep.isEmpty else { continue }
            var copy = group
            copy.items = keep.map { group.items[$0] }
            groups.append(copy)
            if paired, let english {
                copy.items = keep.map { english[g][$0] }
                englishGroups.append(copy)
            }
        }
        out.ingredients = groups
        if paired { out.englishIngredients = englishGroups }
        out.directions = recipe.directions.sorted { $0.stepIndex < $1.stepIndex }
            .filter { isRealStep($0.text) }
            .enumerated().map { i, step in
                var copy = step
                copy.stepIndex = i + 1
                copy.section = step.section.flatMap { hasLetters($0) ? $0 : nil }
                return copy
            }
        return out
    }

    /// Something to do is written there: not "", "•", "3." or "Step 2:".
    static func isRealStep(_ text: String) -> Bool {
        hasLetters(text.replacingOccurrences(of: #"^\s*step\s*\d*\s*[:.)\-]*"#, with: "", options: [.regularExpression, .caseInsensitive]))
    }

    private static func hasLetters(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.letters.contains($0) }
    }

    // MARK: Servings

    /// "Serves 4", "Servings: 4-6", "makes 4 servings", "for 4 people".
    static func statedServings(in text: String) -> Int? {
        let patterns = [#"\b(?:serves|feeds|servings?|serving size)\s*[:\-]?\s*(\d{1,2})(?:\s*(?:-|–|to)\s*(\d{1,2}))?\b(?!\s*(?:g|gm|grams?|ml|oz|kcal|cal|cups?)\b)"#,
                        #"\b(\d{1,2})(?:\s*(?:-|–|to)\s*(\d{1,2}))?\s*(?:servings|portions)\b"#,
                        #"\bfor\s+(\d{1,2})(?:\s*(?:-|–|to)\s*(\d{1,2}))?\s*(?:people|persons|members)\b"#]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            let ns = text as NSString
            guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { continue }
            let n = (1...2).compactMap { m.range(at: $0).location == NSNotFound ? nil : Int(ns.substring(with: m.range(at: $0))) }
            let count = n.reduce(0, +) / max(n.count, 1)
            if (1...30).contains(count) { return count }
        }
        return nil
    }

    /// Nobody said how many it feeds. Every reel used to be saved as 2, so a kilo of chicken read
    /// as two huge plates. About 500 kcal of food is one plate.
    static func likelyServings(_ recipe: Recipe) -> Int {
        var whole = recipe
        whole.servings = 1
        let kcal = NutritionEstimator.estimate(for: whole).calories
        guard kcal > 0 else { return 2 }
        return min(max(Int((kcal / 500).rounded()), 1), 8)
    }
}
