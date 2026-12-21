//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: Nutrition.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Nutritional calculation engine and USDA nutrient database lookup helpers.
//
// 2. ARCHITECTURAL ROLE:
//    Calculates per-serving macro ratios and scales nutrient values proportionally with serving adjustments.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "Nutrition.swift handles all dietary math. When a user changes servings from 2 to 4, this engine recalculates calories, protein, carbs, and fat proportionally."
//
// ==============================================================================
//

//
//  Nutrition.swift
//  CraveCircle (AICookBook)
//
//  Per-serving nutrition for a recipe. Authoritative values come from the server
//  (go-api computes them from the known ingredients via a food database, e.g. USDA
//  FoodData Central, and stores them on the recipe). When the server hasn't computed
//  them yet, `NutritionEstimator` gives an on-device approximation from the ingredient
//  strings so the card still shows something — clearly marked "estimated".
//

import Foundation
import CryptoKit

/// The four things a user can tap on the nutrition card to see "where does this come from".
enum MacroKind: String, CaseIterable, Hashable {
    case calories, protein, carbs, fat
    var title: String {
        switch self {
        case .calories: return "Calories"
        case .protein:  return "Protein"
        case .carbs:    return "Carbs"
        case .fat:      return "Fat"
        }
    }
    var unit: String { self == .calories ? "kcal" : "g" }
}

/// One ingredient's contribution to the recipe's macros (per serving). Powers the tappable
/// breakdown so users can see which item brings the protein/carbs/fat and tweak recipes.
struct IngredientMacro: Codable, Hashable {
    var name: String
    var kcal: Double
    var carbsG: Double
    var proteinG: Double
    var fatG: Double

    func value(for kind: MacroKind) -> Double {
        switch kind {
        case .calories: return kcal
        case .protein:  return proteinG
        case .carbs:    return carbsG
        case .fat:      return fatG
        }
    }
}

struct RecipeNutrition: Codable, Hashable {
    var calories: Double          // per serving, kcal
    var carbsG: Double
    var proteinG: Double
    var fatG: Double
    var dailyCalories: Double = 2000
    var breakdown: [IngredientMacro]? = nil   // per-ingredient contributions (server or on-device)
    var estimated: Bool = false   // true when computed on-device rather than server-verified
    /// Ingredients left out because their amount or food isn't known. The page names them.
    var uncounted: [String]?

    init(calories: Double, carbsG: Double, proteinG: Double, fatG: Double, dailyCalories: Double = 2000,
         breakdown: [IngredientMacro]? = nil, estimated: Bool = false, uncounted: [String]? = nil) {
        self.calories = calories
        self.carbsG = carbsG
        self.proteinG = proteinG
        self.fatG = fatG
        self.dailyCalories = dailyCalories
        self.breakdown = breakdown
        self.estimated = estimated
        self.uncounted = uncounted
    }

