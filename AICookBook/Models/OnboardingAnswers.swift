//
//  OnboardingAnswers.swift
//  CraveCircle (AICookBook)
//
//  Everything the onboarding asks, in one value. Every answer is used:
//  - eating style and allergens are rules (those dishes are never shown),
//  - cuisines and goals set the feed order (RecommendationEngine.answerOrdered),
//  - recipe habits pick the how-to on the last screen,
//  - language and Indian names set how recipes read.
//  Saved with the date answered; Profile › Your cooking preferences edits the same value.
//

import Foundation

enum EatingStyle: String, Codable, CaseIterable, Identifiable {
    case vegetarian, eggetarian, nonVegetarian, vegan
    var id: String { rawValue }

    var title: String {
        switch self {
        case .vegetarian: "Vegetarian"
        case .eggetarian: "Eggetarian"
        case .nonVegetarian: "Non-vegetarian"
        case .vegan: "Vegan"
        }
    }

    var detail: String {
        switch self {
        case .vegetarian: "No meat, fish or egg"
        case .eggetarian: "Vegetarian, plus eggs"
        case .nonVegetarian: "Everything"
        case .vegan: "No dairy, ghee or anything animal"
        }
    }

    /// Dot colour on the choice (the Indian veg / non-veg mark).
    var dotHex: String {
        switch self {
        case .vegetarian: "2E8B57"
        case .eggetarian: "E0A02E"
        case .nonVegetarian: "C7362A"
        case .vegan: "7FB77E"
        }
    }

    /// The diet rule it turns on in the health profile. Non-vegetarian has none.
    var diet: DietStyle? {
        switch self {
        case .vegetarian: .vegetarian
        case .eggetarian: .eggetarian
        case .nonVegetarian: nil
        case .vegan: .vegan
        }
    }

    /// What the last screen calls it on a dish ("Vegetarian").
    var chip: String? { self == .nonVegetarian ? nil : title }

    init?(diets: Set<DietStyle>) {
        if diets.contains(.vegan) { self = .vegan }
        else if diets.contains(.vegetarian) { self = .vegetarian }
        else if diets.contains(.eggetarian) { self = .eggetarian }
        else { return nil }
    }
}

/// Raw values keep the ids older installs saved (improve, tryNew, healthier, organize, protein).
enum CookingGoal: String, Codable, CaseIterable, Identifiable {
    case quick, protein, healthier, improve, tryNew, organize
    var id: String { rawValue }

    var title: String {
        switch self {
        case .quick: "Quick weeknight dinners"
        case .protein: "More protein"
        case .healthier: "Eat lighter"
        case .improve: "Learn to cook"
        case .tryNew: "Try new cuisines"
        case .organize: "Keep my recipes in one place"
        }
    }

    /// What picking it changes, said on the choice itself.
    var effect: String {
        switch self {
        case .quick: "30-minute dishes come first"
        case .protein: "20 g+ protein dishes first"
        case .healthier: "Dishes under 500 kcal come first"
        case .improve: "Simpler recipes, steps read out loud"
        case .tryNew: "One new cuisine in every few picks"
        case .organize: "We help you save your first reel"
        }
    }

    var symbol: String {
        switch self {
        case .quick: "timer"
        case .protein: "dumbbell"
        case .healthier: "leaf"
        case .improve: "book"
        case .tryNew: "globe"
        case .organize: "bookmark"
        }
    }
}

/// Raw values keep the ids older installs saved (social, websites, printed).
enum RecipeHabit: String, Codable, CaseIterable, Identifiable {
    case social, websites, printed, memory
    var id: String { rawValue }

    var title: String {
        switch self {
        case .social: "Reels and videos"
        case .websites: "Websites, blogs and WhatsApp links"
        case .printed: "Family recipes and cookbooks"
        case .memory: "I cook from memory"
        }
    }

    var detail: String {
        switch self {
        case .social: "Instagram, YouTube, TikTok, Pinterest"
        case .websites: "Links people send you or you find on Google"
        case .printed: "Handwritten notes, printed books, diary pages"
        case .memory: "Write your own recipes down as you go"
        }
    }

    var symbol: String {
        switch self {
        case .social: "play.rectangle"
        case .websites: "link"
        case .printed: "camera"
        case .memory: "pencil"
        }
    }

    /// The how-to the last screen shows for this habit: a title and three short steps.
    var howTo: (title: String, steps: [(symbol: String, text: String)]) {
        switch self {
        case .social:
            ("Save a reel in 2 taps", [("square.and.arrow.up", "On the reel, tap Share"),
                                       ("app.badge", "Pick CraveCircle"),
                                       ("checkmark", "The recipe is ready")])
        case .websites:
            ("Save any link", [("doc.on.doc", "Copy the recipe link"),
                               ("plus", "Tap + in CraveCircle"),
                               ("checkmark", "Paste it, the recipe is ready")])
        case .printed:
            ("Save a family recipe", [("plus", "Tap + in CraveCircle"),
                                      ("camera", "Take a photo of the page"),
                                      ("checkmark", "We type it out for you")])
        case .memory:
            ("Write your own", [("plus", "Tap + in CraveCircle"),
                                ("pencil", "Write from scratch"),
                                ("checkmark", "Cook it step by step")])
        }
    }

    /// The first habit picked, in this order, decides the how-to.
    static func primary(of habits: Set<RecipeHabit>) -> RecipeHabit {
        allCases.first { habits.contains($0) } ?? .social
    }
}

struct OnboardingAnswers: Codable, Equatable {
    var eating: EatingStyle?
    var allergens: Set<Allergen> = []
    var cuisines: Set<String> = []
    var goals: Set<CookingGoal> = []
    var habits: Set<RecipeHabit> = []
    var language: String = LanguagePrefs.default.rawValue
    var indianNames = false
    /// When the answers were last given or changed.
    var answeredAt: Date?

    /// Saved under this key on the phone (the profile row keeps cuisines, goals and habits too).
    static let storageKey = "onboarding_answers_v2"

    static func load() -> OnboardingAnswers? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(OnboardingAnswers.self, from: data)
    }

    /// Answers given before signing in are sent to the account only when its profile has none:
    /// answers already on the server (from another phone) are never overwritten.
    func shouldUpload(profileCuisines: [String], profileGoals: [String], profileSources: [String]) -> Bool {
        let profileEmpty = profileCuisines.isEmpty && profileGoals.isEmpty && profileSources.isEmpty
        let hasAnswers = !cuisines.isEmpty || !goals.isEmpty || !habits.isEmpty
        return profileEmpty && hasAnswers
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}
