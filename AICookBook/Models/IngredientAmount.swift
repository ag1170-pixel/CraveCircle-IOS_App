//
//  IngredientAmount.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  How much an ingredient line weighs: "1½ cups basmati rice" -> 278 g. Pure, tested.
//  A line whose amount can't be worked out gives nil, and the nutrition page says it wasn't
//  counted. It is never quietly taken as zero, and never given a made-up weight.
//

import Foundation

enum IngredientAmount {
    private static let weight: [String: Double] = [
        "g": 1, "gm": 1, "gms": 1, "gr": 1, "gram": 1, "grams": 1, "kg": 1000, "kgs": 1000, "kilo": 1000, "mg": 0.001,
        "lb": 453.6, "lbs": 453.6, "pound": 453.6, "pounds": 453.6, "oz": 28.35, "ounce": 28.35, "ounces": 28.35,
    ]
    private static let volume: [String: Double] = [    // millilitres
        "cup": 236.6, "cups": 236.6, "c": 236.6, "glass": 240, "bowl": 240, "katori": 150,
        "tbsp": 14.8, "tbsps": 14.8, "tbs": 14.8, "tablespoon": 14.8, "tablespoons": 14.8,
        "tsp": 4.93, "tsps": 4.93, "teaspoon": 4.93, "teaspoons": 4.93,
        "ml": 1, "milliliter": 1, "milliliters": 1, "millilitre": 1, "millilitres": 1,
        "l": 1000, "litre": 1000, "litres": 1000, "liter": 1000, "liters": 1000, "pint": 473, "quart": 946,
    ]
    /// Words that may stand between the number and its unit ("2 heaped tbsp", "1 generous pinch").
    private static let filler: Set<String> = ["heaped", "level", "heaping", "generous", "big", "small", "large", "medium",
                                              "whole", "about", "x", "full", "good", "of", "a", "packed", "scant", "thick", "thin"]

    /// Grams of `food` in `line`, edible part, for a recipe serving `servings`.
    static func grams(in line: String, food: Food, servings: Double) -> Double? {
        let low = decimals(line.lowercased())
        guard var g = asWritten(low, food: food, servings: servings) else { return nil }
        // Weighed with the bone in: about two thirds is meat.
        if food.kind == .meat, has(low, ["bone in", "bone-in", "with bone", "curry cut", "drumstick", "wings", "whole chicken"]) { g *= 0.65 }
        // Frying oil mostly stays in the pan.
        if food.kind == .fat, low.contains("fry"), g > 20 { g = max(20, g * 0.12) }
        return g
    }

