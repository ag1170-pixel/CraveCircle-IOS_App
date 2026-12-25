//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: RecommendationEngine.swift
// ==============================================================================
//
// 1. PURPOSE:
//    On-device recommendation algorithm tailoring suggested dishes to user tastes.
//
// 2. ARCHITECTURAL ROLE:
//    Analyzes recently viewed, liked, and saved recipes to rank dishes based on cuisine and ingredient affinity.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "RecommendationEngine runs on the phone to suggest dishes on the Home feed. It scores recipes based on dietary preferences and past cooking history without profiling users on external servers."
//
// ==============================================================================
//

//
//  RecommendationEngine.swift
//  CraveCircle (AICookBook)
//
//  On-device, content-based recommender. It reads the user's own interaction history
//  (views weighted by dwell time, plus likes / saves / grocery-adds / cooks) and ranks
//  candidate recipes by how similar they are to what the user actually engages with —
//  so "Suggested for You" reflects what they spend time on, not a random shuffle.
//
//  This runs entirely on-device (private, zero-latency, no server needed). When the Supabase
//  scoring RPC lands it can replace or blend with this; the interface stays the same.
//

import Foundation

enum RecommendationEngine {

    /// How strongly each kind of interaction signals real interest. Dwell (a `view`) is scored
    /// separately from its duration; explicit intent (cooking, shopping) outweighs a glance.
    private static func baseWeight(for eventType: String) -> Double {
        switch eventType {
        case "cook":    return 6      // started cooking — strongest signal
        case "grocery": return 5      // added ingredients to shop — high intent
        case "save":    return 4
        case "like":    return 4
        case "interested": return 5
        case "not_interested": return -4
        case "comment": return 2
        case "view":    return 1      // a glance; dwell time adds the rest (see below)
        default:        return 1
        }
    }

