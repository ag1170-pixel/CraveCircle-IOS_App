//
//  LibraryLanguage.swift
//  AICookBook
//
//  Created by CraveCircle team.
//

import Foundation

/// The parts of a recipe a language change rewrites. Everything else (photos, servings, owner,
/// source link) is never touched.
struct RecipeText: Codable, Hashable {
    var title: String
    var description: String?
    var ingredients: [IngredientGroup]
    var directions: [DirectionStep]
    var englishIngredients: [IngredientGroup]?

    init(_ recipe: Recipe) {
        title = recipe.title
        description = recipe.description
        ingredients = recipe.ingredients
        directions = recipe.directions
        englishIngredients = recipe.englishIngredients
    }

    func applied(to recipe: Recipe) -> Recipe {
        var out = recipe
        out.title = title
        out.description = description
        out.ingredients = ingredients
        out.directions = directions
        out.englishIngredients = englishIngredients
        return out
    }
}

/// One Library recipe in the chosen recipe language. `original` is the text it came with, so a
/// later switch (Hindi back to English) starts from that, never from a translation of a translation.
/// Kept on this phone only; nothing here is uploaded.
struct LibraryTranslation: Codable, Hashable {
    var language: String        // AppLanguage raw value of `translated`
    var original: RecipeText
    var translated: RecipeText
    /// Which translator rules made `translated` (nil = before versions). Older ones are redone once.
    var version: Int? = LibraryLanguage.translatorVersion
}

enum LibraryLanguage {
    /// Bump when the server's translation improves, so every Library recipe is redone once.
    /// 2: food glossary (2026-12-17): "toast" is toast, not "to roast"; sage, stock, mint, bay leaf.
    /// 3: "caramelised"/"sauteed" no longer left in English on short lines (Marathi, Tamil, Bengali, Telugu).
    /// 4: Indian names in English letters ("kasuri methi", "rajma") no longer left in English.
    /// 5: Telugu "tsp" translated. (Server code: tools/translator; see its README.)
    static let translatorVersion = 5

    /// The server refresh and the built-in catalog put a saved recipe's original text back. When a
    /// recipe shows exactly its original again, put the stored translation back (no network).
    /// Nil when nothing changed.
    static func overlay(_ recipes: [Recipe], _ entries: [String: LibraryTranslation]) -> [Recipe]? {
        guard !entries.isEmpty else { return nil }
        var out = recipes
        var changed = false
        for i in out.indices {
            guard let entry = entries[out[i].id], entry.translated != entry.original,
                  RecipeText(out[i]) == entry.original else { continue }
            out[i] = entry.translated.applied(to: out[i])
            changed = true
        }
        return changed ? out : nil
    }

    /// What a language change translates from: the stored original while the recipe still shows the
    /// original or our translation; the recipe as it is now once the person edited it (their edit
    /// is the new original).
    static func base(of recipe: Recipe, entry: LibraryTranslation?) -> RecipeText {
        let now = RecipeText(recipe)
        if let entry, now == entry.original || now == entry.translated { return entry.original }
        return now
    }

    /// Already shown in `language` but made by older rules or on the phone: only the server's
    /// better version is worth getting, so it is never redone on the phone.
    static func needsServerOnly(_ recipe: Recipe, entry: LibraryTranslation?, language: String) -> Bool {
        guard let entry, entry.language == language, entry.version != translatorVersion else { return false }
        return RecipeText(recipe) == entry.translated
    }

    /// Already in `language` and untouched since: nothing to do.
    static func isDone(_ recipe: Recipe, entry: LibraryTranslation?, language: String) -> Bool {
        guard let entry, entry.language == language, entry.version == translatorVersion else { return false }
        return RecipeText(recipe) == entry.translated
    }

    /// Fixes left by older imports, applied to a recipe's original text once: a leading "- ", "•"
    /// or "2." on a step, and an empty ingredient list next to steps that name the food. Steps are
    /// never shortened. Ingredients are only read back from English steps (other scripts would
    /// guess wrong, and an empty list is better than a wrong one).
    static func repaired(_ text: RecipeText, on recipe: Recipe) -> RecipeText {
        var r = text.applied(to: recipe)
        // Imports only: a list the person typed is theirs.
        if recipe.staysOnThisPhone { r = RecipeFinish.movingStepsOut(r) }
        r.directions = r.directions.compactMap { step in
            var s = step
            s.text = step.text.replacingOccurrences(of: #"^\s*(?:[-–—•*]|\d+[.)])\s+"#, with: "", options: .regularExpression)
            return s.text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : s
        }
        let steps = r.directions.map(\.text).joined(separator: " ")
        let letters = steps.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        if !letters.isEmpty, Double(letters.filter(\.isASCII).count) / Double(letters.count) > 0.9 {
            r = RecipeExtractor.withIngredientsFromSteps(r)
        }
        return RecipeText(r)
    }

    /// The copy that may leave the phone: the original text, so a language change on this phone
    /// never rewrites what other people see. An edit made after translating is sent as written.
    static func uploadCopy(_ recipe: Recipe, entry: LibraryTranslation?) -> Recipe {
        guard let entry, RecipeText(recipe) == entry.translated else { return recipe }
        return entry.original.applied(to: recipe)
    }
}
