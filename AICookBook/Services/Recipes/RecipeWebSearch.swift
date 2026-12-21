//
//  RecipeWebSearch.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  A dish we don't have: what to look up on Google for it. The person picks the page; the in-app
//  browser (WebImportScreen) reads the recipe from it. Pure, tested.
//

import Foundation

enum RecipeWebSearch {
    static let home = URL(string: "https://www.google.com/") ?? URL(fileURLWithPath: "/")

    /// The dish as typed, tidied ("  jalebi " -> "jalebi"). Nil when there is nothing to look up.
    static func dish(_ query: String) -> String? {
        let words = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard words.count >= 2 else { return nil }
        return String(words.prefix(80))
    }

    /// "jalebi" -> "jalebi recipe", so Google leads with recipes. Left alone when it already says so.
    static func terms(_ query: String) -> String? {
        guard let dish = dish(query) else { return nil }
        let low = dish.lowercased()
        let saysRecipe = ["recipe", "how to make", "रेसिपी", "विधि"].contains { low.contains($0) }
        return saysRecipe ? dish : dish + " recipe"
    }

    /// Google's results for the dish; its front page when there is nothing to look up.
    static func url(for query: String?) -> URL {
        guard let query, let terms = terms(query) else { return home }
        var parts = URLComponents(url: home.appending(path: "search"), resolvingAgainstBaseURL: false)
        // udm=14 is Google's "Web" results: websites only. The normal page puts an AI answer and
        // rows of videos first, and none of those can be saved.
        parts?.queryItems = [URLQueryItem(name: "q", value: terms), URLQueryItem(name: "udm", value: "14")]
        // "+" is a space to Google, and URLComponents leaves a typed one as it is.
        let encoded = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = encoded
        return parts?.url ?? home
    }
}
