//
//  DishFoods.swift
//  AICookBook
//
//  A reel can skip the very thing the dish is made of: "Rajma Chawal" whose ingredients are
//  only the masala (no rajma, no rice). The dish name says it, so the grocery list adds it.
//  Only foods a dish can't be made without, named plainly in the title.
//

import Foundation

enum DishFoods {
    private struct Rule {
        let title: [String]      // words or phrases in the dish name
        let add: String          // the grocery line to add
        let present: [String]    // any of these in the ingredients means it's already there
        var unless: [String] = []  // a title word that means a different food ("dal makhani")
    }

    private static let rules: [Rule] = [
        Rule(title: ["rajma"], add: "rajma", present: ["rajma", "kidney bean"]),
        Rule(title: ["chawal", "rice", "pulao", "pulav", "biryani", "biriyani", "khichdi", "khichri"],
             add: "rice", present: ["rice", "chawal", "basmati"]),
        Rule(title: ["chole", "chhole", "chickpea", "chana masala"], add: "kabuli chana",
             present: ["chana", "chole", "chhole", "chickpea", "garbanzo"]),
        Rule(title: ["dal makhani", "makhani dal"], add: "whole urad dal", present: ["urad", "dal", "daal"]),
        Rule(title: ["dal", "daal", "dhal", "sambar", "sambhar"], add: "toor dal",
             present: ["dal", "daal", "dhal", "lentil"], unless: ["makhani"]),
        Rule(title: ["paneer"], add: "paneer", present: ["paneer", "cottage cheese"]),
        Rule(title: ["aloo"], add: "potato", present: ["potato", "aloo"]),
        Rule(title: ["gobi", "gobhi"], add: "cauliflower", present: ["cauliflower", "gobi", "gobhi"]),
        Rule(title: ["palak"], add: "spinach", present: ["spinach", "palak"]),
        Rule(title: ["matar", "mutter"], add: "green peas", present: ["pea", "matar", "mutter"]),
        Rule(title: ["bhindi"], add: "lady finger", present: ["okra", "bhindi", "lady finger", "ladies finger"]),
        Rule(title: ["baingan"], add: "brinjal", present: ["brinjal", "baingan", "eggplant", "aubergine"]),
        Rule(title: ["egg", "eggs", "anda", "omelette", "omelet"], add: "eggs", present: ["egg", "anda"]),
        Rule(title: ["chicken"], add: "chicken", present: ["chicken"]),
        Rule(title: ["mutton"], add: "mutton", present: ["mutton", "lamb", "goat"]),
        Rule(title: ["fish", "machli", "machhli"], add: "fish", present: ["fish", "machli", "machhli",
             "salmon", "tuna", "basa", "rohu", "pomfret", "surmai", "seer"]),
        Rule(title: ["prawn", "prawns", "shrimp", "jhinga"], add: "prawns", present: ["prawn", "shrimp", "jhinga"]),
        Rule(title: ["mushroom", "mushrooms"], add: "mushroom", present: ["mushroom"]),
        Rule(title: ["pasta", "spaghetti", "penne", "macaroni", "fusilli"], add: "pasta",
             present: ["pasta", "spaghetti", "penne", "macaroni", "fusilli", "linguine"]),
        Rule(title: ["noodles", "noodle", "chowmein", "chow mein", "hakka"], add: "noodles", present: ["noodle"]),
        Rule(title: ["poha"], add: "poha", present: ["poha", "flattened rice"]),
        Rule(title: ["upma"], add: "rava", present: ["rava", "sooji", "suji", "semolina"]),
        Rule(title: ["paratha", "roti", "chapati", "phulka"], add: "atta", present: ["atta", "flour", "wheat"]),
        Rule(title: ["pav", "pao"], add: "pav", present: ["pav", "pao", "bun", "bread"]),
        Rule(title: ["kadhi"], add: "curd", present: ["curd", "yogurt", "yoghurt", "dahi"]),
    ]

    /// Phrases where a title word is not the food: "rice paper rolls", "egg-free cake".
    private static let notTheFood = ["rice paper", "rice flour", "rice noodle", "egg free", "eggless",
                                     "without egg", "no egg", "fish sauce", "chicken stock", "chicken broth"]

    /// Foods the dish name promises that its ingredient lines leave out, as grocery lines.
    static func missing(title: String, ingredients: [String]) -> [String] {
        let name = " " + words(title) + " "
        var cleaned = name
        for phrase in notTheFood { cleaned = cleaned.replacingOccurrences(of: " \(phrase) ", with: " ") }
        let have = " " + ingredients.map(words).joined(separator: " | ") + " "
        var out: [String] = []
        for rule in rules where rule.title.contains(where: { cleaned.contains(" \($0) ") })
            && !rule.unless.contains(where: { cleaned.contains(" \($0) ") }) {
            let found = rule.present.contains { have.contains(" \($0)") }   // "egg" finds "eggs"
            if !found, !out.contains(rule.add) { out.append(rule.add) }
        }
        return out
    }

    /// Lowercased words joined by single spaces ("Rajma-Chawal!" -> "rajma chawal").
    private static func words(_ text: String) -> String {
        text.lowercased().split { !$0.isLetter }.joined(separator: " ")
    }
}