    /// Server rows often leave out the optional fields; fall back to the defaults instead of
    /// failing (a synthesized decoder would reject a row with no `dailyCalories`).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        calories = try c.decode(Double.self, forKey: .calories)
        carbsG = try c.decode(Double.self, forKey: .carbsG)
        proteinG = try c.decode(Double.self, forKey: .proteinG)
        fatG = try c.decode(Double.self, forKey: .fatG)
        dailyCalories = try c.decodeIfPresent(Double.self, forKey: .dailyCalories) ?? 2000
        breakdown = try? c.decodeIfPresent([IngredientMacro].self, forKey: .breakdown)
        estimated = try c.decodeIfPresent(Bool.self, forKey: .estimated) ?? false
        uncounted = try? c.decodeIfPresent([String].self, forKey: .uncounted)
    }

    private enum CodingKeys: String, CodingKey {
        case calories, carbsG, proteinG, fatG, dailyCalories, breakdown, estimated, uncounted
    }

    /// Ingredients contributing to `kind`, biggest first, each with its % share of that macro.
    /// Only non-zero contributors; empty when there's no breakdown data to show.
    func contributions(for kind: MacroKind) -> [(item: IngredientMacro, percent: Int)] {
        guard let breakdown, !breakdown.isEmpty else { return [] }
        let total = max(breakdown.reduce(0) { $0 + $1.value(for: kind) }, 0.0001)
        return breakdown
            .filter { $0.value(for: kind) > 0 }
            .sorted { $0.value(for: kind) > $1.value(for: kind) }
            .map { ($0, Int(($0.value(for: kind) / total * 100).rounded())) }
    }

    // % of the daily-value calorie budget this serving uses.
    var caloriesDVPercent: Int { pct(calories / dailyCalories) }

    /// Portion multiplier for the nutrition card. Per serving is the dish's intrinsic constant
    /// (×1 — it never inflates when you change the serving count); the whole recipe is that
    /// per-serving value × the current batch size. This is why reducing servings lowers the whole
    /// total and leaves per-serving (and its % of daily) unchanged, instead of the old fixed-dish
    /// model that divided a constant total by fewer servings and blew per-serving kcal up past 100%.
    static func portionMultiplier(servings: Int, whole: Bool) -> Double {
        whole ? Double(max(servings, 1)) : 1
    }

    /// Numbers the nutrition page prints. Grams and calories are rounded first, then the
    /// daily-value percents are taken from those rounded figures so the % matches the gram shown.
    func shown(servings: Int, whole: Bool) -> (kcal: Int, proteinG: Int, carbsG: Int, fatG: Int) {
        let m = Self.portionMultiplier(servings: servings, whole: whole)
        return (
            Int((calories * m).rounded()),
            Int((proteinG * m).rounded()),
            Int((carbsG * m).rounded()),
            Int((fatG * m).rounded())
        )
    }

    // FDA adult Daily Values. Sugar has no total-sugar DV, so the page shows a dash for it.
    static let proteinDailyG = 50.0
    static let carbsDailyG = 275.0
    static let fatDailyG = 78.0
    static let saturatedFatDailyG = 20.0
    static let fiberDailyG = 28.0

    static func dailyValuePercent(grams: Double, reference: Double) -> Int {
        guard reference > 0 else { return 0 }
        return Int((grams / reference * 100).rounded())
    }

    /// A ring only has one turn, so the drawing stops at a full circle. The raw comparison
    /// can be 400% (200 g protein against a 50 g day); `over` is that case, and `percent` stays ≤ 100.
    static func dayMark(amount: Double, reference: Double) -> (fill: Double, percent: Int, over: Bool) {
        let raw = dailyValuePercent(grams: amount, reference: reference)
        let capped = min(max(raw, 0), 100)
        return (Double(capped) / 100, capped, raw > 100)
    }

    // Macro split = share of THIS meal's calories from each macro (4/4/9 kcal per g).
    private var carbsKcal: Double { carbsG * 4 }
    private var proteinKcal: Double { proteinG * 4 }
    private var fatKcal: Double { fatG * 9 }
    private var macroKcal: Double { max(carbsKcal + proteinKcal + fatKcal, 1) }

    var carbsPercent: Int { pct(carbsKcal / macroKcal) }
    var proteinPercent: Int { pct(proteinKcal / macroKcal) }
    var fatPercent: Int { pct(fatKcal / macroKcal) }

    // Exercise burn equivalents (for a standard 70kg / 154lb adult based on METs):
    var runningMinutes: Int { Int((calories / 12.0).rounded()) }
    var cyclingMinutes: Int { Int((calories / 9.8).rounded()) }
    var walkingMinutes: Int { Int((calories / 5.3).rounded()) }
    var hiitMinutes: Int { Int((calories / 10.4).rounded()) }

    private func pct(_ v: Double) -> Int { Int((v * 100).rounded()) }
}

// MARK: - On-device estimator (fallback only)

// MARK: - Bundled offline USDA database (mirrors the server; no API, no network)

/// Per-100g macros looked up from the bundled USDA SR Legacy dataset (usda_sr.json, ~7.8k foods).
/// Fully offline — same data and matching logic as the server, so both import paths agree.
enum OfflineFoodDB {
    struct Macro { let kcal, carbs, protein, fat: Double }
    private struct Entry { let desc: String; let words: Set<String>; let k, c, p, f: Double; let ifct: Bool }

    private static var entries: [Entry] = []
    private static var loaded = false
    private static var cache: [String: Macro?] = [:]
    private static let lock = NSLock()

    // Down-rank processed/branded/dish/non-flesh entries so a query lands on the generic raw food.
    private static let processed = ["roll","breaded","battered","canned","gravy","dish","baby",
        "infant","dessert","dinner","fast food","restaurant","soup","flavored","leaves","leaf",
        "cereal","ready-to-eat","bunches","juice","powder","chips","fries","berries","strawberry",
        "vanilla","chocolate","dip","spread","stem","sprouts","glazed"]

    private static func load(_ resource: String, ifct: Bool) -> [Entry] {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr.compactMap { o in
            guard let d = o["d"] as? String else { return nil }
            let words = Set(d.lowercased().split { !$0.isLetter }.map(String.init))
            func num(_ k: String) -> Double { (o[k] as? Double) ?? (o[k] as? NSNumber)?.doubleValue ?? 0 }
            return Entry(desc: d, words: words, k: num("k"), c: num("c"), p: num("p"), f: num("f"), ifct: ifct)
        }
    }

