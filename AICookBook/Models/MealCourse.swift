//
//  MealCourse.swift
//  CraveCircle (AICookBook)
//
//  Starter, main course or dessert, for Home's 3-course plate (the thali). Design by the
//  anims-and-dashboard-change branch; ported to main with these fixes:
//  • Pancake, waffle and crepe are not desserts (a masala dosa "crepe" was served as dessert).
//  • Each answer is cached per recipe version and uses literal search, like meal slots.
//  • A plate only uses dishes that really are that course: no curry under "Dessert".
//

import Foundation

enum MealCourse: String, Codable, CaseIterable, Identifiable {
    case starter, main, dessert
    var id: String { rawValue }

    var title: String {
        switch self {
        case .starter: return "Starter"
        case .main:    return "Main Course"
        case .dessert: return "Dessert"
        }
    }

    var eyebrow: String { title.uppercased() }

    struct ThaliSelection: Equatable {
        let starter: Recipe
        let main: Recipe
        let dessert: Recipe

        var dishes: [Recipe] { [starter, main, dessert] }
        var ids: Set<String> { [starter.id, main.id, dessert.id] }

        func replacing(_ course: MealCourse, with r: Recipe) -> ThaliSelection {
            switch course {
            case .starter: return .init(starter: r, main: main, dessert: dessert)
            case .main:    return .init(starter: starter, main: r, dessert: dessert)
            case .dessert: return .init(starter: starter, main: main, dessert: r)
            }
        }
    }

    /// Never on the plate: breakfast dishes, drinks (a "Masala Chai" was a main course), breads, and sides or dips that aren't a course of their
    /// own (rasam and sambar go with rice; salsa and hummus go with something else).
    static let offPlateKeywords: [String] = [
        "pancake", "waffle", "french toast", "avocado toast", "omelet", "omelette", "frittata",
        "granola", "porridge", "oatmeal", "overnight oats", "smoothie", "acai", "açaí", "muffin",
        "chai", "tea", "coffee", "lassi", "juice", "milkshake", "naan", "parotta",
        "rasam", "sambar", "raita", "chutney", "pickle", "achar", "salsa", "dip", "hummus",
        "guacamole", "tzatziki", "sauce", "dressing"
    ]

    static let dessertKeywords: [String] = [
        "dessert", "cake", "cookie", "brownie", "tiramisu", "gulab jamun", "jamun",
        "kheer", "halwa", "rasmalai", "rasgulla", "jalebi", "ladoo", "laddu", "barfi",
        "payasam", "pudding", "mousse", "tart", "pie", "cheesecake", "gelato",
        "ice cream", "sorbet", "churro", "baklava", "truffle", "fudge", "macaron",
        "pastry", "cupcake", "lava cake", "souffle", "soufflé", "shrikhand",
        "rabri", "sandesh", "phirni", "kulfi", "snickerdoodle", "shortbread", "banana bread",
        "sweet crepe", "crumble", "cobbler", "panna cotta", "creme brulee", "custard"
    ]

    /// A dessert word next to one of these is a savoury dish ("Chicken Pot Pie").
    static let savouryKeywords: [String] = [
        "chicken", "beef", "pork", "lamb", "mutton", "fish", "shrimp", "prawn", "ham", "bacon",
        "turkey", "pot pie", "shepherd", "cottage pie", "quiche"
    ]

    static let mainKeywords: [String] = [
        "curry", "masala", "biryani", "pulao", "dal", "daal", "rogan josh", "korma",
        "butter chicken", "chole", "rajma", "dosa", "pav bhaji", "pasta", "rigatoni",
        "spaghetti", "lasagna", "risotto", "pizza", "burger", "taco", "burrito",
        "bibimbap", "udon", "ramen", "pho", "salmon", "steak", "roast", "stew",
        "casserole", "paella", "noodle", "fried rice", "stir fry", "pad krapow",
        "shakshuka", "bhature", "paratha", "uttapam", "chettinad", "makhani", "khichdi",
        "thali", "sabzi", "palak paneer", "kadai", "kadhai", "vindaloo", "nihari", "keema",
        "enchilada", "quesadilla", "fajita", "carnitas", "teriyaki", "alfredo", "fettuccine",
        "carbonara", "gnocchi", "macaroni", "mac and cheese", "chili", "ribs", "parmesan",
        "parmigiana", "egg foo young", "pad thai", "pot pie", "pie", "wrap", "kathi roll", "bowl",
        "sandwich", "meatball", "schnitzel", "kofta", "pot roast", "jambalaya", "gumbo"
    ]

    static let starterKeywords: [String] = [
        "starter", "appetizer", "chaat", "samosa", "pakora", "pakoda", "tikki",
        "bhajji", "bhaji", "vada", "soup", "chowder", "bisque", "salad", "wing", "gyoza",
        "dumpling", "spring roll", "summer roll", "skewer", "satay", "kebab", "kabab", "tikka",
        "mezze", "bruschetta", "crostini", "nachos", "fritter", "pani puri", "panipuri",
        "golgappa", "bhel", "momos", "dhokla", "falafel", "spring rolls", "croquette",
        "arancini", "ceviche", "tempura", "calamari", "papdi"
    ]

    /// Indian sweets. The cuisine check reads savoury words (masala, ghee, tandoori), so a
    /// gulab jamun didn't count as Indian and the plate lost its "Today's Thali" dessert.
    static let indianSweets: [String] = [
        "gulab jamun", "jamun", "kheer", "halwa", "rasmalai", "rasgulla", "jalebi", "ladoo",
        "laddu", "barfi", "payasam", "shrikhand", "rabri", "sandesh", "phirni", "kulfi",
        "mysore pak", "peda", "gajar"
    ]

