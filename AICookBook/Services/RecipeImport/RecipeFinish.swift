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
        var out = clean(movingStepsOut(clean(recipe)))
        if out.ingredients.isEmpty { out = clean(RecipeExtractor.withIngredientsFromSteps(out)) }
        // A website's own list is complete; a reel's often forgets the bread of the toast.
        if !servingsKnown { out = addingFoodsFromSteps(out) }
        if let stated = statedServings(in: source) {
            out.servings = stated
        } else if !servingsKnown || out.servings == nil {
            out.servings = likelyServings(out)
        }
        return out
    }

    /// A recipe title reads like one: no " | how to make…" search-engine tail, first letter a
    /// capital ("paneer bhurji recipe | how to…" -> "Paneer bhurji recipe"). Nothing else changes.
    static func titled(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let head = trimmed.components(separatedBy: " | ").first?.trimmingCharacters(in: .whitespaces) ?? trimmed
        let kept = head.isEmpty ? trimmed : head
        return kept.prefix(1).uppercased() + kept.dropFirst()
    }

    /// Fill what `recipe` is missing from a second reading of the same source.
    static func filled(_ recipe: Recipe, from second: Recipe) -> Recipe {
        var out = clean(movingStepsOut(clean(recipe)))
        let other = clean(movingStepsOut(clean(second)))
        if out.ingredients.isEmpty { out.ingredients = other.ingredients }
        if out.directions.isEmpty { out.directions = other.directions }
        return out
    }

    /// Steps and headings that landed in the ingredient list: headings go, steps go to the steps
    /// (unless they are already there). "How to make" and a paragraph used to be checkboxes.
    static func movingStepsOut(_ recipe: Recipe) -> Recipe {
        let shown = recipe.ingredients.map(\.items), english = recipe.englishIngredients?.map(\.items)
        let paired = english.map { $0.map(\.count) == shown.map(\.count) } ?? false
        var out = recipe, englishGroups = recipe.englishIngredients ?? []
        var steps: [String] = [], inMethod = false
        for g in shown.indices {
            var keep: [Int] = []
            for i in shown[g].indices {
                // Judged in English when there is a copy: the rules know more English.
                switch IngredientLine.kind(paired ? english?[g][i] ?? shown[g][i] : shown[g][i], inMethod: inMethod) {
                case .ingredient: keep.append(i)
                case .heading(let startsMethod): inMethod = startsMethod
                case .step: steps.append(shown[g][i])
                }
            }
            out.ingredients[g].items = keep.map { shown[g][$0] }
            if paired, let english { englishGroups[g].items = keep.map { english[g][$0] } }
        }
        guard out.ingredients != recipe.ingredients else { return recipe }
        if paired { out.englishIngredients = englishGroups }
        let known = Set(recipe.directions.flatMap { FoodTable.words($0.text) })
        let new = steps.flatMap(sentences).filter { step in
            let words = FoodTable.words(step)
            return Double(words.filter { !known.contains($0) }.count) > Double(words.count) * 0.25 || known.isEmpty
        }
        // The list comes before the method in a caption, so what ran over is how it starts.
        out.directions = (new + recipe.directions.sorted { $0.stepIndex < $1.stepIndex }.map(\.text)).enumerated().map { i, text in
            let old = i >= new.count ? recipe.directions.sorted { $0.stepIndex < $1.stepIndex }[i - new.count] : nil
            return DirectionStep(stepIndex: i + 1, text: text, section: old?.section)
        }
        return clean(out)
    }

    /// One step per sentence, so a paragraph reads as steps.
    private static func sentences(_ text: String) -> [String] {
        let tidy = text.replacingOccurrences(of: #"^\s*(?:step\s*)?\d{1,2}\s*[.):]\s+(?=\D)"#, with: "", options: [.regularExpression, .caseInsensitive])
        let marked = tidy.replacingOccurrences(of: #"([.!?।])\s+(?=\S)"#, with: "$1\n", options: .regularExpression)
        return marked.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func clean(_ recipe: Recipe) -> Recipe {
        var out = recipe
        out.title = titled(recipe.title)
        let shown = recipe.ingredients.map(\.items), english = recipe.englishIngredients?.map(\.items)
        // The English copy is matched to the shown lines by position: drop from both together.
        let paired = english.map { $0.map(\.count) == shown.map(\.count) } ?? false
        var groups: [IngredientGroup] = [], englishGroups: [IngredientGroup] = []
        for (g, group) in recipe.ingredients.enumerated() {
            let keep = group.items.indices.filter {
                IngredientListFormat.isDisplayableIngredient(group.items[$0])
                    && !isTool(paired ? english?[g][$0] ?? "" : group.items[$0])
            }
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

    /// Foods the steps use that the list forgot, added to the end of it. What the dish is only
    /// served with ("serve with rice") is not part of it.
    static func addingFoodsFromSteps(_ recipe: Recipe) -> Recipe {
        guard !recipe.ingredients.isEmpty else { return recipe }
        let steps = recipe.directions.map {
            $0.text.replacingOccurrences(of: #"\b(?:serve|enjoy|garnish|goes (?:well|great)|pair)\b.*"#, with: "",
                                         options: [.regularExpression, .caseInsensitive])
        }
        var listed = Set(recipe.ingredients.flatMap(\.items).flatMap(FoodTable.words))
        var foods = recipe.ingredients.flatMap(\.items).compactMap(FoodTable.match)
        var missing: [String] = []
        for line in RecipeExtractor.ingredientsNamed(in: steps) {
            let words = FoodTable.words(line)
            guard let food = FoodTable.match(line), food.kcal > 0 || words.contains("salt"),
                  let name = words.last, !listed.contains(name),
                  !foods.contains(where: { $0.kcal == food.kcal && $0.carbs == food.carbs && $0.protein == food.protein }) else { continue }
            listed.insert(name)
            foods.append(food)
            missing.append(line)
        }
        guard !missing.isEmpty else { return recipe }
        var out = recipe
        out.ingredients[out.ingredients.count - 1].items += missing
        return out
    }

    /// "1 squeeze bottle", "piping bag": websites list these with the food.
    static func isTool(_ line: String) -> Bool {
        line.range(of: #"\b(?:squeeze|sauce) bottles?\b|\bpiping bags?\b|\bzip ?-?lock\b|\b(?:parchment|baking|butter) paper\b|\btooth ?picks?\b|\b(?:muffin|cupcake) (?:liners?|tins?)\b|\bcookie cutters?\b|\bcling (?:film|wrap)\b|\bskewers?$"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Something to do is written there: not "", "•", "3.", "Step 2:" or a bare "Hint-.".
    static func isRealStep(_ text: String) -> Bool {
        hasLetters(ReelCaption.withoutHashtags(text).replacingOccurrences(of: #"^\s*(?:step\s*\d*|(?:hints?|notes?|tips?|optional)\W*$)\s*[:.)\-]*"#, with: "",
                                             options: [.regularExpression, .caseInsensitive]))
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
        return min(max(Int((kcal / 500).rounded()), 1), 12)
    }

    /// Reels saved before servings were read were all "2", so a tray of cookies said 2,554 kcal
    /// each. Nil unless the recipe is one of those and the number is impossible for one plate.
    static func correctedServings(_ recipe: Recipe) -> Int? {
        guard recipe.staysOnThisPhone, recipe.servings == 2,
              NutritionEstimator.estimate(for: recipe).calories > 1_500 else { return nil }
        return likelyServings(recipe)
    }
}
