//
//  OnScreenText.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Text read off a reel's frames, tidied before the recipe is written. Many reels caption each
//  ingredient as "ONION - 1, finely chopped" (name in capitals, then the amount); written as is
//  the recipe said "2 cups, crumbled PANEER" (25 Dec 2026). Such lines become ordinary recipe
//  lines: "1 onion, finely chopped", "2 cups paneer, crumbled", "salt, to taste".
//

import Foundation

enum OnScreenText {
    static func normalized(_ text: String) -> String {
        text.components(separatedBy: .newlines).map(line).joined(separator: "\n")
    }

    /// One caption line. Lines that aren't "NAME - amount" stay as they were.
    static func line(_ raw: String) -> String {
        // Only a spaced dash splits: "GINGER-GARLIC PASTE - 1 tsp" keeps its hyphen.
        guard let split = raw.range(of: #"\s+[-–—]\s+"#, options: .regularExpression) else { return raw }
        let name = String(raw[..<split.lowerBound]).trimmingCharacters(in: .whitespaces)
        let rest = String(raw[split.upperBound...]).trimmingCharacters(in: .whitespaces)
        let letters = name.filter(\.isLetter)
        // Only a capitalised name caption: "OIL", "PANEER (cottage cheese)", "KASURI METHI".
        guard letters.count >= 2, name.prefix(while: { $0 != "(" }).filter(\.isLetter).allSatisfy(\.isUppercase),
              !rest.isEmpty else { return raw }
        // "PANEER (cottage cheese)" -> "paneer": the bracket is an English gloss, not the food.
        let food = name.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
            .lowercased().trimmingCharacters(in: .whitespaces)
        let pieces = rest.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let amount = pieces.first ?? ""
        let note = pieces.count > 1 ? ", " + pieces[1] : ""
        // "1", "2 cups", "1/2 tsp", "½ cup": the amount goes first, then the food.
        if let first = amount.first, first.isNumber || "½¼¾⅓⅔".contains(first) {
            return "\(amount) \(food)\(note)"
        }
        // "to taste", "few", "low flame": the food, then what was said.
        return "\(food), \(rest)"
    }
}