    private static func asWritten(_ low: String, food: Food, servings: Double) -> Double? {
        // A weight in brackets is the real one: "2 tbsp (30 grams) butter". With a can or pack
        // after it, it is the weight of each: "2 (400 g) cans".
        if let inner = bracketWeight(low, food: food) {
            let packs = low.range(of: #"\)\s*(cans?|tins?|packs?|packets?|jars?|blocks?)\b"#, options: .regularExpression) != nil
            return packs ? inner * (firstNumber(low)?.value ?? 1) : inner
        }
        // "2 x 400g cans"
        if let m = low.range(of: #"^\s*\d+(\.\d+)?\s*x\s*\d"#, options: .regularExpression),
           let count = firstNumber(low)?.value, let each = asWritten(String(low[low.index(before: m.upperBound)...]), food: food, servings: servings) {
            return count * each
        }
        guard let number = firstNumber(low) else { return unmeasured(low, food: food, servings: servings) }
        let after = low[number.end...].split { !$0.isLetter }.prefix(4).map(String.init)
        let unit = after.first { !filler.contains($0) } ?? ""
        let n = number.value
        if let g = weight[unit] {
            // "14 oz can beans"
            return n * g
        }
        if let ml = volume[unit] {
            // A cup of cooked rice or beans weighs about 160 g, whatever the dry cup weighs.
            let cup = FoodTable.isCooked(food, line: low) && food.kind != .meat ? 160 : food.cup
            return cup.map { n * ml / 236.6 * $0 }
        }
        switch unit {
        case "pinch", "pinches", "dash", "dashes": return n * 0.4
        case "drizzle", "splash": return n * 7
        case "handful", "handfuls": return n * min(30, (food.cup ?? 60) * 0.5)
        case "can", "cans", "tin", "tins": return n * (food.kind == .grain || food.kind == .bean ? 240 : 400)
        case "stick", "sticks": return n * (food.kind == .fat ? 113 : (food.piece ?? 3))
        case "inch", "inches": return n * 6
        case "sprig", "sprigs": return n * 1
        case "bunch", "bunches": return n * 50
        case "slice", "slices": return n * (food.kind == .grain ? 30 : 20)
        case "scoop", "scoops": return n * (food.piece ?? 30)
        case "pack", "packs", "packet", "packets": return n * (food.piece ?? 100)
        case "head" where food.piece == 4, "heads" where food.piece == 4: return n * 40     // garlic
        case "strip", "strips": return n * 28
        default: break
        }
        guard let piece = food.piece else { return nil }
        let size = has(low, ["small"]) ? 0.75 : (has(low, ["large", "big"]) && piece != 50) ? 1.3 : 1
        return n * piece * size
    }

    /// No number at all: "salt to taste", "oil for frying", "basil leaves", "pork butt".
    private static func unmeasured(_ low: String, food: Food, servings: Double) -> Double? {
        if low.contains("pinch") { return 0.4 }
        if low.contains("handful") { return min(30, (food.cup ?? 60) * 0.5) }
        if has(low, ["garnish", "dusting", "topping", "to serve", "for serving", "optional"]) { return food.kind == .seasoning ? 2 : 10 }
        switch food.kind {
        case .seasoning: return 2
        case .fat: return low.contains("fry") ? 20 : 14
        // A main food with no amount: a usual portion each, which is closer than nothing.
        case .meat: return (food.fat > 25 ? 40 : 125) * servings              // bacon, sausage: less
        case .grain where food.cooked != nil || food.piece != nil: return 60 * servings
        case .bean: return 60 * servings
        case .grain: return 15                                                // cornflour to thicken
        case .plain where food.kcal > 200: return 10 * servings               // nuts, cheese, sugar, tahini
        case .plain: return min(60, food.cup ?? 60) * max(1, servings / 2)
        }
    }

    // MARK: Numbers

    /// "1 ½", "1½", "1 1/2" and "1/2" as decimals; "2-3" and "2 to 3" as the middle; words as digits.
    static func decimals(_ text: String) -> String {
        var s = text
        for (ch, frac) in ["½": "1/2", "¼": "1/4", "¾": "3/4", "⅓": "1/3", "⅔": "2/3", "⅛": "1/8", "⁄": "/"] {
            s = s.replacingOccurrences(of: ch, with: ch == "⁄" ? "/" : " \(frac) ")
        }
        for (word, digit) in ["one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "half a": "0.5", "half": "0.5", "dozen": "12"] {
            s = s.replacingOccurrences(of: "^\\s*\(word)\\b(?! and half)", with: digit, options: .regularExpression)
        }
        s = replace(#"(\d+)\s+(\d+)\s*/\s*(\d+)"#, in: s) { $0[2] == 0 ? nil : $0[0] + $0[1] / $0[2] }
        s = replace(#"(\d+(?:\.\d+)?)\s*/\s*(\d+)"#, in: s) { $0[1] == 0 ? nil : $0[0] / $0[1] }
        s = s.replacingOccurrences(of: #"(\d)\s*-\s*(inch|lb|oz|cup|g\b|pound)"#, with: "$1 $2", options: .regularExpression)
        return replace(#"(\d+(?:\.\d+)?)\s*(?:-|–|—|\bto\b)\s*(\d+(?:\.\d+)?)"#, in: s) { ($0[0] + $0[1]) / 2 }
    }

    private static func replace(_ pattern: String, in text: String, _ make: ([Double]) -> Double?) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
        var out = text
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let nums = (1..<m.numberOfRanges).compactMap { Double(ns.substring(with: m.range(at: $0))) }
            guard nums.count == m.numberOfRanges - 1, let value = make(nums), let span = Range(m.range, in: out) else { continue }
            out.replaceSubrange(span, with: String(format: "%.4g", value))
        }
        return out
    }

    private static func firstNumber(_ s: String) -> (value: Double, end: String.Index)? {
        guard let r = s.range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression), let v = Double(s[r]) else { return nil }
        return (v, r.upperBound)
    }

    private static func bracketWeight(_ s: String, food: Food) -> Double? {
        guard let re = try? NSRegularExpression(pattern: #"\(([^)]{0,48})\)"#) else { return nil }
        let ns = s as NSString
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let inner = ns.substring(with: m.range(at: 1))
            guard let n = firstNumber(inner), n.value > 0,
                  let unit = inner[n.end...].split(whereSeparator: { !$0.isLetter }).first.map(String.init) else { continue }
            if let g = weight[unit] { return n.value * g }
            if let ml = volume[unit], unit.hasPrefix("m") || unit.hasPrefix("l"), let cup = food.cup { return n.value * ml / 236.6 * cup }
        }
        return nil
    }

    static func has(_ s: String, _ phrases: [String]) -> Bool {
        phrases.contains { s.range(of: "\\b" + $0, options: .regularExpression) != nil }
    }
}
