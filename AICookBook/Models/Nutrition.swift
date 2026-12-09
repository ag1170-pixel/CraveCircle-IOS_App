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

    init(calories: Double, carbsG: Double, proteinG: Double, fatG: Double, dailyCalories: Double = 2000,
         breakdown: [IngredientMacro]? = nil, estimated: Bool = false) {
        self.calories = calories
        self.carbsG = carbsG
        self.proteinG = proteinG
        self.fatG = fatG
        self.dailyCalories = dailyCalories
        self.breakdown = breakdown
        self.estimated = estimated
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
    }

    private enum CodingKeys: String, CodingKey {
        case calories, carbsG, proteinG, fatG, dailyCalories, breakdown, estimated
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
        var cands = entries.filter { e in tokens.allSatisfy { e.words.contains($0) } }
        if cands.isEmpty, !head.isEmpty { cands = entries.filter { $0.words.contains(head) } }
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
            let servings: Int?
        }
        // Sorted keys: without them JSONEncoder writes keys in a random order, so the same recipe
        // got a different signature from call to call. The cached estimate then matched on one
        // read and missed on the next, and the card flickered between "0 kcal" and "Calculating…".
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(Inputs(ingredients: recipe.ingredientsForMatching, servings: recipe.servings))) ?? Data()
        let versionedData = Data("nutrition-estimate-v3|".utf8) + data
        return SHA256.hash(data: versionedData).map { String(format: "%02x", $0) }.joined()
    }

    /// Rough per-serving estimate from ingredient lines. Server values always win.
    static func estimate(for recipe: Recipe) -> RecipeNutrition {
        let servings = Double(max(recipe.servings ?? 2, 1))
        var kcal = 0.0, carbs = 0.0, protein = 0.0, fat = 0.0
        var contribs: [IngredientMacro] = []

        for group in recipe.ingredientsForMatching {
            for item in group.items where !item.trimmingCharacters(in: .whitespaces).isEmpty {
                // Water / pasta-water contributes ~0 kcal and otherwise mis-matches ("pasta water"
                // -> pasta). Skip it (coconut/rose water are the rare exceptions).
                let low = item.lowercased()
                if GrocerySort.coreName(item).lowercased().split(separator: " ").last == "water",
                   !low.contains("coconut"), !low.contains("rose") { continue }
                guard let (grams, name) = parse(item) else { continue }
                // Curated table FIRST (correct for common & Indian items), then the bundled offline
                // USDA dataset for the long tail — same order and data as the server.
                let macro: Macro
                if let t = lookup(name) {
                    macro = t
                } else if let db = OfflineFoodDB.lookup(offlineQuery(item)) {
                    macro = Macro(kcal: db.kcal, carbs: db.carbs, protein: db.protein, fat: db.fat)
                } else {
                    continue
                }
                let f = grams / 100.0
                kcal += macro.kcal * f
                carbs += macro.carbs * f
                protein += macro.protein * f
                fat += macro.fat * f
                contribs.append(IngredientMacro(
                    name: displayName(item),
                    kcal: macro.kcal * f, carbsG: macro.carbs * f,
                    proteinG: macro.protein * f, fatG: macro.fat * f))
            }
        }
        // Per-serving breakdown, biggest calorie contributor first (matches the server shape).
        let breakdown = contribs.sorted { $0.kcal > $1.kcal }.map {
            IngredientMacro(name: $0.name,
                            kcal: ($0.kcal / servings).rounded(),
                            carbsG: ($0.carbsG / servings * 10).rounded() / 10,
                            proteinG: ($0.proteinG / servings * 10).rounded() / 10,
                            fatG: ($0.fatG / servings * 10).rounded() / 10)
        }
        return RecipeNutrition(
            calories: (kcal / servings).rounded(),
            carbsG: (carbs / servings).rounded(),
            proteinG: (protein / servings).rounded(),
            fatG: (fat / servings).rounded(),
            breakdown: breakdown.isEmpty ? nil : breakdown,
            estimated: true
        )
    }

    /// How much of each ingredient the whole recipe uses, in grams, keyed by the same short name
    /// the breakdown shows ("Flour"). Lets the nutrition page say "12 g protein, from 120 g" so a
    /// macro amount is never mistaken for the ingredient's weight.
    static func ingredientGrams(for recipe: Recipe) -> [String: Double] {
        var out: [String: Double] = [:]
        for group in recipe.ingredientsForMatching {
            for item in group.items where !item.trimmingCharacters(in: .whitespaces).isEmpty {
                guard let (grams, _) = parse(item), grams > 0 else { continue }
                out[displayName(item), default: 0] += grams
            }
        }
        return out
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

    /// grams per one unit — matched as a WHOLE word (so "garlic" never matches "g").
    private static let unitGrams: [String: Double] = [
        "kg": 1000, "g": 1, "gram": 1, "grams": 1, "mg": 0.001,
        "lb": 454, "lbs": 454, "oz": 28,
        "clove": 5, "cloves": 5, "slice": 20, "slices": 20,
        "can": 400, "pinch": 0.5, "egg": 50, "eggs": 50,
        "roti": 45, "rotis": 45, "chapati": 45
    ]

    // Typical grams per US cup (236.588 mL), for named foods in standard preparation.
    // These are estimates, not universal densities. Unknown volume foods are omitted from
    // the estimate instead of being assigned an arbitrary mass.
    private static let volumeGramsPerCup: [(String, Double)] = [
        ("coconut milk", 240), ("almond flour", 96), ("chickpea flour", 92),
        ("gram flour", 92), ("brown sugar", 220), ("granulated sugar", 200),
        ("powdered sugar", 120), ("sugar", 200), ("all purpose flour", 120),
        ("wheat flour", 120), ("flour", 120), ("cornstarch", 128), ("rice", 185),
        ("oats", 90), ("spinach", 30), ("shredded cheese", 113), ("cheese", 113),
        ("onion", 160), ("tomato", 180), ("honey", 340), ("butter", 227),
        ("oil", 218), ("yogurt", 245), ("yoghurt", 245), ("curd", 245),
        ("dahi", 245), ("cream", 240), ("milk", 240), ("water", 236.588),
        ("vanilla extract", 237)
    ]
    private static let volumeMilliliters: [String: Double] = [
        "cup": 236.588, "cups": 236.588,
        "tbsp": 14.787, "tablespoon": 14.787, "tablespoons": 14.787,
        "tsp": 4.929, "teaspoon": 4.929, "teaspoons": 4.929,
        "ml": 1, "milliliter": 1, "milliliters": 1,
        "l": 1000, "litre": 1000, "litres": 1000, "liter": 1000, "liters": 1000
    ]

    /// Typical grams of ONE piece for count items — nuts & whole spices included, so "15 cashews"
    /// or "1 bay leaf" aren't counted as 60g each (mirrors the server).
    private static let pieceGrams: [String: Double] = [
        "egg": 50, "onion": 110, "tomato": 120, "potato": 170, "garlic": 3, "clove": 3,
        "chilli": 15, "chili": 15, "capsicum": 120, "carrot": 60, "lemon": 60, "lime": 45,
        "banana": 120, "apple": 180, "bread": 30, "roti": 45, "chapati": 45, "cucumber": 300,
        "beetroot": 80, "avocado": 150,
        "cashew": 1.5, "almond": 1.2, "walnut": 5, "pistachio": 0.7, "peanut": 0.5, "pecan": 2,
        "cardamom": 0.3, "bay leaf": 0.2, "cinnamon": 3, "star anise": 1, "peppercorn": 0.05,
        "curry leaf": 0.1
    ]
    private static let spiceWords: Set<String> = ["salt","pepper","paprika","cumin","turmeric",
        "cinnamon","cardamom","chili","chilli","flakes","powder","oregano","thyme","rosemary",
        "basil","nutmeg","cloves","masala","seasoning","spice","zest","bay","coriander","parsley","mint"]
    private static let condimentWords: Set<String> = ["sauce","honey","vinegar","oil","mirin","syrup",
        "juice","paste","ketchup","mustard","mayo","garlic","ginger","sake","wine"]

    /// Extract a gram amount + the lowercased ingredient line (used for the table lookup).
    static func parse(_ line: String) -> (grams: Double, name: String)? {
        let lower = line.lowercased()
        // A blog writes the real weight in parentheses: "2 tablespoons (30 grams) butter".
        // The first number is often a count, so the parenthetical weight wins.
        if let weighed = explicitMass(lower) { return (weighed, lower) }
        var s = lower

        // ranges "2-3" and "250 to 300" -> midpoint
        s = midpointRanges(s)
        if let m = s.range(of: #"(\d+)\s*[-–—]\s*(\d+)"#, options: .regularExpression) {
            let nums = s[m].split { !$0.isNumber }.compactMap { Double($0) }
            if nums.count == 2 { s.replaceSubrange(m, with: String((nums[0] + nums[1]) / 2)) }
        }

        // quantity: "1 1/2", "1/2", unicode fraction, plain number, or a word-number
        var qty: Double? = nil
        if let m = s.range(of: #"^\s*(\d+)\s+(\d+)/(\d+)"#, options: .regularExpression) {
            let n = s[m].split { !$0.isNumber }.compactMap { Double($0) }
            if n.count == 3, n[2] != 0 { qty = n[0] + n[1] / n[2] }
        }
        if qty == nil, let m = s.range(of: #"(\d+(?:\.\d+)?)\s*/\s*(\d+)"#, options: .regularExpression) {
            let n = s[m].split { !($0.isNumber || $0 == ".") }.compactMap { Double($0) }
            if n.count == 2, n[1] != 0 { qty = n[0] / n[1] }
        }
        if qty == nil {
            for (ch, v) in [("½",0.5),("¼",0.25),("¾",0.75),("⅓",1.0/3),("⅔",2.0/3)] where s.contains(ch) { qty = v; break }
        }
        if qty == nil, let m = s.range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression) {
            qty = Double(s[m])
        }
        if qty == nil {
            for (w, v) in [("one",1.0),("two",2.0),("three",3.0),("four",4.0),("five",5.0),("half",0.5),("dozen",12.0)]
            where s.range(of: "\\b\(w)\\b", options: .regularExpression) != nil { qty = v; break }
        }
        let hasNumber = qty != nil
        let q = qty ?? 1.0

        // unit — first whole word that is a known unit
        let letters = s.split { !$0.isLetter }.map(String.init)
        if let unit = letters.first(where: { unitGrams[$0] != nil }), let g = unitGrams[unit] {
            return (q * g, lower)
        }
        if let unit = letters.first(where: { volumeMilliliters[$0] != nil }) {
            let core = GrocerySort.coreName(s).lowercased()
            guard let gramsPerCup = volumeGramsPerCup.first(where: { core.contains($0.0) })?.1 else {
                return nil
            }
            let gramsPerMilliliter = gramsPerCup / 236.588
            return (q * volumeMilliliters[unit]! * gramsPerMilliliter, lower)
        }
        if s.contains("to taste") || s.contains("pinch") { return (1.0, lower) }
        if s.contains("handful") { return (30.0, lower) }

        let core = GrocerySort.coreName(s).lowercased()
        for (k, g) in pieceGrams where core.contains(k) { return (q * g, lower) }
        if spiceWords.contains(where: { core.contains($0) }) { return (hasNumber ? q * 2.0 : 2.0, lower) }
        if condimentWords.contains(where: { s.contains($0) }) { return (hasNumber ? q * 15.0 : 15.0, lower) }
        return (hasNumber ? q * 40.0 : 80.0, lower)   // bare count of unknown food (was 60)
    }

    /// "(30 grams)", "(15 ml)", "(9 to 10 oz)" anywhere in the line. Nil when no weighed amount is written.
    private static func explicitMass(_ line: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: #"\(([^)]{0,48})\)"#) else { return nil }
        var found: Double?
        let ns = line as NSString
        regex.enumerateMatches(in: line, range: NSRange(location: 0, length: ns.length)) { match, _, _ in
            guard let match, match.numberOfRanges > 1 else { return }
            let inner = midpointRanges(ns.substring(with: match.range(at: 1)))
            guard let qty = inner.range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression).map({ Double(inner[$0]) }) ?? nil,
                  qty > 0 else { return }
            if inner.range(of: #"\bkg\b"#, options: .regularExpression) != nil { found = qty * 1000 }
            else if inner.range(of: #"\bgrams?\b"#, options: .regularExpression) != nil { found = qty }
            else if inner.range(of: #"\boz\b"#, options: .regularExpression) != nil { found = qty * 28 }
            else if inner.range(of: #"\bg\b"#, options: .regularExpression) != nil { found = qty }
            else {
                let words = inner.lowercased().split { !$0.isLetter }.map(String.init)
                if let unit = words.first(where: { volumeMilliliters[$0] != nil }),
                   let gramsPerCup = volumeGramsPerCup.first(where: {
                       GrocerySort.coreName(line).lowercased().contains($0.0)
                   })?.1 {
                    found = qty * volumeMilliliters[unit]! * gramsPerCup / 236.588
                }
            }
        }
        return found
    }

    private static func midpointRanges(_ s: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s+to\s+(\d+(?:\.\d+)?)"#) else { return s }
        let ns = s as NSString
        var out = s
        for match in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            guard match.numberOfRanges > 2,
                  let aRange = Range(match.range(at: 1), in: out),
                  let bRange = Range(match.range(at: 2), in: out),
                  let span = Range(match.range, in: out),
                  let a = Double(out[aRange]), let b = Double(out[bRange]) else { continue }
            out.replaceSubrange(span, with: String((a + b) / 2))
        }
        return out
    }

    private struct Macro { let kcal, carbs, protein, fat: Double }

    /// Compact table of common ingredients, per 100g. Server DB replaces this.
    private static func lookup(_ name: String) -> Macro? {
        // Ordered specific → generic; first substring match wins (so "buttermilk" ≠ "butter").
        let table: [(String, Macro)] = [
            ("buttermilk", Macro(kcal: 40, carbs: 4.8, protein: 3.3, fat: 0.9)),
            ("ghee", Macro(kcal: 900, carbs: 0, protein: 0, fat: 100)),
            ("butter", Macro(kcal: 717, carbs: 0.1, protein: 0.9, fat: 81)),
            ("cornstarch", Macro(kcal: 381, carbs: 91, protein: 0.3, fat: 0.1)),
            ("cornflour", Macro(kcal: 381, carbs: 91, protein: 0.3, fat: 0.1)),
            ("paneer", Macro(kcal: 265, carbs: 6, protein: 18, fat: 20)),
            // meats & seafood (mutton/lamb/goat were missing → main ingredient counted as 0)
            ("mutton", Macro(kcal: 165, carbs: 0, protein: 26, fat: 6)),
            ("goat", Macro(kcal: 143, carbs: 0, protein: 27, fat: 3)),
            ("lamb", Macro(kcal: 258, carbs: 0, protein: 25, fat: 17)),
            ("keema", Macro(kcal: 165, carbs: 0, protein: 26, fat: 6)),
            ("qeema", Macro(kcal: 165, carbs: 0, protein: 26, fat: 6)),
            ("mince", Macro(kcal: 165, carbs: 0, protein: 26, fat: 6)),
            ("chicken", Macro(kcal: 165, carbs: 0, protein: 31, fat: 3.6)),
            ("bacon", Macro(kcal: 541, carbs: 1.4, protein: 37, fat: 42)),
            ("beef", Macro(kcal: 250, carbs: 0, protein: 26, fat: 15)),
            ("pork", Macro(kcal: 242, carbs: 0, protein: 27, fat: 14)),
            ("prawn", Macro(kcal: 99, carbs: 0.2, protein: 24, fat: 0.3)),
            ("shrimp", Macro(kcal: 99, carbs: 0.2, protein: 24, fat: 0.3)),
            ("fish", Macro(kcal: 206, carbs: 0, protein: 22, fat: 12)),
            ("egg", Macro(kcal: 155, carbs: 1.1, protein: 13, fat: 11)),
            // legumes / flours / grains
            ("chickpea", Macro(kcal: 164, carbs: 27, protein: 9, fat: 2.6)),
            ("chana", Macro(kcal: 164, carbs: 27, protein: 9, fat: 2.6)),
            ("rajma", Macro(kcal: 127, carbs: 23, protein: 9, fat: 0.5)),
            ("lentil", Macro(kcal: 116, carbs: 20, protein: 9, fat: 0.4)),
            ("dal", Macro(kcal: 116, carbs: 20, protein: 9, fat: 0.4)),
            ("bean", Macro(kcal: 127, carbs: 23, protein: 9, fat: 0.5)),
            ("besan", Macro(kcal: 387, carbs: 58, protein: 22, fat: 7)),
            ("flour", Macro(kcal: 364, carbs: 76, protein: 10, fat: 1)),
            ("roti", Macro(kcal: 297, carbs: 46, protein: 11, fat: 7)),
            ("chapati", Macro(kcal: 297, carbs: 46, protein: 11, fat: 7)),
            ("bread", Macro(kcal: 265, carbs: 49, protein: 9, fat: 3.2)),
            ("pasta", Macro(kcal: 158, carbs: 31, protein: 6, fat: 0.9)),
            ("rice", Macro(kcal: 130, carbs: 28, protein: 2.7, fat: 0.3)),
            // nuts (rich gravies)
            ("cashew", Macro(kcal: 553, carbs: 30, protein: 18, fat: 44)),
            ("almond", Macro(kcal: 579, carbs: 22, protein: 21, fat: 50)),
            ("peanut", Macro(kcal: 567, carbs: 16, protein: 26, fat: 49)),
            // vegetables / aromatics
            ("onion", Macro(kcal: 40, carbs: 9, protein: 1.1, fat: 0.1)),
            ("tomato", Macro(kcal: 18, carbs: 3.9, protein: 0.9, fat: 0.2)),
            ("potato", Macro(kcal: 77, carbs: 17, protein: 2, fat: 0.1)),
            ("ginger", Macro(kcal: 80, carbs: 18, protein: 1.8, fat: 0.8)),
            ("garlic", Macro(kcal: 149, carbs: 33, protein: 6.4, fat: 0.5)),
            ("spinach", Macro(kcal: 23, carbs: 3.6, protein: 2.9, fat: 0.4)),
            ("carrot", Macro(kcal: 41, carbs: 10, protein: 0.9, fat: 0.2)),
            ("parsley", Macro(kcal: 36, carbs: 6, protein: 3, fat: 0.8)),
            ("mint", Macro(kcal: 44, carbs: 8, protein: 3.3, fat: 0.7)),
            ("lemon", Macro(kcal: 29, carbs: 9, protein: 1.1, fat: 0.3)),
            ("mayonnaise", Macro(kcal: 680, carbs: 0.6, protein: 1, fat: 75)),
            ("mayo", Macro(kcal: 680, carbs: 0.6, protein: 1, fat: 75)),
            // dairy (coconut BEFORE milk/cream so "coconut milk" isn't read as milk)
            ("coconut milk", Macro(kcal: 230, carbs: 6, protein: 2.3, fat: 24)),
            ("coconut", Macro(kcal: 354, carbs: 15, protein: 3.3, fat: 33)),
            ("cheese", Macro(kcal: 402, carbs: 1.3, protein: 25, fat: 33)),
            ("cream", Macro(kcal: 340, carbs: 2.8, protein: 2.1, fat: 36)),
            ("curd", Macro(kcal: 61, carbs: 4.7, protein: 3.5, fat: 3.3)),
            ("dahi", Macro(kcal: 61, carbs: 4.7, protein: 3.5, fat: 3.3)),
            ("yogurt", Macro(kcal: 61, carbs: 4.7, protein: 3.5, fat: 3.3)),
            ("yoghurt", Macro(kcal: 61, carbs: 4.7, protein: 3.5, fat: 3.3)),
            ("milk", Macro(kcal: 42, carbs: 5, protein: 3.4, fat: 1)),
            ("brown sugar", Macro(kcal: 380, carbs: 98, protein: 0, fat: 0)),
            ("sugar", Macro(kcal: 387, carbs: 100, protein: 0, fat: 0)),
            ("honey", Macro(kcal: 304, carbs: 82, protein: 0.3, fat: 0)),
            ("salt", Macro(kcal: 0, carbs: 0, protein: 0, fat: 0)),
            ("oil", Macro(kcal: 884, carbs: 0, protein: 0, fat: 100))
        ]
        for (key, macro) in table where name.contains(key) { return macro }
        return nil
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
