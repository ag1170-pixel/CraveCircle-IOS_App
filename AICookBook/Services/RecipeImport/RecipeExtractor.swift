//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: RecipeExtractor.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Structured recipe extraction engine powered by Apple Intelligence on-device Foundation Models.
//
// 2. ARCHITECTURAL ROLE:
//    Converts unstructured raw transcription and OCR text into a validated, typed Recipe struct using guided generation.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "RecipeExtractor is our AI core. On iOS 26 with Apple Intelligence, it uses guided generation (@Generable) with the on-device Foundation Models LLM. Instead of parsing messy text, the LLM outputs a guaranteed Swift struct. On older devices, it falls back to an intelligent regex parser."
//
// ==============================================================================
//

//
//  RecipeExtractor.swift
//  CraveCircle (AICookBook)
//
//  Turns a cooking-video transcript (+ optional caption) into a structured Recipe, fully
//  on-device using iOS 26's Foundation Models framework (Apple's ~3B on-device LLM) with
//  guided generation. Falls back to a simple heuristic when the model isn't available
//  (e.g. a device/simulator without Apple Intelligence).
//

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum RecipeExtractor {

    static var isModelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    /// Extract a recipe on-device. Uses the LLM when available, otherwise a heuristic.
    /// `onScreenText` is Vision-OCR'd overlay text — the main source for silent, caption-less reels.
    /// `targetLanguage` — when set and different from the source, the LLM writes the recipe's
    /// user-facing text in that language, so a Tamil user importing an English reel gets a Tamil
    /// recipe in one pass. The heuristic fallback can't translate; it delivers in source language.
    @concurrent
    static func extract(transcript: String, caption: String?, ownerId: String,
                        sourceLanguage: String?, onScreenText: String? = nil,
                        targetLanguage: AppLanguage? = nil, allowModel: Bool = true) async -> Recipe {
        let onScreenText = onScreenText.map(OnScreenText.normalized)
        let source = [caption, onScreenText, transcript].compactMap { $0 }.joined(separator: "\n")
        let plain = heuristic(transcript: transcript, caption: caption, onScreenText: onScreenText,
                              ownerId: ownerId, sourceLanguage: sourceLanguage)
        #if canImport(FoundationModels)
        // allowModel false: tests of the fixed rules (the model answers differently run to run).
        if allowModel, #available(iOS 26, *), case .available = SystemLanguageModel.default.availability {
            if let recipe = try? await generate(transcript: transcript, caption: caption,
                                                onScreenText: onScreenText,
                                                ownerId: ownerId, sourceLanguage: sourceLanguage,
                                                targetLanguage: targetLanguage) {
                // What the model left out (it sometimes returns steps and no ingredients) comes
                // from the plain reading of the same text.
                let filled = RecipeFinish.filled(withIngredientsFromSteps(recipe), from: plain)
                return applyingCaptionNutrition(
                    RecipeFinish.finish(withListedOnScreen(filled, plain: plain, onScreenText: onScreenText), source: source),
                    caption: caption, onScreenText: onScreenText)
            }
        }
        #endif
        return applyingCaptionNutrition(RecipeFinish.finish(plain, source: source),
                                        caption: caption, onScreenText: onScreenText)
    }

    /// The model sometimes drops lines the reel wrote out as its ingredient list ("SALT - to taste",
    /// "CHILI POWDER - 1/2 tsp", found 2026-12-25). Any plain-read ingredient that is word for word
    /// one of those written lines, and whose food the model's list doesn't name, is added back.
    /// Only written list lines count, so spoken noise never gets in.
    static func withListedOnScreen(_ recipe: Recipe, plain: Recipe, onScreenText: String?) -> Recipe {
        guard let onScreenText, !onScreenText.isEmpty else { return recipe }
        let written = Set(onScreenText.components(separatedBy: .newlines).map(listKey(line:)))
        let have = recipe.ingredients.flatMap(\.items).map { listKey(line: $0) }.joined(separator: "\n")
        let missing = plain.ingredients.flatMap(\.items).filter { item in
            let food = foodKey(item)
            return written.contains(listKey(line: item)) && !food.isEmpty && !have.contains(food)
        }
        guard !missing.isEmpty else { return recipe }
        var out = recipe
        if out.ingredients.isEmpty {
            out.ingredients = [IngredientGroup(groupName: nil, items: missing)]
        } else {
            out.ingredients[out.ingredients.count - 1].items += missing
        }
        return out
    }

    /// Lowercased, one spelling of chilli, single spaces: "1/2 tsp Chilli  Powder" -> "1/2 tsp chili powder".
    private static func listKey(line: String) -> String {
        line.lowercased().replacingOccurrences(of: "chilli", with: "chili")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The food in a recipe line: "1/2 tsp chili powder, to taste" -> "chili powder".
    static func foodKey(_ line: String) -> String {
        let head = listKey(line: line).split(separator: ",", maxSplits: 1).first.map(String.init) ?? ""
        return head.replacingOccurrences(
            of: #"^[\d/.½¼¾⅓⅔\s-]*(tbsp|tsp|cups?|g|gm|grams?|kg|ml|l|pinch|cloves?)?\s*"#,
            with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// The model sometimes writes good steps and an empty ingredient list ("Heat 1 tbsp butter in
    /// a pan and add 200g onion" with nothing listed). Then the list is read back from the steps:
    /// every amount with the food after it, then known foods named without one. A recipe that
    /// already lists ingredients is left as it is.
    static func withIngredientsFromSteps(_ recipe: Recipe) -> Recipe {
        guard !recipe.ingredients.contains(where: { !$0.items.isEmpty }), !recipe.directions.isEmpty else { return recipe }
        let items = ingredientsNamed(in: recipe.directions.map(\.text))
        guard !items.isEmpty else { return recipe }
        var out = recipe
        out.ingredients = [IngredientGroup(groupName: nil, items: items)]
        return out
    }

    private static let notFoods: Set<String> = [
        "minute", "minutes", "min", "mins", "hour", "hours", "second", "seconds", "degree", "degrees",
        "time", "times", "side", "sides", "more", "pan", "pans", "bowl", "bowls", "tray", "pot", "plate",
        "step", "steps", "inch", "inches", "cm", "piece", "pieces", "batch", "batches", "layer", "layers",
    ]
    private static let joinWords: Set<String> = [
        "and", "to", "in", "into", "with", "until", "on", "the", "a", "an", "for", "over", "at", "of",
        "then", "till", "from", "each", "per",
    ]
    private static let stepFoods = ["salt", "sugar", "oil", "butter", "ghee", "flour", "egg", "eggs",
        "milk", "water", "onion", "onions", "garlic", "ginger", "tomato", "tomatoes", "chicken",
        "mutton", "paneer", "rice", "cheese", "pepper", "cream", "chilli", "chili", "cumin", "turmeric",
        "lemon", "yogurt", "curd", "potato", "potatoes", "carrot", "coriander", "bread",
        "honey", "vinegar", "mayonnaise", "mustard", "spinach", "mushroom", "mushrooms", "pasta"]

    static func ingredientsNamed(in steps: [String]) -> [String] {
        let amount = #"(?i)(\d+(?:[./]\d+)?|[½¼¾])\s*(grams?|g|gm|kg|ml|l|tbsp|tsp|cups?|tablespoons?|teaspoons?|slices?|cloves?|pinch(?:es)?)?\s+(?:of\s+)?(\p{L}+)(?:\s+(\p{L}+))?"#
        guard let regex = try? NSRegularExpression(pattern: amount) else { return [] }
        var out: [String] = [], seen = Set<String>()
        func add(_ line: String, key: String) {
            guard !key.isEmpty, seen.insert(key).inserted else { return }
            out.append(line)
        }
        for step in steps {
            let ns = step as NSString
            for m in regex.matches(in: step, range: NSRange(location: 0, length: ns.length)) {
                func group(_ i: Int) -> String? {
                    let r = m.range(at: i)
                    return r.location == NSNotFound ? nil : ns.substring(with: r)
                }
                guard let qty = group(1), let first = group(3)?.lowercased(),
                      !notFoods.contains(first), !joinWords.contains(first) else { continue }
                var name = first
                if let second = group(4)?.lowercased(), !joinWords.contains(second), !notFoods.contains(second) {
                    name += " " + second
                }
                let unit = group(2).map { u in u.count <= 2 && u.lowercased() != "l" ? u : " " + u } ?? ""
                add("\(qty)\(unit) \(name)".replacingOccurrences(of: "  ", with: " "),
                    key: GrocerySort.mergeKey(name))
            }
        }
        let text = steps.joined(separator: " ").lowercased()
        for food in stepFoods where text.range(of: "\\b\(food)\\b", options: .regularExpression) != nil {
            let key = GrocerySort.mergeKey(food)
            if !seen.contains(where: { $0 == key || $0.hasSuffix(" " + key) }) { add(food, key: key) }
        }
        return out
    }

    /// True when the assembled recipe reads like actual cooking — it has cooking verbs, measurements,
    /// or common ingredients. Runs AFTER translation so English food words are present regardless of
    /// the reel's source language. Deliberately lenient: better to accept a borderline recipe than
    /// reject a real one (a fashion/product clip has none of these signals and is turned away).
    static func looksLikeFood(_ recipe: Recipe) -> Bool {
        let text = ([recipe.title, recipe.description ?? ""]
                    + recipe.ingredients.flatMap { $0.items }
                    + recipe.directions.map { $0.text })
            .joined(separator: " ")
            .lowercased()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }

        func hits(_ words: [String]) -> Int {
            words.reduce(0) { $0 + (text.range(of: "\\b\($1)", options: .regularExpression) != nil ? 1 : 0) }
        }
        let cookingVerbs = ["cook","bake","fry","boil","simmer","roast","grill","saute","sauté","stir",
            "mix","whisk","knead","chop","dice","mince","slice","marinate","season","garnish","serve",
            "preheat","heat","blend","fold","drain","steam","toss","spread","pour","add","cut","cover"]
        let units = ["cup","cups","tbsp","tablespoon","tsp","teaspoon","gram","grams","kg","ml","litre",
            "liter","oz","ounce","pound","clove","cloves","pinch"]
        let foods = ["salt","sugar","oil","butter","ghee","flour","egg","eggs","milk","water","onion",
            "garlic","ginger","tomato","chicken","mutton","paneer","rice","cheese","sauce","pepper",
            "spice","masala","cream","dough","batter","paste","chilli","chili","cumin","turmeric",
            "lemon","yogurt","curd","dal","lentil","bean","potato","carrot","coriander","vegetable"]

        let verbHits = hits(cookingVerbs), unitHits = hits(units), foodHits = hits(foods)
        return (verbHits >= 1 && foodHits >= 1) || unitHits >= 1 || foodHits >= 2
    }

    // MARK: - Foundation Models (guided generation)

    #if canImport(FoundationModels)
    @available(iOS 26, *)
    @Generable
    struct GRecipe {
        @Guide(description: "A concise recipe title, 3–6 words.")
        var title: String
        @Guide(description: "Ingredient groups. Use a single group with an empty name when the recipe isn't grouped.")
        var groups: [GGroup]
        @Guide(description: "The cooking steps in order, imperative voice, no numbering. Read the whole transcript first, then write each step as one complete sentence of 8 to 14 words that names the action, the ingredients, and where they go (the bowl, pan, pot or tray being used). Name at most two ingredients in a step: when more go into the same bowl or pan, write a following step that adds the next two and names that bowl or pan again. Steps must follow on from each other in cooking order. Always name the actual ingredients: never write \"the dry ingredients\", \"the wet ingredients\" or \"the rest\" in place of their names. Never write a step that is only a place, only a list of ingredients, or longer than two short lines. Never emit empty brackets or placeholders.")
        var steps: [String]
    }

    @available(iOS 26, *)
    @Generable
    struct GGroup {
        @Guide(description: "A section label like \"Sauce\" or \"Marinade\", or an empty string. Never a quantity or an ingredient line.")
        var name: String
        @Guide(description: "Ingredient lines with quantities, e.g. \"200g paneer\", \"1 tbsp oil\". Never hashtags or social-tag lists. Never steps, sentences or headings such as \"How to make\".")
        var items: [String]
    }

    @available(iOS 26, *)
    @concurrent
    private static func generate(transcript: String, caption: String?, onScreenText: String?,
                                ownerId: String, sourceLanguage: String?,
                                targetLanguage: AppLanguage?) async throws -> Recipe {
        // Translate in the same pass: title, group names, ingredient items and step texts all come
        // out in targetLanguage. Numbers, quantities and units stay unchanged (200g stays 200g).
        var languageRule = ""
        if let target = targetLanguage,
           let src = sourceLanguage.flatMap({ AppLanguage.from(code: $0) }),
           src != target {
            languageRule = """

            Write ALL user-facing text (title, group names, ingredient items, steps) in \(target.name)
            (\(target.nativeName)). Keep numbers, quantities and units unchanged (e.g. "200g", "1 tbsp",
            "8 min" stay the same). Translate ingredient names and cooking verbs; do not transliterate.
            """
        } else if let target = targetLanguage, sourceLanguage == nil {
            // No detected source (silent / caption-only). Still deliver in the user's chosen language.
            languageRule = """

            Write ALL user-facing text in \(target.name) (\(target.nativeName)). Keep numbers, quantities
            and units unchanged (e.g. "200g", "1 tbsp"). Translate ingredient names and cooking verbs.
            """
        }
        let session = LanguageModelSession(instructions: """
        You convert a cooking video into a clean, structured recipe. Your sources are the spoken
        transcript, the caption, and the ON-SCREEN TEXT read off the video frames — any of them may
        be empty. On-screen text is often the ingredient list and step captions, so use it fully.
        Only include ingredients and steps that actually appear in the sources. Keep quantities and
        units. Ignore hashtags and parenthetical tag lists at the end of a caption. Never invent
        ingredients, amounts, or
        steps that aren't in the source.\(languageRule)
        """)
        var prompt = "Extract the recipe.\n"
        if let caption, !caption.isEmpty { prompt += "CAPTION:\n\(caption)\n\n" }
        if let onScreenText, !onScreenText.isEmpty { prompt += "ON-SCREEN TEXT:\n\(onScreenText)\n\n" }
        prompt += "TRANSCRIPT:\n\(transcript)"

        let g = try await session.respond(to: prompt, generating: GRecipe.self).content
        let ingredients = g.groups
            .map { IngredientGroup(groupName: $0.name.isEmpty ? nil : $0.name,
                                   items: $0.items.filter { IngredientListFormat.isDisplayableIngredient($0) }) }
            .filter { !$0.items.isEmpty }
        let steps = g.steps
            .map { Self.clean($0) }
            .filter { !$0.isEmpty }
            .enumerated()
            .map { DirectionStep(stepIndex: $0.offset + 1, text: $0.element) }

        return Recipe(
            id: UUID().uuidString, ownerId: ownerId,
            title: g.title.isEmpty ? "Imported Recipe" : g.title,
            servings: 2, ingredients: ingredients, directions: steps,
            ownerUsername: "@you", sourceLanguage: sourceLanguage
        )
    }
    #endif

    // MARK: - Heuristic fallback (no on-device LLM)

    private static func heuristic(transcript: String, caption: String?, onScreenText: String?,
                                 ownerId: String, sourceLanguage: String?) -> Recipe {
        let text = ReelCaption.withoutHashtags([caption, onScreenText, transcript].compactMap { $0 }.joined(separator: "\n"))
        let dish = NutritionEstimator.dishTitle(in: text)

        // Ingredients: lines that carry a quantity + unit (works well on OCR'd overlays).
        let ingredientItems = ingredientLines(from: text)
        let ingredients = ingredientItems.isEmpty
            ? []
            : [IngredientGroup(groupName: "Main Ingredients", items: ingredientItems)]

        // Steps: sentence-ish fragments, minus the lines we already took as ingredients.
        let ingredientSet = Set(ingredientItems.map { $0.lowercased() })
        let sentences = text
            .split(whereSeparator: { ".!?\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in line.count > 8 && !ingredientSet.contains(line.lowercased()) && !(dish.map { ReelCaption.sameWords($0, line) } ?? false) }
        let steps = sentences.prefix(14).enumerated()
            .map { DirectionStep(stepIndex: $0.offset + 1, text: Self.clean(String($0.element))) }

        let title = dish ?? "Imported Recipe"

        return Recipe(
            id: UUID().uuidString, ownerId: ownerId,
            title: title, servings: 2,
            ingredients: ingredients, directions: Array(steps),
            ownerUsername: "@you", sourceLanguage: sourceLanguage
        )
    }

    /// A caption line that states kcal and all three macros per serving is the chart.
    /// It replaces an ingredient estimate. A kcal-only headline is not the dish title.
    private static func applyingCaptionNutrition(_ recipe: Recipe, caption: String?, onScreenText: String?) -> Recipe {
        let source = [caption, onScreenText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        guard !source.isEmpty else { return recipe }
        var out = recipe
        if let stated = NutritionEstimator.statedPerServing(in: source) {
            out.nutrition = stated
        }
        if NutritionEstimator.isKcalServingHeadline(out.title),
           let dish = NutritionEstimator.dishTitle(in: source) {
            out.title = dish
        }
        return out
    }

    /// Clean a direction string: tidy whitespace and collapse HALLUCINATED REPETITIONS. Whisper on
    /// music/silence often emits runs like "mix mix mix mix mix…"; the LLM sometimes doesn't fix
    /// them. We collapse any word repeated 3+ times in a row (case-insensitive) to a single
    /// occurrence, and cap the step at 400 chars so even an unsalvageable hallucination can't fill
    /// the card.
    static func clean(_ text: String) -> String {
        let withoutEmptyDelimiters = text
            .replacingOccurrences(
                of: #"\(\s*[\p{P}\s]*\)"#,
                with: " ",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"\[\s*[\p{P}\s]*\]"#,
                with: " ",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"\{\s*[\p{P}\s]*\}"#,
                with: " ",
                options: .regularExpression
            )
        let normalised = withoutEmptyDelimiters
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: " ,", with: ",")
            .replacingOccurrences(of: " .", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^(?:[-–—•*]|\d+[.)])\s+"#, with: "", options: .regularExpression)  // "- ", "• ", "2. "
        guard !normalised.isEmpty,
              let re = try? NSRegularExpression(pattern: #"\b(\w+)(?:\s+\1\b){2,}"#, options: [.caseInsensitive])
        else { return normalised }
        let full = NSRange(normalised.startIndex..., in: normalised)
        let collapsed = re.stringByReplacingMatches(in: normalised, range: full, withTemplate: "$1")
        return String(collapsed.prefix(400))
    }

    /// Lines that look like an ingredient (quantity + unit), de-duplicated. For OCR/caption text.
    private static func ingredientLines(from text: String) -> [String] {
        let pattern = #"(?i)\b(\d+([.,/]\d+)?|½|¼|¾|⅓|⅔)\s*(g|kg|mg|ml|l|oz|lb|lbs|cup|cups|tbsp|tbs|tablespoons?|tsp|teaspoons?|cloves?|slices?|cans?|pinch|sticks?|eggs?)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var out: [String] = []
        var seen = Set<String>()
        for raw in text.split(whereSeparator: { "\n".contains($0) }) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.count >= 3, line.count <= 70 else { continue }
            let range = NSRange(line.startIndex..., in: line)
            guard regex.firstMatch(in: line, options: [], range: range) != nil else { continue }
            let key = line.lowercased()
            if !seen.contains(key) { seen.insert(key); out.append(line) }
        }
        return out
    }
}
