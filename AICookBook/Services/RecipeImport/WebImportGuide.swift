//
//  WebImportGuide.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  The line at the top of the in-app browser that says what to do next. People tapped videos on
//  Google's results and got stuck: only a website with the written recipe can be saved.
//  Pure, tested.
//

import Foundation

enum WebImportGuide: Equatable {
    case search          // Google's front page: nothing looked up yet
    case pickWebsite     // Google's results
    case thatWasVideo    // tapped a video; we stayed on the results
    case robotCheck      // Google's "I'm not a robot" page
    case opening         // a page was tapped and hasn't arrived yet
    case unreachable     // no internet, or the site didn't answer
    case looking         // the page is on screen and being read
    case noRecipe        // read, and it has no recipe we can save
    case found

    static func step(url: URL?, hasRecipe: Bool, pageRead: Bool, tappedVideo: Bool,
                     opening: Bool = false, failed: Bool = false) -> WebImportGuide {
        if failed { return .unreachable }
        guard !opening, let url else { return .opening }
        if WebRecipeParser.isSearchHost(url) {
            if url.path.hasPrefix("/sorry") { return .robotCheck }
            if tappedVideo { return .thatWasVideo }
            return url.path.hasPrefix("/search") ? .pickWebsite : .search
        }
        if tappedVideo { return .thatWasVideo }
        if hasRecipe { return .found }
        return pageRead ? .noRecipe : .looking
    }

    /// Video and social sites: there is no written recipe to read, and tapping one could also
    /// throw the person out into that app.
    static func isVideoSite(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return ["youtube.com", "youtu.be", "instagram.com", "tiktok.com", "facebook.com", "fb.watch",
                "vimeo.com", "dailymotion.com"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    var title: String {
        switch self {
        case .search: "Search for a dish"
        case .pickWebsite: "Tap a recipe website"
        case .thatWasVideo: "That's a video"
        case .robotCheck: "Google wants to check you're a person"
        case .opening: "Opening the page…"
        case .unreachable: "Couldn't open the page"
        case .looking: "Looking for the recipe…"
        case .noRecipe: "No recipe on this page"
        case .found: "Recipe found!"
        }
    }

    var detail: String? {
        switch self {
        case .search: "Then tap a website to save its recipe."
        case .pickWebsite: "We'll read the recipe from it. Videos can't be saved."
        case .thatWasVideo: "Pick a website with the written recipe instead."
        case .robotCheck: "Tick the box to go on."
        // Always two lines, so the page under the guide doesn't jump when it changes.
        case .opening: "Just a moment."
        case .looking: "Reading the page for you."
        case .unreachable: "Check your internet, then tap reload."
        case .noRecipe: "Go back and try another website."
        case .found: "Tap the button below to keep it."
        }
    }

    var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .pickWebsite: "hand.tap"
        case .thatWasVideo: "play.slash"
        case .robotCheck: "checkmark.square"
        case .opening: "safari"
        case .unreachable: "wifi.exclamationmark"
        case .looking: "doc.text.magnifyingglass"
        case .noRecipe: "arrow.uturn.backward"
        case .found: "checkmark.circle.fill"
        }
    }
}
