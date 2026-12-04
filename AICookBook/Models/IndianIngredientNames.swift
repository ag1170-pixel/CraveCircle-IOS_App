//
//  IndianIngredientNames.swift
//  CraveCircle (AICookBook)
//
//  "Indian names" for ingredients. Many Indian home cooks know badam, haldi, bhindi and
//  patta gobi, not almond, turmeric, okra and cabbage. With the Profile switch on, recipe
//  ingredients, steps, cook mode and the grocery list show the names they use at home, in
//  Roman script (how they type and read on a phone). The stored recipe stays in English, so
//  nothing changes for anyone else and turning it off brings the English back.
//
//  Search uses the same list the other way, so typing "badam" finds almond recipes whether
//  the switch is on or not.
//

import Foundation

enum IndianIngredientNames {
    /// Profile switch. Off by default.
    static let key = "indian_ingredient_names"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// The text to show: Indian names when the switch is on, the text as-is otherwise.
    static func shown(_ text: String) -> String {
        isOn ? apply(text) : text
    }

    /// English → the name Indian home cooks use. Singular English; plurals ("almonds",
    /// "tomatoes", "chillies", "bay leaves") are matched automatically. Longer phrases win,
    /// so "red chilli powder" is not read as "red" + "chilli" + "powder".
    /// An empty value means "leave this phrase in English": it stops a shorter entry from
    /// changing part of it (peanut butter, tomato ketchup, chilli flakes).
    static let table: [(english: String, indian: String)] = [
        // Spices and masalas
        ("turmeric", "haldi"),
        ("cumin seed", "jeera"), ("cumin powder", "jeera powder"), ("ground cumin", "jeera powder"),
        ("roasted cumin powder", "bhuna jeera powder"), ("cumin", "jeera"),
        ("black cumin", "shahi jeera"), ("caraway seed", "shahi jeera"), ("caraway", "shahi jeera"),
        ("coriander powder", "dhaniya powder"), ("ground coriander", "dhaniya powder"),
        ("coriander seed", "sabut dhaniya"), ("coriander leaf", "hara dhaniya"),
        ("fresh coriander", "hara dhaniya"), ("fresh coriander leaf", "hara dhaniya"),
        ("cilantro", "hara dhaniya"), ("coriander", "dhaniya"),
        ("mustard seed", "rai"), ("black mustard seed", "rai"), ("mustard oil", "sarson ka tel"),
        ("mustard green", "sarson ka saag"), ("dijon mustard", ""), ("mustard sauce", ""), ("mustard", "sarson"),
        ("fenugreek seed", "methi dana"), ("dried fenugreek leaf", "kasuri methi"),
        ("dry fenugreek leaf", "kasuri methi"), ("fenugreek leaf", "methi"), ("fenugreek", "methi"),
        ("fennel seed", "saunf"), ("fennel", "saunf"),
        ("carom seed", "ajwain"), ("carom", "ajwain"), ("bishop's weed", "ajwain"),
        ("nigella seed", "kalonji"), ("black onion seed", "kalonji"), ("onion seed", "kalonji"), ("nigella", "kalonji"),
        ("asafoetida", "hing"), ("asafetida", "hing"),
        ("green cardamom", "hari elaichi"), ("black cardamom", "badi elaichi"),
        ("cardamom powder", "elaichi powder"), ("cardamom pod", "elaichi"), ("cardamom", "elaichi"),
        ("clove", "laung"),
        ("cinnamon stick", "dalchini"), ("cinnamon", "dalchini"),
        ("bay leaf", "tej patta"), ("indian bay leaf", "tej patta"),
        ("star anise", "chakri phool"), ("mace", "javitri"), ("nutmeg", "jaiphal"),
        ("saffron strand", "kesar"), ("saffron", "kesar"),
        ("dry mango powder", "amchur"), ("dried mango powder", "amchur"), ("mango powder", "amchur"),
        ("black salt", "kala namak"), ("rock salt", "sendha namak"), ("pink salt", "sendha namak"),
        ("tamarind", "imli"), ("jaggery", "gud"),
        ("white poppy seed", "khus khus"), ("poppy seed", "khus khus"),
        ("sesame oil", "til ka tel"), ("sesame seed", "til"), ("sesame", "til"),
        ("curry leaf", "kadi patta"), ("mint leaf", "pudina"), ("mint", "pudina"),
        ("dill leaf", "soya patta"), ("dill", "soya patta"),
        ("dry ginger powder", "saunth"), ("dry ginger", "saunth"), ("dried ginger", "saunth"),
        ("ground ginger", "saunth"), ("ginger powder", "saunth"),
        ("ginger garlic paste", "adrak lahsun paste"), ("ginger", "adrak"),
        ("garlic clove", "lahsun ki kali"), ("clove of garlic", "lahsun ki kali"),
        ("cloves of garlic", "lahsun ki kali"), ("clove garlic", "lahsun ki kali"),
        ("cloves garlic", "lahsun ki kali"), ("garlic", "lahsun"),
        ("black pepper powder", "kali mirch powder"), ("pepper powder", "kali mirch powder"),
        ("black peppercorn", "sabut kali mirch"), ("peppercorn", "sabut kali mirch"),
        ("black pepper", "kali mirch"),
        ("red bell pepper", "lal shimla mirch"), ("yellow bell pepper", "peeli shimla mirch"),
        ("green bell pepper", "shimla mirch"), ("bell pepper", "shimla mirch"), ("capsicum", "shimla mirch"),
        ("red pepper flake", ""), ("red pepper", "lal shimla mirch"), ("pepper", "kali mirch"),
        ("green chilli", "hari mirch"), ("green chili", "hari mirch"), ("green chile", "hari mirch"),
        ("kashmiri red chilli powder", "kashmiri lal mirch powder"),
        ("kashmiri chilli powder", "kashmiri lal mirch powder"), ("kashmiri chili powder", "kashmiri lal mirch powder"),
        ("red chilli powder", "lal mirch powder"), ("red chili powder", "lal mirch powder"),
        ("chilli powder", "lal mirch powder"), ("chili powder", "lal mirch powder"),
        ("dried red chilli", "sukhi lal mirch"), ("dry red chilli", "sukhi lal mirch"),
        ("whole red chilli", "sukhi lal mirch"), ("dried red chili", "sukhi lal mirch"),
        ("dry red chili", "sukhi lal mirch"), ("red chilli", "lal mirch"), ("red chili", "lal mirch"),
        ("chilli flake", ""), ("chili flake", ""), ("chilli sauce", ""), ("chili sauce", ""),
        ("chilli oil", ""), ("chili oil", ""), ("sweet chilli", ""),
        ("chilli", "mirch"), ("chili", "mirch"),

        // Vegetables
        ("okra", "bhindi"), ("lady finger", "bhindi"), ("ladies finger", "bhindi"), ("lady's finger", "bhindi"),
        ("cauliflower", "gobi"), ("red cabbage", "lal patta gobi"), ("cabbage", "patta gobi"),
        ("sweet potato", "shakarkandi"), ("baby potato", "chhote aloo"), ("potato", "aloo"),
        ("spring onion", "hara pyaz"), ("green onion", "hara pyaz"), ("scallion", "hara pyaz"),
        ("red onion", "pyaz"), ("onion", "pyaz"),
        ("tomato ketchup", ""), ("cherry tomato", ""), ("tomato", "tamatar"),
        ("snow pea", ""), ("sugar snap pea", ""), ("green pea", "matar"), ("pea", "matar"),
        ("spinach", "palak"), ("eggplant", "baingan"), ("aubergine", "baingan"), ("brinjal", "baingan"),
        ("bottle gourd", "lauki"), ("bitter gourd", "karela"), ("bitter melon", "karela"),
        ("ridge gourd", "turai"), ("snake gourd", "chichinda"), ("ash gourd", "petha"),
        ("ivy gourd", "kundru"), ("pointed gourd", "parwal"), ("apple gourd", "tinda"),
        ("pumpkin", "kaddu"), ("carrot", "gajar"), ("white radish", "mooli"), ("radish", "mooli"),
        ("beetroot", "chukandar"), ("beet", "chukandar"),
        ("colocasia", "arbi"), ("taro root", "arbi"), ("taro", "arbi"),
        ("elephant foot yam", "jimikand"), ("yam", "jimikand"),
        ("cucumber", "kheera"), ("cluster bean", "gawar"),
        ("raw banana", "kaccha kela"), ("plantain", "kaccha kela"), ("banana", "kela"),
        ("lemon juice", "nimbu ka ras"), ("lime juice", "nimbu ka ras"), ("lemon", "nimbu"), ("lime", "nimbu"),
        ("jackfruit", "kathal"), ("lotus stem", "kamal kakdi"), ("lotus root", "kamal kakdi"),
        ("amaranth leaf", "chaulai"), ("amaranth", "chaulai"), ("moringa", "sahjan"),

        // Fruit
        ("raw mango", "kairi"), ("green mango", "kairi"), ("mango", "aam"),
        ("apple cider vinegar", ""), ("custard apple", "sitaphal"), ("apple", "seb"),
        ("pomegranate seed", "anaar dana"), ("pomegranate", "anaar"), ("guava", "amrood"),
        ("papaya", "papita"), ("watermelon", "tarbooz"), ("muskmelon", "kharbooja"),
        ("grape", "angoor"), ("pineapple", "ananas"),
        ("indian gooseberry", "amla"), ("gooseberry", "amla"),
        ("dried fig", "anjeer"), ("fig", "anjeer"), ("dates", "khajoor"),
        ("golden raisin", "kishmish"), ("raisin", "kishmish"),
        ("dried apricot", "khubani"), ("apricot", "khubani"),
        ("desiccated coconut", "sukha nariyal"), ("dry coconut", "sukha nariyal"),
        ("grated coconut", "kasa hua nariyal"), ("fresh coconut", "nariyal"),
        ("coconut milk", "nariyal ka doodh"), ("coconut oil", "nariyal tel"),
        ("coconut water", "nariyal pani"), ("coconut", "nariyal"),

        // Nuts and seeds
        ("almond", "badam"), ("cashew nut", "kaju"), ("cashew", "kaju"), ("pistachio", "pista"),
        ("walnut", "akhrot"), ("peanut butter", ""), ("peanut oil", "moongphali ka tel"),
        ("groundnut oil", "moongphali ka tel"), ("peanut", "moongphali"), ("groundnut", "moongphali"),
        ("fox nut", "makhana"), ("lotus seed", "makhana"), ("melon seed", "magaz"), ("pine nut", "chilgoza"),

        // Dals and beans
        ("split pigeon pea", "toor dal"), ("pigeon pea", "toor dal"),
        ("split red lentil", "masoor dal"), ("red lentil", "masoor dal"), ("brown lentil", "sabut masoor"),
        ("lentil", "dal"),
        ("split green gram", "moong dal"), ("split mung bean", "moong dal"), ("green gram", "sabut moong"),
        ("mung bean", "moong"), ("moong bean", "moong"),
        ("split black gram", "urad dal"), ("whole black gram", "sabut urad"), ("black gram", "urad dal"),
        ("chickpea flour", "besan"), ("gram flour", "besan"),
        ("black chickpea", "kala chana"), ("split bengal gram", "chana dal"), ("bengal gram", "chana dal"),
        ("split chickpea", "chana dal"), ("chickpea", "chhole"), ("chick pea", "chhole"),
        ("garbanzo bean", "chhole"),
        ("red kidney bean", "rajma"), ("kidney bean", "rajma"),
        ("black-eyed pea", "lobia"), ("black eyed bean", "lobia"), ("horse gram", "kulthi"),

        // Flours and grains
        ("whole wheat flour", "atta"), ("wheat flour", "atta"),
        ("all-purpose flour", "maida"), ("plain flour", "maida"), ("refined flour", "maida"),
        ("fine semolina", "barik suji"), ("semolina", "suji"),
        ("rice flour", "chawal ka atta"),
        ("flattened rice", "poha"), ("beaten rice", "poha"), ("rice flake", "poha"), ("puffed rice", "murmura"),
        ("pearl millet", "bajra"), ("finger millet", "ragi"), ("sorghum", "jowar"),
        ("barnyard millet", "sama ke chawal"),
        ("broken wheat", "dalia"), ("cracked wheat", "dalia"), ("vermicelli", "seviyan"),
        ("tapioca pearl", "sabudana"), ("sago", "sabudana"),
        ("buckwheat flour", "kuttu ka atta"), ("buckwheat", "kuttu"),
        ("water chestnut flour", "singhare ka atta"),

        // Dairy and the rest
        ("greek yogurt", ""), ("hung curd", ""), ("plain yogurt", "dahi"),
        ("yogurt", "dahi"), ("yoghurt", "dahi"), ("curd", "dahi"),
        ("clarified butter", "ghee"), ("indian cottage cheese", "paneer"), ("cottage cheese", "paneer"),
        ("reduced milk solids", "khoya"), ("milk solids", "khoya"), ("buttermilk", "chaas"),
        ("rose water", "gulab jal"), ("edible silver leaf", "chandi ka varq"), ("silver leaf", "chandi ka varq"),
        ("rock sugar", "mishri"), ("sugar candy", "mishri"), ("fried onion", "birista"),

        // Everyday staples. Steps say "heat the oil, add salt" more than any spice name.
        // Dish names and foreign items that share a word stay English.
        ("salt", "namak"),
        ("olive oil", ""), ("vegetable oil", "tel"), ("cooking oil", "tel"), ("neutral oil", "tel"),
        ("refined oil", "tel"), ("sunflower oil", "tel"), ("oil", "tel"),
        ("brown sugar", ""), ("sugar snap pea", ""), ("powdered sugar", "pisi cheeni"),
        ("icing sugar", "pisi cheeni"), ("sugar", "cheeni"),
        ("water chestnut", "singhara"), ("water", "pani"),
        ("condensed milk", ""), ("milk powder", ""), ("milk", "doodh"),
        ("butter chicken", ""), ("butter masala", ""), ("butter naan", ""), ("butter", "makkhan"),
        ("fried rice", ""), ("rice vinegar", ""), ("rice noodle", ""), ("rice paper", ""), ("rice", "chawal"),
    ]

