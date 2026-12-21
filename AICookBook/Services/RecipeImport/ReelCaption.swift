//
//  ReelCaption.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  What a reel's own words are worth. A music-only reel captioned "Caramelised onion toast #cooking"
//  was saved as a recipe called "Video by hemas_cookery" whose steps were that title, the caption and
//  the hashtags (2026-12-21). Pure, tested.
//

import Foundation

enum ReelCaption {
    /// The site's title, unless it only says who posted it ("Video by hemas_cookery", "Cooking Reel").
    static func dishTitle(_ siteTitle: String?) -> String? {
        guard let title = siteTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
        let filler = #"^(?:(?:video|reel|post|photo|short)s? by\b.*|cooking reel|instagram|tiktok|youtube|(?:tiktok )?video #?\d*|.* on (?:instagram|tiktok))$"#
        return title.range(of: filler, options: [.regularExpression, .caseInsensitive]) == nil ? title : nil
    }

    static func withoutHashtags(_ text: String) -> String {
        text.replacingOccurrences(of: #"#[\p{L}\p{M}\p{N}_]+"#, with: "", options: .regularExpression)
    }

    /// The same words, whatever the emoji, case and punctuation: a dish name is not a step.
    static func sameWords(_ a: String, _ b: String) -> Bool {
        func words(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        return !words(a).isEmpty && words(a) == words(b)
    }

    /// Something to cook from: steps, or at least a list of foods.
    static func isEnough(_ recipe: Recipe) -> Bool {
        !recipe.directions.isEmpty || recipe.ingredients.flatMap(\.items).count >= 3
    }
}