    private static func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        // USDA SR Legacy (whole-food backbone) + IFCT 2017 (India-accurate; NIN/ICMR). IFCT is
        // preferred on ties (score bonus) so Indian staples resolve to real Indian measurements.
        entries = load("usda_sr", ifct: false) + load("ifct_2017", ifct: true)
    }

    static func lookup(_ core: String) -> Macro? {
        let key = core.trimmingCharacters(in: .whitespaces).lowercased()
        guard !key.isEmpty else { return nil }
        lock.lock()
        if let cached = cache[key] { lock.unlock(); return cached }
        loadIfNeeded()
        let tokens = key.split(separator: " ").map(String.init)
        let head = tokens.last ?? ""
        let cands = entries.filter { e in tokens.allSatisfy { e.words.contains($0) } }
        var result: Macro? = nil
        if let best = cands.max(by: { score($0, head: head) < score($1, head: head) }) {
            result = Macro(kcal: best.k, carbs: best.c, protein: best.p, fat: best.f)
        }
        cache[key] = result
        lock.unlock()
        return result
    }

    private static func score(_ e: Entry, head: String) -> Double {
        var s = -0.03 * Double(e.desc.count)
        if e.ifct { s += 1.5 }   // prefer India-accurate IFCT 2017 on ties
        if e.words.contains("raw") { s += 3 }
        if e.desc.lowercased().hasPrefix(head) { s += 2 }
        for w in processed where e.desc.lowercased().contains(w) { s -= 2 }
        return s
    }
}