    /// Starter, main or dessert, by whole words in the title, else the description. Dessert words win
    /// ("Paneer Kheer" is pudding), then main words ("Chicken Tikka Masala" is a main), then
    /// starter words. Nil when no word matches: a salsa or a smoothie never lands on the plate as
    /// a "main". Cached per recipe version.
    static func classify(_ recipe: Recipe) -> MealCourse? {
        RecipeMemo.courses.value(for: RecipeMemo.key(for: recipe)) {
            classify(title: recipe.title, description: recipe.description)
        }
    }

    /// The title decides first; the description only when the title has no course word.
    /// ("Samosa Chaat" stays a starter even if its description mentions masala.)
    static func classify(title: String, description: String?) -> MealCourse? {
        let inTitle = wordMatcher(title: title, description: nil)
        // A breakfast or a side by its name stays off the plate, whatever the description says.
        if offPlateKeywords.contains(where: inTitle) { return nil }
        if let c = course(inTitle) { return c }
        guard let description else { return nil }
        let inDescription = wordMatcher(title: description, description: nil)
        if offPlateKeywords.contains(where: inDescription) && !mainKeywords.contains(where: inDescription) {
            return nil
        }
        return course(inDescription)
    }

    /// Soups and salads are starters even with a main word in them ("Chicken and Gnocchi Soup"),
    /// unless they're a meal in a bowl (ramen, pho, laksa).
    static let soupOrSalad: [String] = ["soup", "chowder", "bisque", "salad"]
    static let mealSoups: [String] = ["ramen", "pho", "laksa"]

    /// Dessert words win unless the dish is savoury; then soups and salads; then main words
    /// ("Chicken Tikka Masala" is a main, not a tikka starter); then starter words.
    private static func course(_ has: (String) -> Bool) -> MealCourse? {
        if dessertKeywords.contains(where: has) && !savouryKeywords.contains(where: has) { return .dessert }
        if soupOrSalad.contains(where: has) && !mealSoups.contains(where: has) { return .starter }
        if mainKeywords.contains(where: has) { return .main }
        if starterKeywords.contains(where: has) { return .starter }
        return nil
    }

    static func isIndianSweet(_ recipe: Recipe) -> Bool {
        classify(recipe) == .dessert
            && indianSweets.contains(where: wordMatcher(title: recipe.title, description: recipe.description))
    }

    /// Whole-word (or plural) test over the title and description, with literal search.
    private static func wordMatcher(title: String, description: String?) -> (String) -> Bool {
        let raw = [title, description ?? ""].joined(separator: " ").lowercased()
        let bag = " " + raw.split { !$0.isLetter }.joined(separator: " ") + " "
        return { word in
            bag.range(of: " " + word + " ", options: .literal) != nil
                || bag.range(of: " " + word + "s ", options: .literal) != nil
        }
    }

    /// True when `pool` has at least one real starter, main and dessert.
    static func canPlate(_ pool: [Recipe]) -> Bool {
        var seen = Set<MealCourse>()
        for r in pool {
            if let c = classify(r) { seen.insert(c) }
            if seen.count == 3 { return true }
        }
        return false
    }

    /// One starter, one main and one dessert from `pool`, each really that course. Prefers dishes
    /// other than `current`, so Randomize gives a new plate where it can. Nil when a course is missing.
    static func pickThali(
        from pool: [Recipe],
        avoiding current: (starter: String?, main: String?, dessert: String?) = (nil, nil, nil)
    ) -> ThaliSelection? {
        guard pool.count >= 3 else { return nil }
        let grouped = Dictionary(grouping: pool, by: { classify($0) })

        func choose(_ course: MealCourse, previousID: String?) -> Recipe? {
            let candidates = grouped[course] ?? []
            let fresh = candidates.filter { $0.id != previousID }
            return (fresh.isEmpty ? candidates : fresh).randomElement()
        }

        guard let main = choose(.main, previousID: current.main),
              let starter = choose(.starter, previousID: current.starter),
              let dessert = choose(.dessert, previousID: current.dessert)
        else { return nil }
        return ThaliSelection(starter: starter, main: main, dessert: dessert)
    }

    /// The plate for a given day: the same dishes all day (and across redraws), a new plate
    /// tomorrow. Nil when a course is missing.
    static func plateOfTheDay(from pool: [Recipe], day: Date = .now) -> ThaliSelection? {
        guard pool.count >= 3 else { return nil }
        let dayNumber = UInt64(max(0, Calendar.current.ordinality(of: .day, in: .era, for: day) ?? 0))
        var rng = FeedShuffleRNG(seed: dayNumber &* 2_654_435_761)
        let grouped = Dictionary(grouping: pool.sorted { $0.id < $1.id }, by: { classify($0) })
        guard let main = grouped[.main]?.randomElement(using: &rng),
              let starter = grouped[.starter]?.randomElement(using: &rng),
              let dessert = grouped[.dessert]?.randomElement(using: &rng)
        else { return nil }
        return ThaliSelection(starter: starter, main: main, dessert: dessert)
    }

    /// Another dish of the same course that isn't on the plate. Nil when there is none.
    static func pickReplacement(for course: MealCourse, in pool: [Recipe], current: ThaliSelection) -> Recipe? {
        let used = current.ids
        return pool.filter { classify($0) == course && !used.contains($0.id) }.randomElement()
    }
}