    /// Ranked suggestions. `history` is the user's own events; `excluding` are recipes to keep
    /// out of the feed (owned, already saved). Falls back to a fresh, un-owned sample when there
    /// isn't enough signal yet (cold start), so a brand-new user still sees something sensible.
    static func suggestions(
        from allRecipes: [Recipe],
        history: [AppEnvironment.InteractionEvent],
        excluding excludedIds: Set<String>,
        preferredCuisines: Set<String> = [],
        limit: Int = 8
    ) -> [Recipe] {
        let candidates = allRecipes.filter { !excludedIds.contains($0.id) }
        guard !candidates.isEmpty else { return [] }

        let byId = Dictionary(allRecipes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        // Build the taste profile: a weighted bag of tokens from every recipe the user engaged with.
        var profile: [String: Double] = [:]
        var totalSignal = 0.0
        for event in history {
            guard let recipe = byId[event.recipeId] else { continue }
            var weight = baseWeight(for: event.eventType)
            if event.eventType == "view", let secs = event.durationSeconds {
                // Longer dwell = stronger interest, capped so one long view can't dominate.
                weight += min(Double(secs) / 10.0, 4.0)
            }
            guard weight != 0 else { continue }
            totalSignal += weight
            for token in tokens(for: recipe) {
                profile[token, default: 0] += weight
            }
        }

        // Cold start / too little signal → rank by the cuisines picked at onboarding (so the feed
        // is personal on day one), else a fresh sample.
        guard totalSignal >= 2, !profile.isEmpty else {
            if !preferredCuisines.isEmpty {
                let ranked = candidates.map { ($0, cuisineMatchCount($0, preferredCuisines)) }
                    .sorted { $0.1 > $1.1 }
                if ranked.first?.1 ?? 0 > 0 { return Array(ranked.prefix(limit).map { $0.0 }) }
            }
            return Array(candidates.shuffled().prefix(limit))
        }

        // Score each candidate by cosine-style similarity to the profile, normalized by the
        // candidate's own token count so long ingredient lists don't win automatically.
        let scored = candidates.map { recipe -> (Recipe, Double) in
            let toks = tokens(for: recipe)
            guard !toks.isEmpty else { return (recipe, 0) }
            let dot = toks.reduce(0.0) { $0 + (profile[$1] ?? 0) }
            return (recipe, dot / Double(toks.count).squareRoot())
        }

        let ranked = scored.sorted { $0.1 > $1.1 }
        // If nothing matched the profile at all, don't return an arbitrary order — sample instead.
        if ranked.first?.1 ?? 0 <= 0 {
            return Array(candidates.shuffled().prefix(limit))
        }
        return ranked.prefix(limit).map { $0.0 }
    }

    /// A short, honest reason a recipe is suggested — the engaged recipe that most drove the match
    /// (e.g. "Because you viewed Paneer Tikka"). Returns nil when there isn't a real personalized
    /// signal yet, so a new user sees no cook claim and the UI shows no chip.
    static func reason(for candidate: Recipe, history: [AppEnvironment.InteractionEvent], allRecipes: [Recipe]) -> String? {
        guard !history.isEmpty else { return nil }
        let byId = Dictionary(allRecipes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let candTokens = tokens(for: candidate)
        guard !candTokens.isEmpty else { return nil }

        // Strongest single interaction per source recipe (a cook outweighs a glance).
        var strongest: [String: Double] = [:]
        for e in history {
            guard let r = byId[e.recipeId], r.id != candidate.id else { continue }
            var w = baseWeight(for: e.eventType)
            if e.eventType == "view", let s = e.durationSeconds { w += min(Double(s) / 10.0, 4.0) }
            if let ex = strongest[r.id], ex >= w { continue }
            strongest[r.id] = w
        }

        // Pick the source recipe whose token overlap × signal is largest.
        var best: (title: String, score: Double)?
        for (rid, weight) in strongest {
            guard let r = byId[rid] else { continue }
            let overlap = tokens(for: r).intersection(candTokens).count
            guard overlap > 0 else { continue }
            let score = weight * Double(overlap)
            if best == nil || score > best!.score { best = (r.title, score) }
        }
        guard let best else { return nil }
        return "Because you viewed \(best.title)"
    }

    // MARK: - Cuisines (onboarding taste picks → day-one personalization)

    /// The cuisines offered at onboarding, each with signature keywords found in a recipe's title
    /// or ingredients. Keys are stable ids stored in `preferredCuisines`.
    static let cuisines: [(id: String, label: String, keywords: [String])] = [
        ("indian",        "Indian",        ["paneer","masala","curry","tikka","dal","daal","naan","tandoori","ghee","garam","biryani","chutney","samosa"]),
        ("streetfood",    "Street food",   ["pav bhaji","vada pav","chaat","pani puri","golgappa","bhel","dabeli","kathi roll","frankie","momos","kachori","chole bhature","bhature","pakora","pakoda","misal"]),
        ("italian",       "Italian",       ["pasta","rigatoni","spaghetti","parmesan","basil","mozzarella","risotto","pesto","pizza","carbonara","lasagna","fettuccine","alfredo","gnocchi","minestrone","bruschetta","ricotta","bolognese"]),
        ("mexican",       "Mexican",       ["taco","burrito","salsa","chipotle","guacamole","tortilla","quesadilla","enchilada","jalapeno","fajita","carnitas","nacho","refried"]),
        ("korean",        "Korean",        ["gochujang","kimchi","bibimbap","bulgogi","tteokbokki","gochugaru"]),
        ("thai",          "Thai",          ["thai","lemongrass","coconut milk","pad","tom yum","fish sauce","basil","pad thai"]),
        ("chinese",       "Chinese",       ["soy","hoisin","szechuan","sichuan","dumpling","fried rice","noodle","wok","ginger scallion","stir-fry","stir fry","egg foo young","scallion"]),
        ("japanese",      "Japanese",      ["miso","soy","teriyaki","udon","ramen","sushi","dashi","panko","gyoza"]),
        ("american",      "American",      ["burger","bbq","cheddar","bacon","fries","mac and cheese","buffalo","pancake","ribs","pot pie","chowder","chili","waffle","macaroni","french toast"]),
        ("desserts",      "Desserts",      ["sugar","chocolate","vanilla","cake","cookie","caramel","cream","pancake","tiramisu","brownie","cheesecake","shortbread","snickerdoodle","muffin","banana bread","pie","crepe"])
    ]

    /// Preserve matching for Mediterranean IDs already saved on existing profiles.
    private static let legacyCuisinePreferences: [(id: String, label: String, keywords: [String])] = [
        ("mediterranean", "Mediterranean", ["hummus","feta","olive","falafel","tahini","pita","tzatziki","shakshuka","harissa","greek","kalamata"])
    ]

    private static var recommendationCuisines: [(id: String, label: String, keywords: [String])] {
        cuisines + legacyCuisinePreferences
    }

    private static func recipeText(_ r: Recipe) -> String {
        (r.title + " " + r.linesForChecks.joined(separator: " ")).lowercased()
    }

    private static func cuisineMatchCount(_ r: Recipe, _ ids: Set<String>) -> Int {
        // Same answer as matching each wanted cuisine's keywords, read from the cached list.
        cuisineIds(for: r).reduce(0) { $0 + (ids.contains($1) ? 1 : 0) }
    }

    /// A cold-start reason ("Because you love Indian") when a suggestion matches a picked cuisine.
    static func cuisineReason(for r: Recipe, preferredCuisines ids: Set<String>) -> String? {
        let matched = Set(cuisineIds(for: r))
        for c in recommendationCuisines where ids.contains(c.id) && matched.contains(c.id) {
            return "Because you love \(c.label)"
        }
        return nil
    }

    // MARK: - Feature extraction

    /// Tokens that describe a recipe: words from its title and ingredient names, plus the creator
    /// handle as a strong single token (following a creator's taste is a real signal).
    private static func tokens(for recipe: Recipe) -> Set<String> {
        RecipeMemo.tokens.value(for: RecipeMemo.key(for: recipe)) { readTokens(recipe) }
    }

    /// For RecipeMemo.prewarm: worked out in the background before the suggestions ask.
    static func warmTokens(for recipe: Recipe) { _ = tokens(for: recipe) }

    private static func readTokens(_ recipe: Recipe) -> Set<String> {
        var out = Set<String>()
        out.formUnion(words(recipe.title))
        for item in recipe.linesForChecks { out.formUnion(words(item)) }
        if let handle = recipe.ownerUsername, !handle.isEmpty {
            out.insert("@" + handle.replacingOccurrences(of: "@", with: "").lowercased())
        }
        return out
    }

    private static let stopwords: Set<String> = [
        "the", "and", "for", "with", "you", "your", "this", "that", "from", "into", "add", "cup",
        "cups", "tbsp", "tsp", "tablespoon", "teaspoon", "gram", "grams", "ounce", "ounces", "pinch",
        "fresh", "chopped", "sliced", "diced", "large", "small", "medium", "cut", "some", "taste",
        "min", "mins", "minute", "minutes", "recipe", "easy", "quick", "best", "make", "made"
    ]

    private static func words(_ text: String) -> Set<String> {
        let cleaned = text.lowercased().unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return Set(
            String(cleaned)
                .split(separator: " ")
                .map(String.init)
                .filter { $0.count >= 3 && !stopwords.contains($0) && Int($0) == nil }
        )
    }
}

// MARK: - Onboarding answers → feed order

extension RecommendationEngine {
    /// Cuisine ids a recipe matches (by title and ingredient keywords), in list order.
    /// Worked out once per recipe version (see RecipeMemo); every feed ranking asks for it.
    static func cuisineIds(for r: Recipe) -> [String] {
        RecipeMemo.cuisineIds.value(for: RecipeMemo.key(for: r)) {
            let text = recipeText(r)
            return recommendationCuisines.filter { c in
                c.keywords.contains { text.range(of: $0, options: .literal) != nil }
            }.map(\.id)
        }
    }

    /// Points a recipe earns from the onboarding answers. Rules (diet, allergens) are applied
    /// before this; this only decides the order of what is left.
    static func answerScore(_ r: Recipe,
                            goals: Set<CookingGoal>,
                            preferredCuisines: Set<String>,
                            nutrition: RecipeNutrition?,
                            cuisines: [String]? = nil) -> Int {
        var score = 0
        if !preferredCuisines.isDisjoint(with: cuisines ?? cuisineIds(for: r)) { score += 30 }
        let minutes = RecipeSearch.totalMinutes(r)
        if goals.contains(.quick), minutes > 0, minutes <= 30 { score += 20 }
        if goals.contains(.protein), (nutrition?.proteinG ?? 0) >= 20 { score += 20 }
        if goals.contains(.healthier), let kcal = nutrition?.calories, kcal > 0, kcal < 500 { score += 15 }
        if goals.contains(.improve), r.ingredients.flatMap(\.items).count <= 10 { score += 15 }
        return score
    }

    /// The feed in answer order:
    /// 1. sort by `answerScore`, keeping the incoming order (taste history) for ties;
    /// 2. with "Try new cuisines", every 4th place goes to a dish from a cuisine not picked;
    /// 3. no more than 2 dishes of one cuisine in any 6 in a row, so it never turns into one dish type.
    /// "See all" and Discover never stop at the favourite cuisines: the ranked picks first, then
    /// every other dish in `all` (favourite cuisines before the rest, each kept in `all`'s order),
    /// each recipe once. Picking Indian at onboarding still shows Italian after the Indian dishes.
    static func favouritesThenEverything(ranked: [Recipe], all: [Recipe], preferredCuisines: Set<String>) -> [Recipe] {
        var seen = Set<String>()
        var out: [Recipe] = []
        for recipe in ranked where seen.insert(recipe.id).inserted { out.append(recipe) }
        let rest = all.filter { !seen.contains($0.id) }
        let favourite = rest.filter { !preferredCuisines.isDisjoint(with: cuisineIds(for: $0)) }
        let favouriteIds = Set(favourite.map(\.id))
        for recipe in favourite + rest.filter({ !favouriteIds.contains($0.id) }) where seen.insert(recipe.id).inserted {
            out.append(recipe)
        }
        return out
    }

    static func answerOrdered(_ recipes: [Recipe],
                              goals: Set<CookingGoal>,
                              preferredCuisines: Set<String>,
                              nutrition: (Recipe) -> RecipeNutrition?) -> [Recipe] {
        // Each recipe's cuisines once: Home recomputes this on every redraw.
        let cuisinesOf = Dictionary(recipes.map { ($0.id, cuisineIds(for: $0)) }, uniquingKeysWith: { a, _ in a })
        let scored = recipes.enumerated().map { item in
            (index: item.offset, recipe: item.element,
             score: answerScore(item.element, goals: goals, preferredCuisines: preferredCuisines,
                                nutrition: nutrition(item.element), cuisines: cuisinesOf[item.element.id] ?? []))
        }
        var queue = scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }.map(\.recipe)

        var out: [Recipe] = []
        var mainOfOut: [String?] = []
        while !queue.isEmpty {
            var pick = 0
            if goals.contains(.tryNew), !preferredCuisines.isEmpty, out.count % 4 == 3,
               let fresh = queue.firstIndex(where: { r in
                   let ids = cuisinesOf[r.id] ?? []
                   return !ids.isEmpty && preferredCuisines.isDisjoint(with: ids)
               }) {
                pick = fresh
            } else if let varied = queue.firstIndex(where: { r in
                guard let main = cuisinesOf[r.id]?.first else { return true }
                return mainOfOut.suffix(5).filter { $0 == main }.count < 2
            }) {
                pick = varied
            }
            let chosen = queue.remove(at: pick)
            out.append(chosen)
            mainOfOut.append(cuisinesOf[chosen.id]?.first)
        }
        return out
    }
}