enum NutritionEstimator {
    /// Stable across launches and changes whenever the estimate inputs change.
    static func cacheSignature(for recipe: Recipe) -> String {
        struct Inputs: Encodable {
            let ingredients: [IngredientGroup]
            let shown: [IngredientGroup]     // the breakdown is named in the language on screen
            let servings: Int?
        }
        // Sorted keys: without them JSONEncoder writes keys in a random order, so the same recipe
        // got a different signature from call to call. The cached estimate then matched on one
        // read and missed on the next, and the card flickered between "0 kcal" and "Calculating…".
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(Inputs(ingredients: recipe.ingredientsForMatching, shown: recipe.ingredients, servings: recipe.servings))) ?? Data()
        let versionedData = Data("nutrition-estimate-v4|".utf8) + data
        return SHA256.hash(data: versionedData).map { String(format: "%02x", $0) }.joined()
    }

    /// One counted line: its food figures and weight.
    private struct Counted {
        let name: String
        let grams: Double
        let macro: IngredientMacro
    }

    /// Per-serving estimate from the ingredient lines, in English whatever language is on screen.
    /// Lines that can't be counted are listed in `uncounted`, never silently left out.
    static func estimate(for recipe: Recipe) -> RecipeNutrition {
        let servings = Double(max(recipe.servings ?? 2, 1))
        let (counted, uncounted) = count(recipe)
        func total(_ part: KeyPath<IngredientMacro, Double>) -> Double {
            (counted.reduce(0) { $0 + $1.macro[keyPath: part] } / servings).rounded()
        }
        // The same food on two lines ("butter" in the gravy and on top) is one row.
        var rows: [String: IngredientMacro] = [:]
        for c in counted {
            var row = rows[c.name] ?? IngredientMacro(name: c.name, kcal: 0, carbsG: 0, proteinG: 0, fatG: 0)
            row.kcal += c.macro.kcal; row.carbsG += c.macro.carbsG
            row.proteinG += c.macro.proteinG; row.fatG += c.macro.fatG
            rows[c.name] = row
        }
        // Per-serving breakdown, biggest calorie contributor first (matches the server shape).
        let breakdown = rows.values.sorted { ($0.kcal, $1.name) > ($1.kcal, $0.name) }.map {
            IngredientMacro(name: $0.name,
                            kcal: ($0.kcal / servings).rounded(),
                            carbsG: ($0.carbsG / servings * 10).rounded() / 10,
                            proteinG: ($0.proteinG / servings * 10).rounded() / 10,
                            fatG: ($0.fatG / servings * 10).rounded() / 10)
        }
        return RecipeNutrition(calories: total(\.kcal), carbsG: total(\.carbsG), proteinG: total(\.proteinG),
                               fatG: total(\.fatG), breakdown: breakdown.isEmpty ? nil : breakdown, estimated: true,
                               uncounted: uncounted.isEmpty ? nil : uncounted)
    }

    private static func count(_ recipe: Recipe) -> (counted: [Counted], uncounted: [String]) {
        let servings = Double(max(recipe.servings ?? 2, 1))
        let english = recipe.ingredientsForMatching.flatMap(\.items)
        let onScreen = recipe.ingredients.flatMap(\.items)
        // Counted in English, named as the person reads it: "प्याज", not "Onion".
        let names = onScreen.count == english.count ? onScreen : english
        var counted: [Counted] = [], uncounted: [String] = []
        for (line, shown) in zip(english, names) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let (food, grams) = weigh(line, servings: servings) else {
                if IngredientListFormat.isDisplayableIngredient(line) { uncounted.append(displayName(shown)) }
                continue
            }
            let per = FoodTable.per100(food, line: line), f = grams / 100
            let name = displayName(shown)
            counted.append(Counted(name: name, grams: grams, macro: IngredientMacro(
                name: name, kcal: per.kcal * f, carbsG: per.carbs * f, proteinG: per.protein * f, fatG: per.fat * f)))
        }
        return (counted, uncounted)
    }

    /// The curated table first, then the bundled USDA/IFCT data for rarer foods given by weight.
    private static func weigh(_ line: String, servings: Double) -> (food: Food, grams: Double)? {
        let food = FoodTable.match(line) ?? OfflineFoodDB.lookup(offlineQuery(line)).map {
            Food(kcal: $0.kcal, carbs: $0.carbs, protein: $0.protein, fat: $0.fat,
                 cup: nil, piece: nil, kind: .plain, cooked: nil)
        }
        guard let food, let grams = IngredientAmount.grams(in: line, food: food, servings: servings) else { return nil }
        return (food, grams)
    }

    /// Grams of one line, with the line lowercased. Nil when its food or amount isn't known.
    static func parse(_ line: String) -> (grams: Double, name: String)? {
        weigh(line, servings: 2).map { ($0.grams, line.lowercased()) }
    }

    /// How much of each ingredient the whole recipe uses, in grams, keyed by the same short name
    /// the breakdown shows ("Flour"). Lets the nutrition page say "12 g protein, from 120 g" so a
    /// macro amount is never mistaken for the ingredient's weight.
    static func ingredientGrams(for recipe: Recipe) -> [String: Double] {
        count(recipe).counted.reduce(into: [:]) { $0[$1.name, default: 0] += $1.grams }
    }

    /// Colloquial/regional term -> a term USDA indexes well (used only for the offline DB fallback).
    private static let synonyms: [String: String] = [
        "capsicum": "sweet pepper", "bell pepper": "sweet pepper", "brinjal": "eggplant",
        "aubergine": "eggplant", "lady finger": "okra", "bhindi": "okra", "coriander": "cilantro",
        "dhania": "cilantro", "corn flour": "cornstarch", "curd rice": "rice",
        // Indian staples -> IFCT 2017 names (India-accurate macros)
        "toor dal": "red gram dal", "arhar dal": "red gram dal", "tur dal": "red gram dal",
        "pigeon pea": "red gram dal", "moong dal": "green gram dal", "mung dal": "green gram dal",
        "urad dal": "black gram dal", "chana dal": "bengal gram dal", "masoor dal": "lentil dal",
        "besan": "bengal gram dal", "gram flour": "bengal gram dal",
        "atta": "wheat flour atta", "whole wheat flour": "wheat flour atta", "maida": "wheat flour refined",
        "basmati": "rice raw milled", "white rice": "rice raw milled"
    ]

    /// Normalized food-name query for the offline USDA dataset (core name + synonym swap).
    static func offlineQuery(_ item: String) -> String {
        let core = GrocerySort.coreName(item).lowercased()
        for (k, v) in synonyms where core.contains(k) { return v }
        return core
    }

    /// Short readable name for the breakdown ("2 fresh onions, sliced" -> "Onions").
    private static func displayName(_ item: String) -> String {
        let core = GrocerySort.coreName(item)
        return (core.isEmpty ? item : core)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,."))
            .capitalized
    }

    /// One line that states kcal and protein, carbs, and fat, and is marked per serving.
    /// Values are already per serving — do not divide by the recipe serving count.
    /// A lone kcal headline returns nil so it cannot fill the chart.
    static func statedPerServing(in text: String?) -> RecipeNutrition? {
        guard let text, !text.isEmpty else { return nil }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            guard line.range(of: #"per\s+serv(?:e|ing)s?|/\s*servings?"#, options: [.regularExpression, .caseInsensitive]) != nil,
                  let kcal = capture(#"(\d+(?:\.\d+)?)\s*(?:kcal|calories|cals)\b"#, in: line),
                  let protein = macroGrams(line, name: "proteins?"),
                  let carbs = macroGrams(line, name: "carbohydrates?|carbs?"),
                  let fat = macroGrams(line, name: "fats?")
            else { continue }
            return RecipeNutrition(calories: kcal, carbsG: carbs, proteinG: protein, fatG: fat, estimated: false)
        }
        return nil
    }

    /// True when a title candidate is only a kcal-per-serving headline ("370 Kcal per Serving").
    static func isKcalServingHeadline(_ text: String) -> Bool {
        let cleaned = text.replacingOccurrences(of: #"[^\w\s/]"#, with: " ", options: .regularExpression)
        let squashed = cleaned.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return squashed.range(
            of: #"^\d+(?:\.\d+)?\s*(?:kcal|calories|cals)\s*(?:per\s+serv(?:e|ing)s?|/\s*servings?)$"#,
            options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Dish name spoken in the reel ("this is chole masala") when the written title is only calories.
    static func spokenDishName(in text: String) -> String? {
        let cues = #"(?:this is(?: my| our| the)?|(?:today )?(?:i am|i'm|we are|we're) making|(?:i'm|i am|we're|we are) making|recipe for|how to make|(?:let's|lets) make)\s+([A-Za-z][A-Za-z'’\-]*(?:\s+[A-Za-z][A-Za-z'’\-]*){0,5})"#
        if let name = firstDish(cues, in: text) { return name }
        let words = #"\b([A-Za-z][A-Za-z'\-]*(?:\s+[A-Za-z][A-Za-z'\-]*){0,2}\s+(?:masala|curry|biryani|pulao|khichdi|sabzi|sabji|dal|gravy|roast|pasta|risotto|ramen|tacos|noodles))\b"#
        let opening = String(text.prefix(600))
        return firstDish(words, in: opening)
    }

    /// A saved import whose title is "370 Kcal per Serving" takes the dish name from its steps.
    static func replacingCalorieHeadline(_ recipe: Recipe) -> Recipe {
        guard isKcalServingHeadline(recipe.title) else { return recipe }
        let blob = ([recipe.description ?? ""] + recipe.directions.map(\.text)).joined(separator: "\n")
        guard let name = spokenDishName(in: blob), !isKcalServingHeadline(name) else { return recipe }
        var copy = recipe
        copy.title = name
        return copy
    }

    private static let dishStop: Set<String> = ["and", "with", "for", "from", "that", "which", "using", "today", "now", "here", "guys"]
    private static let dishLead: Set<String> = ["add", "mix", "stir", "pour", "heat", "cook", "fry", "use", "using", "then", "now", "so"]
    private static let notADish: Set<String> = ["garam masala", "chaat masala", "kitchen king masala", "curry leaves", "curry leaf"]

    private static func firstDish(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let match = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        return tidyDishName(ns.substring(with: match.range(at: 1)))
    }

    private static func tidyDishName(_ raw: String) -> String? {
        var words: [String] = []
        for word in raw.split(separator: " ") {
            if dishStop.contains(word.lowercased()) { break }
            words.append(String(word))
            if words.count == 4 { break }
        }
        while let first = words.first, dishLead.contains(first.lowercased()) {
            words.removeFirst()
        }
        let name = words.joined(separator: " ")
        guard (3...40).contains(name.count), !notADish.contains(name.lowercased()), !isKcalServingHeadline(name) else { return nil }
        return name == name.lowercased() ? name.capitalized : name
    }

    /// First caption line that can be a dish name. Skips a kcal headline and a full macro line.
    static func dishTitle(in text: String) -> String? {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { line in
                line.count >= 3 && !isKcalServingHeadline(line) && statedPerServing(in: line) == nil
            }
            .map { String($0.prefix(48)) }
    }

    private static func macroGrams(_ line: String, name: String) -> Double? {
        capture(#"(\d+(?:\.\d+)?)\s*g(?:rams?)?\s*(?:of\s+)?(?:"# + name + #")\b"#, in: line)
            ?? capture(#"(?:"# + name + #")\s*[:\-]?\s*(\d+(?:\.\d+)?)\s*g(?:rams?)?\b"#, in: line)
    }

    private static func capture(_ pattern: String, in line: String) -> Double? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = line as NSString
        guard let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return Double(ns.substring(with: m.range(at: 1)))
    }
}

extension Recipe {
    /// A value computed for this recipe, if available. Estimation is scheduled by AppEnvironment
    /// when a recipe is opened so rendering a list never scans the offline food database.
    var nutritionOrEstimate: RecipeNutrition {
        nutrition ?? RecipeNutrition(calories: 0, carbsG: 0, proteinG: 0, fatG: 0, estimated: true)
    }
}