    // MARK: - Replacing

    /// Every spelling we match (lowercased, single spaces) → its Indian name ("" = keep English).
    private static let lookup: [String: String] = {
        var out: [String: String] = [:]
        for (english, indian) in table {
            for form in forms(of: english) where out[form] == nil { out[form] = indian }
        }
        return out
    }()

    /// One pattern for the whole list, longest phrase first so it wins at the same spot.
    /// Words may be split by spaces or hyphens ("all purpose", "all-purpose").
    nonisolated(unsafe) private static let pattern: NSRegularExpression? = {
        let phrases = lookup.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
        let alternatives = phrases.map { phrase in
            phrase.split(separator: " ")
                .map { NSRegularExpression.escapedPattern(for: String($0)) }
                .joined(separator: #"[\s\-]+"#)
        }
        let body = #"(?<![\p{L}'])(?:"# + alternatives.joined(separator: "|") + #")(?![\p{L}])"#
        return try? NSRegularExpression(pattern: body, options: [.caseInsensitive])
    }()

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [String: String] = [:]

    /// The text with every English ingredient name swapped for its Indian name. A capital
    /// first letter stays capital ("Almonds, soaked" → "Badam, soaked").
    static func apply(_ text: String) -> String {
        guard !text.isEmpty, let pattern else { return text }
        cacheLock.lock()
        if let hit = cache[text] { cacheLock.unlock(); return hit }
        cacheLock.unlock()

        let ns = text as NSString
        var result = ""
        var last = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let found = ns.substring(with: match.range)
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            result += replacement(for: found)
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        result = IngredientListFormat.tidyText(withoutEchoedName(result))

        cacheLock.lock()
        if cache.count > 2000 { cache.removeAll() }
        cache[text] = result
        cacheLock.unlock()
        return result
    }

    /// Recipes often give the Indian name in brackets: "gram flour (besan)". Once the English is
    /// swapped that reads "besan (besan)", so the bracket goes. A bracket that says something
    /// else ("besan (chickpea flour)") stays.
    private static let echoedName = try? NSRegularExpression(
        pattern: #"\b(\p{L}[\p{L} ]*?)\s*\(\s*\1\s*\)"#, options: [.caseInsensitive])

    private static func withoutEchoedName(_ text: String) -> String {
        guard text.contains("("), let echoedName else { return text }
        return echoedName.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1")
    }

    private static func replacement(for found: String) -> String {
        guard let indian = lookup[normalize(found)], !indian.isEmpty else { return found }
        guard let first = found.first, first.isUppercase else { return indian }
        return indian.prefix(1).uppercased() + indian.dropFirst()
    }

    // MARK: - Search

    /// Query word → English names, so "badam" finds almonds and "gobi" finds cauliflower and
    /// cabbage. Only distinctive words: "lal" or "powder" alone would match half the list.
    private static let searchIndex: [String: [String]] = {
        let vague: Set<String> = ["ka", "ki", "ke", "powder", "lal", "hari", "sabut", "kala", "badi",
            "sukha", "sukhi", "kaccha", "paste", "bhuna", "patta", "tel", "chhote", "barik", "dana",
            "peeli", "kasa", "hua", "pani", "doodh", "ras", "phool", "jal", "atta", "dal", "mirch",
            "kashmiri", "shahi", "chawal", "sama"]
        var out: [String: [String]] = [:]
        for (english, indian) in table where !indian.isEmpty {
            let words = indian.split(separator: " ").map(String.init)
            let keys = words.count == 1 ? words : words.filter { !vague.contains($0) }
            for key in keys where !(out[key]?.contains(english) ?? false) {
                out[key, default: []].append(english)
            }
            // The whole name too, for "patta gobi" or "toor dal" typed as one phrase.
            if words.count > 1 { out[indian, default: []].append(english) }
        }
        return out
    }()

    /// English names for a word typed in search ("badam" → ["almond"]). Empty if none.
    static func englishNames(for query: String) -> [String] {
        searchIndex[query.lowercased()] ?? []
    }

    // MARK: - Helpers

    private static func normalize(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// The phrase plus its plural spellings: almonds, tomatoes, chillies, bay leaves, berries.
    private static func forms(of english: String) -> [String] {
        let base = normalize(english)
        var words = base.split(separator: " ").map(String.init)
        guard let last = words.popLast() else { return [base] }
        var lasts = [last, last + "s", last + "es"]
        if last.hasSuffix("f") { lasts.append(String(last.dropLast()) + "ves") }
        if last.hasSuffix("y") { lasts.append(String(last.dropLast()) + "ies") }
        let head = words.isEmpty ? "" : words.joined(separator: " ") + " "
        return lasts.map { head + $0 }
    }
}
