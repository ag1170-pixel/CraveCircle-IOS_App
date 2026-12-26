//
//  LogicTests.swift
//  AICookBookTests
//
//  Unit tests for the pure, on-device logic: ingredient scaling, search/filtering,
//  grocery aisle sorting + dedupe, and the recommendation engine. No UI, no network.
//

import AVFoundation
import UIKit
import WebKit
import XCTest
@testable import AICookBook

// MARK: - Helpers

private func makeRecipe(
    id: String = UUID().uuidString,
    title: String,
    ingredients: [String],
    prep: String? = nil,
    cook: String? = nil,
    proteinG: Double? = nil
) -> Recipe {
    Recipe(
        id: id,
        ownerId: "tester",
        title: title,
        description: nil,
        prepTime: prep,
        cookTime: cook,
        servings: 2,
        ingredients: [IngredientGroup(groupName: nil, items: ingredients)],
        directions: [],
        thumbnailUrl: nil,
        ownerUsername: "@tester",
        sourceLanguage: nil,
        nutrition: proteinG.map { RecipeNutrition(calories: 400, carbsG: 30, proteinG: $0, fatG: 15) },
        sourceUrl: nil
    )
}

// MARK: - IngredientScaler

final class IngredientScalerTests: XCTestCase {
    func testDoublingWholeNumber() {
        XCTAssertTrue(IngredientScaler.scale(text: "2 eggs", from: 2, to: 4).contains("4"))
    }

    func testSameServingsUnchanged() {
        XCTAssertEqual(IngredientScaler.scale(text: "1 cup flour", from: 2, to: 2), "1 cup flour")
    }

    func testScalesAttachedUnit() {
        // 240ml doubled → 480ml
        XCTAssertTrue(IngredientScaler.scale(text: "240ml milk", from: 2, to: 4).contains("480"))
    }

    func testWholeThingsStayWhole() {
        // You can't buy 6 1/4 tomatoes.
        XCTAssertEqual(IngredientScaler.scale(text: "5", from: 4, to: 5), "6")
        XCTAssertEqual(IngredientScaler.scale(text: "18 whole cashews", from: 4, to: 5), "23 whole cashews")
        XCTAssertEqual(IngredientScaler.scale(text: "1 onion", from: 4, to: 1), "1 onion")
    }

    func testMeasuredAmountsKeepFractions() {
        XCTAssertEqual(IngredientScaler.scale(text: "1 tbsp oil", from: 4, to: 5), "1 1/4 tbsp oil")
        XCTAssertEqual(IngredientScaler.scale(text: "2 cups", from: 4, to: 5), "2 1/2 cups")
    }

    func testSizeIsNotAnAmount() {
        XCTAssertEqual(IngredientScaler.scale(text: "1-inch piece ginger", from: 4, to: 5), "1-inch piece ginger")
        XCTAssertEqual(IngredientScaler.scale(text: "2 inch cinnamon", from: 2, to: 6), "2 inch cinnamon")
    }

    func testGroceryLineScalesTheAmountSide() {
        XCTAssertEqual(IngredientListFormat.scaledLine("Ripe plum tomatoes — 5", from: 4, to: 5),
                       "Ripe plum tomatoes — 6")
    }
}

// MARK: - Direction output hygiene

final class DirectionOutputHygieneTests: XCTestCase {
    func testDirectionDisplayRemovesEmptyOCRDelimiters() {
        let lines = DirectionStepParser.shortLines("Combine eggs () cocoa powder [ ] and sugar.")
        XCTAssertEqual(lines, ["Combine eggs cocoa powder and sugar"])
    }

    func testDirectionDisplayPreservesMeaningfulNotes() {
        let lines = DirectionStepParser.shortLines("Stir in the vanilla (optional) until combined.")
        XCTAssertEqual(lines, ["Stir in the vanilla (optional) until combined"])
    }
}

// MARK: - RecipeSearch

final class RecipeSearchTests: XCTestCase {
    func testDietClassification() {
        XCTAssertEqual(RecipeSearch.dietClass(makeRecipe(title: "Chicken Curry", ingredients: ["500g chicken", "1 onion"])), .nonVeg)
        XCTAssertEqual(RecipeSearch.dietClass(makeRecipe(title: "Paneer Butter Masala", ingredients: ["paneer", "butter", "tomato"])), .veg)
        XCTAssertEqual(RecipeSearch.dietClass(makeRecipe(title: "Aloo Sabzi", ingredients: ["potato", "oil", "salt", "cumin"])), .vegan)
    }

    func testTotalMinutes() {
        XCTAssertEqual(RecipeSearch.totalMinutes(makeRecipe(title: "x", ingredients: ["a"], prep: "15 min", cook: "20 min")), 20)
        XCTAssertEqual(RecipeSearch.totalMinutes(makeRecipe(title: "x", ingredients: ["a"], prep: "1 hr", cook: "10 min")), 10)
    }

    func testIngredientQueryMatch() {
        let recipes = [
            makeRecipe(title: "Green Pasta", ingredients: ["pasta", "spinach", "garlic"]),
            makeRecipe(title: "Paneer Wrap", ingredients: ["paneer", "tortilla"])
        ]
        let hits = RecipeSearch.apply(recipes, query: "paneer", filters: RecipeFilters())
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.title, "Paneer Wrap")
    }

    func testHighProtein() {
        XCTAssertTrue(RecipeSearch.isHighProtein(makeRecipe(title: "x", ingredients: ["rice"], proteinG: 25)))
        XCTAssertFalse(RecipeSearch.isHighProtein(makeRecipe(title: "Salad", ingredients: ["lettuce", "olive oil"], proteinG: 5)))
    }

    func testVegFilterExcludesMeat() {
        let recipes = [
            makeRecipe(title: "Chicken Bowl", ingredients: ["chicken"]),
            makeRecipe(title: "Veg Bowl", ingredients: ["chickpea", "spinach"])
        ]
        var f = RecipeFilters(); f.diet = .veg
        let out = RecipeSearch.apply(recipes, query: "", filters: f)
        XCTAssertEqual(out.map(\.title), ["Veg Bowl"])
    }
}

// MARK: - GrocerySort

final class GrocerySortTests: XCTestCase {
    func testAisleClassification() {
        XCTAssertEqual(GrocerySort.aisle(for: "2 chicken breasts"), .meatFish)
        XCTAssertEqual(GrocerySort.aisle(for: "1 onion"), .produce)
        XCTAssertEqual(GrocerySort.aisle(for: "100g butter"), .dairy)
        XCTAssertEqual(GrocerySort.aisle(for: "2 cups flour"), .pantry)
        XCTAssertEqual(GrocerySort.aisle(for: "1 tsp turmeric"), .spices)
    }

    func testCoreNameStripsQuantity() {
        XCTAssertEqual(GrocerySort.coreName("2 tbsp olive oil"), "olive oil")
        XCTAssertEqual(GrocerySort.coreName("1 cup flour"), "flour")
        XCTAssertEqual(GrocerySort.coreName("3 cloves garlic"), "garlic")
    }

    func testGroupingOrdersProduceFirst() {
        let items = [
            GroceryItem(id: "1", ingredientName: "2 cups flour", checked: false),
            GroceryItem(id: "2", ingredientName: "1 onion", checked: false)
        ]
        let grouped = GrocerySort.grouped(items)
        XCTAssertEqual(grouped.first?.aisle, .produce)
    }

    func testFinishingOneDishLeavesTheRest() {
        let wrap = GroceryItem(id: "1", ingredientName: "paneer", checked: true, recipeName: "Wrap")
        let salmon = GroceryItem(id: "2", ingredientName: "salmon", checked: false, recipeName: "Salmon")
        let milk = GroceryItem(id: "3", ingredientName: "milk", checked: false, recipeName: nil)
        let items = [wrap, salmon, milk]
        XCTAssertEqual(GrocerySort.removingFinished(items, dish: "Wrap").map(\.id), ["2", "3"])
        XCTAssertTrue(GrocerySort.removingFinished(items, dish: nil).isEmpty)
        XCTAssertEqual(GrocerySort.removingFinished(items, dish: GrocerySort.handAddedLabel).map(\.id), ["1", "2"])
    }

    /// The reel left out what the dish is made of: the dish name brings it back.
    func testPantryStaplesAreAskedAbout() {
        for core in ["salt", "mustard oil", "red chilli powder", "jeera", "ghee"] {
            XCTAssertTrue(PantryStaples.isStaple(core), core)
        }
        for core in ["paneer", "sugar snap peas", "unsalted butter", "boiled potato", "tomato"] {
            XCTAssertFalse(PantryStaples.isStaple(core), core)
        }
    }

    func testDishNameAddsItsMissingFood() {
        let masala = ["salt", "tomato", "garlic", "ginger", "ghee", "cumin", "onion"]
        XCTAssertEqual(DishFoods.missing(title: "Bhandare wale Rajma Chawal", ingredients: masala), ["rajma", "rice"])
        XCTAssertEqual(DishFoods.missing(title: "Rajma Chawal", ingredients: ["1 cup kidney beans", "2 cups basmati rice"]), [])
        XCTAssertEqual(DishFoods.missing(title: "Egg Fried Rice", ingredients: ["2 eggs", "soy sauce"]), ["rice"])
        XCTAssertEqual(DishFoods.missing(title: "Dal Makhani", ingredients: ["butter", "cream"]), ["whole urad dal"])
        XCTAssertEqual(DishFoods.missing(title: "Vietnamese Rice Paper Rolls", ingredients: ["carrot"]), [])
        XCTAssertEqual(DishFoods.missing(title: "Eggless Chocolate Cake", ingredients: ["flour"]), [])
        XCTAssertEqual(DishFoods.missing(title: "Chocolate Lava Cake", ingredients: ["flour"]), [])
    }

    func testRecipeWithoutAnyAmounts() {
        XCTAssertTrue(IngredientListFormat.givesNoAmounts(["rajma", "rice", "salt"]))
        XCTAssertFalse(IngredientListFormat.givesNoAmounts(["rajma", "1 cup rice"]))
        XCTAssertFalse(IngredientListFormat.givesNoAmounts([]))
    }

    /// A spice with no amount: the item carries servings over the dish's own, added across dishes.
    func testNoAmountCarriesServingsScale() {
        let rajma = GroceryItem(id: "1", ingredientName: "turmeric", checked: false, recipeName: "Rajma", servings: 11)
        let dal = GroceryItem(id: "2", ingredientName: "turmeric", checked: false, recipeName: "Dal", servings: 2)
        let salt = GroceryItem(id: "3", ingredientName: "1 tsp salt", checked: false, recipeName: "Rajma", servings: 11)
        let wanted = GrocerySort.cartItems([rajma, dal, salt], baseServings: ["Rajma": 4, "Dal": 2])
        XCTAssertEqual(wanted.first { $0.name == "turmeric" }?.scale ?? 0, 3.75, accuracy: 0.001)   // 11/4 + 2/2
        XCTAssertNil(wanted.first { $0.name == "salt" }?.scale)                                    // has its own amount
        XCTAssertNil(GrocerySort.cartItems([rajma]).first?.scale)                                  // dish unknown: no scale
    }

    /// A reel with no amounts ("tomato") still grows the cart: the item carries the people.
    func testNoAmountCarriesPeople() {
        let rajma = GroceryItem(id: "1", ingredientName: "tomato", checked: false, recipeName: "Rajma", servings: 6)
        let curry = GroceryItem(id: "2", ingredientName: "tomato", checked: false, recipeName: "Curry", servings: 2)
        let milk = GroceryItem(id: "3", ingredientName: "Milk", checked: false)
        let paneer = GroceryItem(id: "4", ingredientName: "400g paneer", checked: false, recipeName: "Curry", servings: 2)
        let wanted = GrocerySort.cartItems([rajma, curry, milk, paneer])
        let tomato = wanted.first { $0.name == "tomato" }
        XCTAssertEqual(tomato?.people, 8)
        XCTAssertNil(tomato?.need)
        XCTAssertNil(wanted.first { $0.name == "milk" }?.people)      // added by hand: one pack
        XCTAssertNil(wanted.first { $0.name == "paneer" }?.people)    // has its own amount
        XCTAssertEqual(wanted.first { $0.name == "paneer" }?.need, "400g")
    }
}

// MARK: - RecommendationEngine

final class RecommendationEngineTests: XCTestCase {
    func testCuisineReason() {
        let r = makeRecipe(title: "Paneer Tikka Masala", ingredients: ["paneer", "garam masala"])
        XCTAssertEqual(RecommendationEngine.cuisineReason(for: r, preferredCuisines: ["indian"]), "Because you love Indian")
        XCTAssertNil(RecommendationEngine.cuisineReason(for: r, preferredCuisines: ["italian"]))
    }

    func testColdStartRanksByCuisine() {
        let indian = makeRecipe(id: "in", title: "Chicken Tikka", ingredients: ["tikka", "masala"])
        let italian = makeRecipe(id: "it", title: "Carbonara", ingredients: ["pasta", "parmesan"])
        let out = RecommendationEngine.suggestions(
            from: [italian, indian],
            history: [],
            excluding: [],
            preferredCuisines: ["indian"],
            limit: 2
        )
        XCTAssertEqual(out.first?.id, "in")
    }

    func testReasonFromHistory() {
        let cooked = makeRecipe(id: "src", title: "Paneer Tikka", ingredients: ["paneer", "yogurt"])
        let candidate = makeRecipe(id: "cand", title: "Paneer Wrap", ingredients: ["paneer", "tortilla"])
        let history = [AppEnvironment.InteractionEvent(id: "e", recipeId: "src", eventType: "cook", durationSeconds: nil, timestamp: Date())]
        let reason = RecommendationEngine.reason(for: candidate, history: history, allRecipes: [cooked, candidate])
        XCTAssertEqual(reason, "Because you viewed Paneer Tikka")
    }

    func testNewUserGetsNoCookedReason() {
        let candidate = makeRecipe(id: "cand", title: "Paneer Wrap", ingredients: ["paneer", "tortilla"])
        XCTAssertNil(RecommendationEngine.reason(for: candidate, history: [], allRecipes: [candidate]))
    }

    func testSampleCatalogIsNeverOwnedById() {
        XCTAssertTrue(Recipe.isSampleCatalog("recipe-hot-honey-chicken"))
        XCTAssertFalse(Recipe.isSampleCatalog("draft-mine"))
    }
}

// MARK: - Recipe duration (cook time only; prep is not added)

final class RecipeTotalTimeTests: XCTestCase {
    func testMinutesParsing() {
        XCTAssertEqual(Recipe.minutes(from: "15 min"), 15)
        XCTAssertEqual(Recipe.minutes(from: "1 hr"), 60)
        XCTAssertEqual(Recipe.minutes(from: "2 hr 5 min"), 125)
        XCTAssertEqual(Recipe.minutes(from: "90 min"), 90)
        XCTAssertNil(Recipe.minutes(from: "quick"))
        XCTAssertNil(Recipe.minutes(from: nil))
    }

    func testFormatMinutes() {
        XCTAssertEqual(Recipe.formatMinutes(35), "35 min")
        XCTAssertEqual(Recipe.formatMinutes(60), "1 hr")
        XCTAssertEqual(Recipe.formatMinutes(95), "1 hr 35 min")
    }

    func testTotalIsCookTimeOnly() {
        XCTAssertEqual(makeRecipe(title: "x", ingredients: [], prep: "20 min", cook: "15 min").totalTimeText, "15 min")
        XCTAssertEqual(makeRecipe(title: "x", ingredients: [], prep: "10 min", cook: "1 hr 10 min").totalTimeText, "1 hr 10 min")
        XCTAssertNil(makeRecipe(title: "x", ingredients: [], prep: "10 min").totalTimeText)
        XCTAssertEqual(makeRecipe(title: "x", ingredients: [], cook: "a while").totalTimeText, "a while")
    }
}

// MARK: - Nutrition portioning (servings must not inflate per-serving kcal)

final class NutritionPortionTests: XCTestCase {
    func testPerServingIsConstantAcrossServings() {
        // Per serving is the dish's intrinsic value — unchanged whether you plan 1, 2, or 8 servings.
        XCTAssertEqual(RecipeNutrition.portionMultiplier(servings: 1, whole: false), 1)
        XCTAssertEqual(RecipeNutrition.portionMultiplier(servings: 8, whole: false), 1)
    }

    func testWholeRecipeScalesWithServings() {
        XCTAssertEqual(RecipeNutrition.portionMultiplier(servings: 4, whole: true), 4)
        XCTAssertEqual(RecipeNutrition.portionMultiplier(servings: 1, whole: true), 1)
    }

    func testWholeRecipeChangesTheCaloriesAndTheDailyValue() {
        let n = RecipeNutrition(calories: 952, carbsG: 112, proteinG: 34, fatG: 41)
        let one = n.shown(servings: 4, whole: false)
        let all = n.shown(servings: 4, whole: true)
        XCTAssertEqual(one.kcal, 952)
        XCTAssertEqual(one.proteinG, 34)
        XCTAssertEqual(all.kcal, 3808)
        XCTAssertEqual(all.proteinG, 136)
        XCTAssertEqual(all.carbsG, 448)
        XCTAssertEqual(all.fatG, 164)
        XCTAssertEqual(RecipeNutrition.dailyValuePercent(grams: Double(one.proteinG), reference: RecipeNutrition.proteinDailyG), 68)
        XCTAssertEqual(RecipeNutrition.dailyValuePercent(grams: Double(all.proteinG), reference: RecipeNutrition.proteinDailyG), 272)
        XCTAssertEqual(Int((Double(one.kcal) / n.dailyCalories * 100).rounded()), 48)
        XCTAssertEqual(Int((Double(all.kcal) / n.dailyCalories * 100).rounded()), 190)
    }

    func testADayRingStopsAtAFullCircle() {
        let under = RecipeNutrition.dayMark(amount: 34, reference: 50)
        XCTAssertEqual(under.percent, 68)
        XCTAssertFalse(under.over)
        XCTAssertEqual(under.fill, 0.68, accuracy: 0.001)
        let over = RecipeNutrition.dayMark(amount: 200, reference: 50)
        XCTAssertEqual(RecipeNutrition.dailyValuePercent(grams: 200, reference: 50), 400)
        XCTAssertTrue(over.over)
        XCTAssertEqual(over.percent, 100)
        XCTAssertEqual(over.fill, 1, accuracy: 0.001)
    }

    func testAPaneerGravyCountsTheButterCreamAndPaneer() {
        let lines = [
            "1 tablespoon (15 ml) oil",
            "2 cups (350 grams) onions",
            "15 (30 grams) whole cashew nuts",
            "2 tablespoons (30 grams) unsalted butter",
            "250 to 300 grams (9 to 10 oz) paneer",
            "3 to 4 tablespoons (45 to 60 ml) heavy cream"
        ]
        XCTAssertEqual(try XCTUnwrap(NutritionEstimator.parse("2 tablespoons (30 grams) unsalted butter")).grams, 30, accuracy: 0.1)
        XCTAssertGreaterThan(try XCTUnwrap(NutritionEstimator.parse("2 tablespoons butter")).grams, 20)
        let recipe = Recipe(
            id: "paneer", ownerId: "me", title: "Paneer Butter Masala", servings: 4,
            ingredients: [IngredientGroup(groupName: nil, items: lines)], directions: []
        )
        let n = NutritionEstimator.estimate(for: recipe)
        XCTAssertGreaterThan(n.calories, 300)
        XCTAssertGreaterThan(n.proteinG, 8)
        XCTAssertTrue(n.estimated)
    }

    func testVolumeNutritionUsesIngredientSpecificMasses() throws {
        XCTAssertEqual(try XCTUnwrap(NutritionEstimator.parse("1 cup flour")).grams, 120, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(NutritionEstimator.parse("1 cup sugar")).grams, 200, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(NutritionEstimator.parse("1 cup milk")).grams, 240, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(NutritionEstimator.parse("250 ml water")).grams, 250, accuracy: 0.1)
        XCTAssertNil(NutritionEstimator.parse("1 cup mystery ingredient"))
        XCTAssertNil(NutritionEstimator.parse("30 ml mystery ingredient"))
    }

    func testUnknownVolumeDoesNotInventNutritionMass() {
        let recipe = makeRecipe(title: "Unknown", ingredients: ["1 cup mystery ingredient"])
        let estimate = NutritionEstimator.estimate(for: recipe)
        XCTAssertEqual(estimate.calories, 0)
        XCTAssertNil(estimate.breakdown)
        XCTAssertTrue(estimate.estimated)
    }

    func testDailyValueMatchesTheNutritionPage() {
        // 34 g protein, 112 g carbs, 41 g fat — the page's % Daily Value column.
        XCTAssertEqual(RecipeNutrition.dailyValuePercent(grams: 34, reference: RecipeNutrition.proteinDailyG), 68)
        XCTAssertEqual(RecipeNutrition.dailyValuePercent(grams: 112, reference: RecipeNutrition.carbsDailyG), 41)
        XCTAssertEqual(RecipeNutrition.dailyValuePercent(grams: 41, reference: RecipeNutrition.fatDailyG), 53)
    }

    func testCaptionPerServingMacrosAreNotDividedByServings() throws {
        let caption = """
        370 Kcal per Serving
        Garlic Chicken Bowl
        370 kcal | 14g protein | 52g carbs | 13g fat per Serving
        Makes 4 Servings
        """
        let n = try XCTUnwrap(NutritionEstimator.statedPerServing(in: caption))
        XCTAssertEqual(n.calories, 370)
        XCTAssertEqual(n.proteinG, 14)
        XCTAssertEqual(n.carbsG, 52)
        XCTAssertEqual(n.fatG, 13)
        XCTAssertFalse(n.estimated)
        XCTAssertNotEqual(n.calories, 140.0)
        XCTAssertNotEqual(n.calories, 370 / 4)
        XCTAssertNil(NutritionEstimator.statedPerServing(in: "370 Kcal per Serving\nMakes 4 Servings"))
        XCTAssertEqual(NutritionEstimator.dishTitle(in: caption), "Garlic Chicken Bowl")
    }

    func testReducingServingsDoesNotInflatePerServingDV() {
        // Regression: a sane dish must never read >100% of daily per serving just because the user
        // lowered the serving count (the old fixed-dish model produced "221% of daily").
        let n = RecipeNutrition(calories: 502, carbsG: 40, proteinG: 28, fatG: 22)
        let perServingKcal = n.calories * RecipeNutrition.portionMultiplier(servings: 1, whole: false)
        XCTAssertEqual(perServingKcal, 502)
        XCTAssertEqual(n.caloriesDVPercent, 25)   // 502 / 2000
    }
}

// MARK: - Smart search (ranked, typo-tolerant, synonym-aware, never-empty)

final class SmartSearchTests: XCTestCase {
    private let recipes = [
        makeRecipe(id: "p", title: "Paneer Butter Masala", ingredients: ["paneer", "butter", "tomato"]),
        makeRecipe(id: "c", title: "Chicken Biryani", ingredients: ["chicken", "rice", "spices"]),
        makeRecipe(id: "e", title: "Baingan Bharta", ingredients: ["eggplant", "onion", "tomato"]),
        makeRecipe(id: "t", title: "Tomato Pasta", ingredients: ["pasta", "tomato", "garlic"])
    ]

    func testRanksTitleMatchFirst() {
        let out = RecipeSearch.search(recipes, query: "pasta", filters: RecipeFilters())
        XCTAssertFalse(out.isGuess)
        XCTAssertEqual(out.recipes.first?.id, "t")
    }

    func testTypoTolerant() {
        let out = RecipeSearch.search(recipes, query: "chiken", filters: RecipeFilters())
        XCTAssertFalse(out.isGuess)
        XCTAssertEqual(out.recipes.first?.id, "c")
    }

    func testSynonymAubergineFindsEggplant() {
        let out = RecipeSearch.search(recipes, query: "aubergine", filters: RecipeFilters())
        XCTAssertFalse(out.isGuess)
        XCTAssertTrue(out.recipes.contains { $0.id == "e" })
    }

    func testStopwordsIgnored() {
        let out = RecipeSearch.search(recipes, query: "i want to eat some pasta", filters: RecipeFilters())
        XCTAssertEqual(out.recipes.first?.id, "t")
    }

    func testNeverEmptyShowsGuesses() {
        let out = RecipeSearch.search(recipes, query: "xylophone", filters: RecipeFilters())
        XCTAssertTrue(out.isGuess)
        XCTAssertFalse(out.recipes.isEmpty)
    }

    func testAShortSearchDoesNotCountAsAMissingDish() {
        XCTAssertNil(SearchDemand.key("ab"))
        XCTAssertEqual(SearchDemand.key("  Butter   Chicken "), "butter chicken")
        XCTAssertEqual(SearchDemand.peopleNeeded, 10)
    }

    func testEmptyQueryReturnsAll() {
        let out = RecipeSearch.search(recipes, query: "", filters: RecipeFilters())
        XCTAssertEqual(out.recipes.count, recipes.count)
        XCTAssertFalse(out.isGuess)
    }
}

// MARK: - Grocery aisle categorization (powders/pastes land in the right section)

final class GroceryAisleTests: XCTestCase {
    func testPowdersAndMasalasAreSpices() {
        XCTAssertEqual(GrocerySort.aisle(for: "1 tsp garlic powder"), .spices)
        XCTAssertEqual(GrocerySort.aisle(for: "Kashmiri chili powder"), .spices)
        XCTAssertEqual(GrocerySort.aisle(for: "1 tbsp garam masala"), .spices)
        XCTAssertEqual(GrocerySort.aisle(for: "smoked paprika"), .spices)
    }

    func testBakingPowderStaysPantry() {
        XCTAssertEqual(GrocerySort.aisle(for: "10 g baking powder"), .pantry)
    }

    func testRawProduceStillProduce() {
        XCTAssertEqual(GrocerySort.aisle(for: "2 onions"), .produce)
        XCTAssertEqual(GrocerySort.aisle(for: "500g ripe red tomatoes"), .produce)
    }

    func testPasteToPantry() {
        XCTAssertEqual(GrocerySort.aisle(for: "1 tbsp ginger-garlic paste"), .pantry)
    }
}

// MARK: - Discovery refresh head (pager must leave the card on screen)

final class DiscoveryReelRefreshTests: XCTestCase {
    func testHeadDiffersWhenCurrentIsInAMultiItemList() {
        let ids = ["a", "b", "c"]
        for current in ids {
            let head = DiscoveryReelRefresh.nextHead(currentID: current, ids: ids)
            XCTAssertNotEqual(head, current)
            XCTAssertTrue(ids.contains(head ?? ""))
        }
    }

    func testHeadIsFirstWhenCurrentIsAbsentOrListHasOneItem() {
        XCTAssertEqual(DiscoveryReelRefresh.nextHead(currentID: "missing", ids: ["a", "b"]), "a")
        XCTAssertEqual(DiscoveryReelRefresh.nextHead(currentID: nil, ids: ["a", "b"]), "a")
        XCTAssertEqual(DiscoveryReelRefresh.nextHead(currentID: "only", ids: ["only"]), "only")
        XCTAssertNil(DiscoveryReelRefresh.nextHead(currentID: "a", ids: []))
    }

    func testUnseenPoolDropsCardsAlreadyOnScreen() {
        XCTAssertEqual(DiscoveryReelRefresh.unseenPool(shown: ["a", "b"], candidates: ["b", "c", "d"]), ["c", "d"])
        XCTAssertEqual(DiscoveryReelRefresh.unseenPool(shown: ["a"], candidates: ["a"]), ["a"])
    }

    func testMixedReelIncludesLibraryWithoutDuplicateIDs() {
        let library = makeRecipe(id: "lib", title: "My Dal", ingredients: ["dal"])
        let suggestion = makeRecipe(id: "sug", title: "Their Pasta", ingredients: ["pasta"])
        let reel = DiscoveryReelRefresh.mixedReel(
            library: [library],
            suggestions: [suggestion, library],
            ownedIDs: ["lib"],
            viewedIDs: ["lib"]
        )
        XCTAssertEqual(Set(reel.map(\.id)), Set(["lib", "sug"]))
        XCTAssertEqual(reel.count, Set(reel.map(\.id)).count)
    }
}

// MARK: - Ingredient list format

final class IngredientListFormatTests: XCTestCase {
    func testCaptionTagBlockIsDroppedAndSectionNameStays() {
        let dump = "(panerecipe, panerrecipes, butterpaneer, shahipaneer, paneermakhni, paneermakhani, reels, viralreels, viralshorts, food, foodporn, paneerlover, foodblogger, recipeoftheday, RecipeVideo, paneertikka, foodshorts, ComfortFood, indianrecipes, lunchrecipe, dinner)"
        let group = IngredientGroup(groupName: "2-3 cloves", items: [
            "1 onion, chopped",
            "Chopped coriander",
            dump
        ])
        XCTAssertEqual(group.groupName, "2-3 cloves")
        XCTAssertEqual(group.items, ["1 onion, chopped", "Chopped coriander"])
    }

    func testKitchenNotesStay() {
        let group = IngredientGroup(groupName: nil, items: [
            "1 onion (finely chopped)",
            "butter (or ghee)",
            "kasuri methi (optional)"
        ])
        XCTAssertEqual(group.items, [
            "1 onion (finely chopped)",
            "butter (or ghee)",
            "kasuri methi (optional)"
        ])
    }

    func testTrailingTagBlockIsCutOffTheIngredient() {
        let line = "Chopped coriander (panerecipe, viralreels, foodporn, foodblogger, recipeoftheday)"
        XCTAssertEqual(IngredientListFormat.cleanedItem(line), "Chopped coriander")
    }

    func testCalorieHeadlineTakesTheSpokenDishName() {
        XCTAssertEqual(
            NutritionEstimator.spokenDishName(in: "Hey. This is chole masala. Then add garam masala."),
            "Chole Masala"
        )
        var recipe = makeRecipe(title: "370 Kcal per Serving", ingredients: ["chickpeas"])
        recipe.directions = [DirectionStep(stepIndex: 1, text: "This is chole masala. Soak the chickpeas.")]
        XCTAssertEqual(NutritionEstimator.replacingCalorieHeadline(recipe).title, "Chole Masala")
        XCTAssertEqual(
            NutritionEstimator.replacingCalorieHeadline(makeRecipe(title: "Chole Masala", ingredients: ["chickpeas"])).title,
            "Chole Masala"
        )
    }

    func testShareLinkOpensTheRecipePageAndHandleDropsTheAt() {
        XCTAssertEqual(AppConfig.recipeWebLink("abc"), "https://import.cravecircle.cc/recipe/abc")
        XCTAssertEqual(AppConfig.shareHandle("  @Udit "), "Udit")
        XCTAssertEqual(AppConfig.shareHandle("udit"), "udit")
    }

    func testImportWithoutABlurbSaysWhatItIsMadeWith() {
        let line = DishBlurb.line(
            title: "Creamy Garlic Butter Shrimp with Rice",
            stored: "Extracted from @someone's cooking reel.",
            items: ["200g shrimp", "1 tbsp butter", "2 garlic cloves"]
        )
        XCTAssertEqual(line, "Made with shrimp, butter, and garlic cloves.")
        let kept = DishBlurb.line(
            title: "Butter Chicken",
            stored: "Velvety restaurant-style tandoori chicken in a tomato gravy.",
            items: ["600g chicken"]
        )
        XCTAssertEqual(kept, "Velvety restaurant-style tandoori chicken in a tomato gravy.")
    }

    func testTranslatedRecipeGetsNoEnglishMadeWithLine() {
        // A Hindi recipe read "Made with प्याज and बड़ा चम्मच मक्खन." (English words, Hindi names, a unit as food).
        XCTAssertNil(DishBlurb.line(title: "कारमेलाइज़्ड प्याज टोस्ट", stored: nil,
                                    items: ["1 प्याज", "1 बड़ा चम्मच मक्खन"], translated: true))
        XCTAssertEqual(DishBlurb.line(title: "टोस्ट", stored: "कुरकुरा प्याज टोस्ट।", items: ["1 प्याज"], translated: true),
                       "कुरकुरा प्याज टोस्ट।")                     // its own (translated) description stays
    }

    func testNameDashAmountReadsAmountThenName() {
        let line = "Chickpeas / kabuli chana — 1¼ cups dried (250g)"
        let parts = IngredientListFormat.displayParts(line)
        XCTAssertEqual(parts.amount, "1¼ cups dried (250 g)")
        XCTAssertEqual(
            IngredientListFormat.cookLine("1 cup (130 grams) onions ((sliced or diced from 1 medium yellow or 2 small red onions))"),
            "1 cup (130 g) onions"
        )
        XCTAssertEqual(
            IngredientListFormat.cookLine("2 green cardamoms ( (or 1/4 to 1/2 tsp ground cardamom, elaichi))"),
            "2 green cardamoms"
        )
        XCTAssertEqual(
            IngredientListFormat.cookLine("1 teaspoon sea salt ( (adjust to taste))"),
            "1 teaspoon sea salt"
        )
        XCTAssertEqual(parts.name, "Chickpeas / kabuli chana")
        XCTAssertEqual(IngredientListFormat.cleanedItem("kasuri methi (optional)"), "kasuri methi (optional)")
        XCTAssertFalse(IngredientListFormat.isTagDump("(optional)"))
        let group = IngredientGroup(groupName: "Main Ingredients", items: [line, "butter (optional)"])
        XCTAssertEqual(group.groupName, "Main Ingredients")
        XCTAssertEqual(group.items, [line, "butter (optional)"])
    }
}

final class ReelURLCanonicalKeyTests: XCTestCase {
    func testInstagramLinkShapesShareOneKey() {
        let expected = ReelURL.canonicalKey("https://www.instagram.com/reel/AbC123xYz/")
        XCTAssertNotNil(expected)
        XCTAssertEqual(ReelURL.canonicalKey("https://www.instagram.com/p/AbC123xYz/?hl=en"), expected)
        XCTAssertEqual(ReelURL.canonicalKey("https://instagram.com/reels/AbC123xYz"), expected)
        XCTAssertEqual(ReelURL.canonicalKey("https://www.instagram.com/reel/AbC123xYz/?utm_source=ig_web"), expected)
    }

    func testShortcodeCaseIsSignificant() {
        XCTAssertNotEqual(ReelURL.canonicalKey("https://www.instagram.com/reel/AbC123/"),
                          ReelURL.canonicalKey("https://www.instagram.com/reel/abc123/"))
    }

    func testYouTubeShapesShareOneKey() {
        let expected = ReelURL.canonicalKey("https://www.youtube.com/shorts/dQw4w9WgXcQ")
        XCTAssertNotNil(expected)
        XCTAssertEqual(ReelURL.canonicalKey("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s"), expected)
        XCTAssertEqual(ReelURL.canonicalKey("https://youtu.be/dQw4w9WgXcQ?si=xyz"), expected)
    }

    func testUnsupportedLinksHaveNoKey() {
        XCTAssertNil(ReelURL.canonicalKey("https://www.instagram.com/some.creator/"))
        XCTAssertNil(ReelURL.canonicalKey("https://example.com/reel/AbC123/"))
        XCTAssertNil(ReelURL.canonicalKey("cravecircle://import/reel/some-uuid"))
        XCTAssertNil(ReelURL.canonicalKey(""))
    }
}

final class TranscriptListenTests: XCTestCase {
    func testFewWordsAreNotEnough() {
        XCTAssertFalse(TranscriptListen.heardEnough("mix two cups of flour then bake"))
    }

    func testAHeardRecipeStops() {
        let line = "You need 2 cups pasta, 3 tbsp butter, 4 cloves garlic, and 1 tsp salt. Boil the pasta, slice the garlic, heat the butter, then stir and serve. "
        let text = String(repeating: line, count: 4)
        XCTAssertGreaterThanOrEqual(text.count, 400)
        XCTAssertTrue(TranscriptListen.heardEnough(text))
    }

    func testLongMonologueHitsTheCap() {
        XCTAssertTrue(TranscriptListen.heardEnough(String(repeating: "word ", count: 400)))
    }

    func testCaptionRecipeWithCoverSkipsVideo() {
        let caption = "Weeknight garlic rice\n1 cup rice\n2 tbsp oil\n1 tsp salt\nBoil the rice until tender. Heat the oil and serve warm."
        XCTAssertFalse(TranscriptListen.needsVideoDownload(transcriptCount: 8, context: caption, hasCover: true))
    }

    func testThinTranscriptWithoutARecipeStillNeedsVideo() {
        XCTAssertTrue(TranscriptListen.needsVideoDownload(transcriptCount: 8, context: "just a hello", hasCover: true))
        XCTAssertTrue(TranscriptListen.needsVideoDownload(transcriptCount: 8, context: "just a hello", hasCover: false))
    }

    func testSpokenRecipeWithCoverSkipsVideo() {
        let spoken = "Take two cups of rice and one tbsp oil. Heat the oil, fry the onions, then boil the rice and serve hot."
        XCTAssertFalse(TranscriptListen.needsVideoDownload(transcriptCount: spoken.count, context: spoken, hasCover: true))
        XCTAssertFalse(TranscriptListen.wantsScreenText(transcriptCount: spoken.count, context: spoken))
    }

    func testMusicOnlyReelStillReadsTheScreen() {
        // Real import 25 Dec: song "heard" as words, caption only links; the recipe was on screen.
        let context = "paneer bhurji recipe\nfull recipe: http://hebbarskitchen.com/easy-dry-paneer-bhurji-recipe/\n"
            + "la la la oh oh yeah the night is young and we are dancing all the way home tonight"
        XCTAssertTrue(TranscriptListen.needsVideoDownload(transcriptCount: 80, context: context, hasCover: true))
        XCTAssertTrue(TranscriptListen.wantsScreenText(transcriptCount: 80, context: context))
    }

    func testMissingCoverStillNeedsAFrame() {
        XCTAssertTrue(TranscriptListen.needsVideoDownload(transcriptCount: 80, context: "a full spoken recipe", hasCover: false))
    }

    func testAudioFilesAreNotReencoded() {
        XCTAssertTrue(OnDeviceTranscriber.passesThroughAudio(pathExtension: "m4a"))
        XCTAssertTrue(OnDeviceTranscriber.passesThroughAudio(pathExtension: "MP3"))
        XCTAssertFalse(OnDeviceTranscriber.passesThroughAudio(pathExtension: "mp4"))
        XCTAssertFalse(OnDeviceTranscriber.passesThroughAudio(pathExtension: "mov"))
    }
}

final class RecipeReportTests: XCTestCase {
    func testReportKeepsTheNoteAndTheRecipe() {
        let recipe = makeRecipe(id: "paneer-1", title: "Paneer Butter Masala", ingredients: ["200g paneer", "1 onion, chopped"])
        let content = RecipeReport.content(note: "Missed the cream", reasons: ["Wrong ingredients"], photos: [], reporter: "@anas", reporterId: "user-1", recipe: recipe)
        let parsed = RecipeReport.parse(content)
        XCTAssertEqual(parsed?.note, "Missed the cream")
        XCTAssertEqual(parsed?.reason, "Wrong ingredients")
        XCTAssertEqual(parsed?.reporter, "@anas")
        XCTAssertEqual(parsed?.recipe.id, "paneer-1")
        XCTAssertEqual(parsed?.recipe.title, "Paneer Butter Masala")
        XCTAssertEqual(parsed?.recipe.ingredients.first?.items, ["200g paneer", "1 onion, chopped"])
    }
}

final class RecipeCoverFilenameTests: XCTestCase {
    func testBundledAndRemoteCoversDoNotOpenFiles() {
        XCTAssertNil(RecipeCoverImage.localCoverFilename("recipe_hot_honey_chicken"))
        XCTAssertTrue(
            RecipeCoverImage.localCoverFilenames(
                urlString: "recipe_hot_honey_chicken",
                recipeId: "recipe-hot-honey-chicken"
            ).isEmpty
        )
        let remote = "https://db.cravecircle.cc/storage/v1/object/public/recipe-thumbnails/recipe_biryani.jpg"
        XCTAssertTrue(RecipeCoverImage.localCoverFilenames(urlString: remote, recipeId: "recipe-biryani").isEmpty)
    }

    func testLocalThumbIsOneFilename() {
        XCTAssertEqual(RecipeCoverImage.localCoverFilename("thumb-abc.jpg"), "thumb-abc.jpg")
        XCTAssertEqual(
            RecipeCoverImage.localCoverFilenames(urlString: "thumb-abc.jpg", recipeId: "abc"),
            ["thumb-abc.jpg"]
        )
        XCTAssertEqual(
            RecipeCoverImage.localCoverFilename("file:///var/mobile/thumb-abc.heic"),
            "thumb-abc.heic"
        )
    }

    func testFallbackPicksOneAssetAndStaysStable() {
        XCTAssertEqual(RecipeCoverImage.fallbackAssetName(for: "Butter Chicken"), "recipe_kadai_chicken")
        let rice = RecipeCoverImage.fallbackAssetName(for: "Jeera Rice")
        let family = ["recipe_biryani", "recipe_korean_bibimbap", "recipe_mushroom_risotto", "recipe_chipotle_bowl", "recipe_falafel_bowl", "recipe_thai_basil_chicken"]
        XCTAssertTrue(family.contains(rice))
        XCTAssertEqual(RecipeCoverImage.fallbackAssetName(for: "Jeera Rice"), rice)
    }
}

final class AccountIsolationTests: XCTestCase {
    func testAccountsStayIsolatedAndCreatorsOrAdminsCanPublish() {
        let krishna = AccountScope.fileName(userId: "krishna-id", file: "recipes.json")
        let aditya = AccountScope.fileName(userId: "aditya-id", file: "recipes.json")
        XCTAssertNotEqual(krishna, aditya)
        XCTAssertNotEqual(krishna, "recipes.json")
        XCTAssertNotEqual(
            AccountScope.fileName(userId: "krishna-id", file: "avatar.json"),
            AccountScope.fileName(userId: "aditya-id", file: "avatar.json")
        )
        XCTAssertFalse(AccountScope.mayReadLegacy(userId: "aditya-id", recordedOwner: "krishna-id"))
        XCTAssertTrue(AccountScope.mayReadLegacy(userId: "krishna-id", recordedOwner: nil))
        XCTAssertFalse(AccountScope.mayReadLegacy(userId: "guest_4", recordedOwner: nil))
        XCTAssertFalse(AccountRole.user.canPublish)
        XCTAssertTrue(AccountRole.creator.canPublish)
        XCTAssertTrue(AccountRole.admin.canPublish)
        XCTAssertTrue(UserProfile(id: "creator", role: .creator).canPublish)
        XCTAssertTrue(UserProfile(id: "admin", role: .admin).canPublish)
    }
}

final class PhotoRecipeImportTests: XCTestCase {
    func testPictureTextAndCaptionBothBecomeTheRecipe() async {
        let recipe = await RecipeExtractor.extract(
            transcript: "fry the paneer until the edges are golden",
            caption: "Spicy paneer wrap",
            ownerId: "tester",
            sourceLanguage: nil,
            onScreenText: "200g paneer\n1 tbsp oil\nHeat the oil and fry the paneer until golden."
        )
        let lines = recipe.ingredients.flatMap(\.items).joined(separator: " ").lowercased()
        let steps = recipe.directions.map(\.text).joined(separator: " ").lowercased()
        XCTAssertTrue(lines.contains("paneer") || steps.contains("paneer"))
        XCTAssertFalse(recipe.directions.isEmpty)
        XCTAssertTrue(RecipeExtractor.looksLikeFood(recipe))
    }
}

final class SearchDictationTests: XCTestCase {
    func testARevisedPhraseReplacesTheEarlierGuess() {
        var heard = DictationTranscript()
        XCTAssertEqual(heard.absorb(start: 0, text: "paneer"), "paneer")
        XCTAssertEqual(heard.absorb(start: 1.2, text: "butter"), "paneer butter")
        XCTAssertEqual(heard.absorb(start: 0.02, text: "spicy paneer"), "spicy paneer butter")
    }

    func testSiriBeatsTheRoboticVoice() {
        let siri = SpeechReader.voiceScore(identifier: "com.apple.ttsbundle.siri_female_en-US_compact", quality: .premium)
        let robot = SpeechReader.voiceScore(identifier: "com.apple.eloquence.en-US.Sandy", quality: .premium)
        let plain = SpeechReader.voiceScore(identifier: "com.apple.voice.compact.en-US.Samantha", quality: .default)
        XCTAssertGreaterThan(siri, plain)
        XCTAssertGreaterThan(plain, robot)
    }
}

final class CommentModerationTests: XCTestCase {
    func testANormalCommentIsAllowed() {
        XCTAssertFalse(CommentModeration.isBlocked("looks tasty, the raspberries are a good idea"))
        XCTAssertFalse(CommentModeration.isBlocked("add a little mustard"))
    }

    func testAbuseIsBlocked() {
        XCTAssertTrue(CommentModeration.isBlocked("muth"))
        XCTAssertTrue(CommentModeration.isBlocked("you muth mar"))
        XCTAssertFalse(CommentModeration.isBlocked("mouth watering"))
    }
}

final class CommentSyncTests: XCTestCase {
    func testASharedCommentReplacesTheDemoRows() {
        let demo = RecipeComment.defaultSamples["recipe-hot-honey-chicken"] ?? []
        let remote = RecipeComment(
            id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
            recipeId: "recipe-hot-honey-chicken",
            authorName: "A",
            authorUsername: "@a",
            text: "hello from the other phone",
            timeAgo: "",
            createdAt: Date()
        )
        XCTAssertEqual(RecipeComment.synced(remote: [remote], local: demo).map(\.text), ["hello from the other phone"])
    }

    func testAnEmptyThreadDropsTheDemoRows() {
        let demo = RecipeComment.defaultSamples["recipe-tomato-rigatoni"] ?? []
        XCTAssertFalse(demo.isEmpty)
        XCTAssertTrue(RecipeComment.synced(remote: [], local: demo).isEmpty)
    }

    func testACommentWaitingToUploadStays() {
        let pending = RecipeComment(
            recipeId: "r",
            authorName: "A",
            authorUsername: "@a",
            text: "not uploaded yet",
            timeAgo: "Just now",
            createdAt: Date()
        )
        XCTAssertEqual(RecipeComment.synced(remote: [], local: [pending], pendingIds: [pending.id]).map(\.text), ["not uploaded yet"])
    }

    func testServerDeletedCommentIsDroppedFromLocalCache() {
        let cached = RecipeComment(
            id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
            recipeId: "r",
            authorName: "Shreyasi",
            authorUsername: "@shreyasikirti",
            text: "deleted by admin",
            timeAgo: "1 mo ago",
            createdAt: Date()
        )
        let survivor = RecipeComment(
            id: UUID(uuidString: "66666666-7777-8888-9999-000000000000")!,
            recipeId: "r",
            authorName: "Other",
            authorUsername: "@other",
            text: "still here",
            timeAgo: "2m ago",
            createdAt: Date()
        )
        XCTAssertEqual(RecipeComment.synced(remote: [survivor], local: [cached, survivor]).map(\.id), [survivor.id])
        XCTAssertTrue(RecipeComment.synced(remote: [], local: [cached]).isEmpty)
    }

    @MainActor
    func testGuestCannotDeleteComments() {
        let env = AppEnvironment()
        let comment = RecipeComment(
            recipeId: "r",
            authorName: "Shreyasi",
            authorUsername: "@shreyasikirti",
            text: "hi",
            timeAgo: "now"
        )
        XCTAssertFalse(env.canDeleteComment(comment, recipeId: "r"))
    }
}

final class ActivityAlertTests: XCTestCase {
    func testANewAccountDoesNotKeepSampleAlerts() {
        let real = CircleNotificationItem(title: "Recipe shared with you", message: "Someone shared 'Chole' with you", timeAgo: "Just now", symbol: "tray.and.arrow.down.fill", isRead: false)
        let kept = CircleNotificationItem.withoutSamples(CircleNotificationItem.samples + [real])
        XCTAssertEqual(kept.map(\.message), [real.message])
        XCTAssertTrue(CircleNotificationItem.withoutSamples([]).isEmpty)
    }
}

final class DirectionLineTests: XCTestCase {
    func testLongIngredientListKeepsVerbAndPan() {
        let lines = DirectionStepParser.shortLines("In a saucepan, boil tomatoes, soaked cashews, ginger, garlic, cardamoms, bay leaf, and cinnamon with 1 cup water for 12 minutes until tomatoes are mushy.")
        XCTAssertEqual(lines.first, "In a saucepan, boil tomatoes and soaked cashews")
        XCTAssertTrue(lines.dropFirst().allSatisfy { $0.hasPrefix("Then add") || $0.hasPrefix("Add") || $0.hasPrefix("Boil") })
        XCTAssertTrue(lines.contains("Boil with 1 cup water for 12 minutes until tomatoes are mushy"))
    }

    func testAParagraphBecomesShortLines() {
        let lines = DirectionStepParser.shortLines("Heat olive oil and butter in a large skillet over medium-high heat. Sear salmon skin-side down for 5 minutes, flip, and cook 3 minutes more. Transfer to a plate.")
        XCTAssertGreaterThan(lines.count, 2)
        XCTAssertFalse(lines.contains { $0.contains(". ") })
        XCTAssertTrue(lines.contains { $0.localizedCaseInsensitiveContains("sear") })
        XCTAssertTrue(lines.contains { $0.localizedCaseInsensitiveContains("plate") })
    }
}

final class WebRecipeParserTests: XCTestCase {
    /// A food site flattens "filling" and "chutney" into one list: garlic comes twice. One row, amounts added.
    func testRepeatedIngredientBecomesOneRow() {
        let group = IngredientGroup(groupName: nil, items: [
            "4 garlic cloves", "3 potatoes", "6 cloves garlic, crushed", "1 tsp mustard seeds",
        ])
        XCTAssertEqual(group.items, ["10 garlic cloves", "3 potatoes", "1 tsp mustard seeds"])
    }

    /// The vada pav page from Google: ranges ("6 to 8") and sizes ("2 small") still add up.
    func testRepeatsWithRangesAddUp() {
        let rows = IngredientListFormat.mergingRepeats([
            "2 small garlic cloves", "1/4 teaspoon salt", "6 to 8 garlic cloves", "1/4 to 1/2 teaspoon salt",
            "1 to 2 tablespoons dried coconut", "1/2 to 1 cup dried coconut",
        ])
        XCTAssertEqual(rows, [
            "8 to 10 garlic cloves", "½ to ¾ teaspoon salt", "1 to 2 tablespoons + 1/2 to 1 cup dried coconut",
        ])
        XCTAssertEqual(GrocerySort.splitQuantity("6 to 8 garlic cloves").qty, "6 to 8")
        XCTAssertEqual(GrocerySort.splitQuantity("go to market").qty, "")
    }

    func testSizedPieceKeepsItsSizeWithTheAmount() {
        let ginger = GrocerySort.splitQuantity("1-inch ginger piece")
        XCTAssertEqual(ginger.qty, "1-inch piece")
        XCTAssertEqual(ginger.name, "ginger")
        XCTAssertEqual(GrocerySort.splitQuantity("2-inch dalchini stick").qty, "2-inch stick")
        XCTAssertEqual(GrocerySort.splitQuantity("1-inch dalchini").name, "dalchini")
        XCTAssertEqual(GrocerySort.splitQuantity("1-inch piece").qty, "")   // never hide the whole name
    }

    func testRepeatsWithDifferentUnitsOrNoAmount() {
        let rows = IngredientListFormat.mergingRepeats(["1 cup chopped onion", "2 tbsp onion", "salt", "1 tsp salt"])
        XCTAssertEqual(rows, ["1 cup + 2 tbsp chopped onion", "1 tsp salt"])
        XCTAssertEqual(IngredientListFormat.mergingRepeats(["Garlic — 4 cloves", "Garlic — 2 cloves"]), ["Garlic — 6 cloves"])
    }

    /// Different foods that share a word stay apart; so do labelled groups.
    func testDifferentFoodsAreNotMerged() {
        let rows = ["1 raw banana", "2 bananas", "1 tsp whole jeera", "1 tsp ground cumin", "salt to taste", "1 tsp salt", "oil for frying", "2 tbsp oil"]
        XCTAssertEqual(IngredientListFormat.mergingRepeats(rows), rows)
        let vada = IngredientGroup(groupName: "For the vada", items: ["4 garlic cloves"])
        let chutney = IngredientGroup(groupName: "For the chutney", items: ["6 garlic cloves"])
        XCTAssertEqual(vada.items + chutney.items, ["4 garlic cloves", "6 garlic cloves"])
    }

    func testARecipePageBecomesADish() {
        let html = """
        <html><script type="application/ld+json">
        {"@context":"https://schema.org","@graph":[{"@type":"Recipe","name":"Rajma Chawal","image":["https://example.com/rajma.jpg"],"recipeYield":"4 servings","cookTime":"PT45M","recipeIngredient":["1 cup rajma","2 cups rice","1 cup rajma"],"recipeInstructions":[{"@type":"HowToSection","name":"Cook","itemListElement":[{"@type":"HowToStep","text":"Soak the beans."},{"@type":"HowToStep","text":"<p>Pressure cook.</p>"}]}]}]}
        </script></html>
        """
        let page = URL(string: "https://www.sharmispassions.com/rajma-chawal")!
        let recipe = WebRecipeParser.recipe(html: html, pageURL: page, ownerId: "me")
        XCTAssertEqual(recipe?.title, "Rajma Chawal")
        XCTAssertEqual(recipe?.servings, 4)
        XCTAssertEqual(recipe?.cookTime, "45 min")
        XCTAssertEqual(recipe?.ingredients.first?.items, ["1 cup rajma", "2 cups rice"])
        XCTAssertEqual(recipe?.directions.map(\.text), ["Soak the beans.", "Pressure cook."])
        XCTAssertEqual(recipe?.thumbnailUrl, "https://example.com/rajma.jpg")
        XCTAssertEqual(recipe?.sourceUrl, page.absoluteString)
        XCTAssertEqual(recipe?.visibility, .followers)
        XCTAssertEqual(recipe?.ownerUsername, "sharmispassions.com")
        XCTAssertTrue(recipe?.staysOnThisPhone == true)
        XCTAssertFalse(recipe?.wasWrittenHere(by: "@shreyasi") == true)
        let written = Recipe(id: "draft-1", ownerId: "me", title: "Mine", ingredients: [], directions: [], ownerUsername: "@shreyasi")
        XCTAssertTrue(written.wasWrittenHere(by: "@shreyasi"))
        let reel = Recipe(id: "reel-1", ownerId: "me", title: "Pasta", ingredients: [], directions: [], ownerUsername: "@The Sapor")
        XCTAssertFalse(reel.wasWrittenHere(by: "@shreyasi"))
        let google = URL(string: "https://www.google.com/search?q=rajma")!
        XCTAssertNil(WebRecipeParser.recipe(html: html, pageURL: google, ownerId: "me"))
        XCTAssertNil(WebRecipeParser.recipe(html: "<html>no recipe</html>", pageURL: page, ownerId: "me"))
        let relative = """
        <html><meta property="og:image" content="/photos/rajma.jpg">
        <script type="application/ld+json">{"@type":"Recipe","name":"Rajma","image":"/photos/rajma.jpg","recipeIngredient":["1 cup rajma"],"recipeInstructions":"Cook."}</script></html>
        """
        let saved = WebRecipeParser.recipe(html: relative, pageURL: page, ownerId: "me")
        XCTAssertEqual(saved?.thumbnailUrl, "https://www.sharmispassions.com/photos/rajma.jpg")
    }
}

final class CollectionMatchTests: XCTestCase {
    func testAnEmptyCollectionShowsNoRecipes() {
        let dish = Recipe(id: "a", ownerId: "me", title: "A", ingredients: [], directions: [])
        let empty = CollectionItem(name: "Later", count: 0, shared: false, imageName: "x", recipeIds: [])
        XCTAssertTrue(empty.matching(in: [dish]).isEmpty)
        let saved = CollectionItem(name: "Saved", count: 1, shared: false, imageName: "x", recipeIds: ["a"])
        XCTAssertEqual(saved.matching(in: [dish]).map(\.id), ["a"])
    }
}

final class PhotoImportGalleryTests: XCTestCase {
    func testOnePhotoStaysACoverAndMoreBecomeAGallery() {
        XCTAssertEqual(AppEnvironment.photoImportFilenames(recipeId: "abc", count: 1), ["thumb-abc.jpg"])
        XCTAssertEqual(
            AppEnvironment.photoImportFilenames(recipeId: "abc", count: 3),
            ["thumb-abc-0.jpg", "thumb-abc-1.jpg", "thumb-abc-2.jpg"]
        )
        XCTAssertEqual(AppEnvironment.photoImportFilenames(recipeId: "abc", count: 9).count, 6)
        let names = AppEnvironment.photoImportFilenames(recipeId: "abc", count: 2)
        let recipe = Recipe(id: "abc", ownerId: "me", title: "A", ingredients: [], directions: [], thumbnailUrl: names.first, galleryUrls: names)
        XCTAssertEqual(recipe.galleryImages, names)
    }
}

final class ChecklistToggleTests: XCTestCase {
    func testToggleChecklistItemInsertsThenRemoves() {
        var ingredients: Set<String> = []
        toggleChecklistItem(&ingredients, "0:1")
        XCTAssertEqual(ingredients, ["0:1"])
        toggleChecklistItem(&ingredients, "0:1")
        XCTAssertTrue(ingredients.isEmpty)

        var steps: Set<Int> = [2]
        toggleChecklistItem(&steps, 2)
        XCTAssertFalse(steps.contains(2))
        toggleChecklistItem(&steps, 4)
        XCTAssertEqual(steps, [4])
    }
}

@MainActor
final class AddSpecificIngredientsToGroceryTests: XCTestCase {
    func testAddSpecificIngredientsScalesAndAppends() {
        let env = AppEnvironment()
        env.finishGrocery(dish: nil)

        let recipe = makeRecipe(
            id: "r1",
            title: "Butter Chicken",
            ingredients: ["500g chicken thighs", "2 tbsp butter", "1 cup cream"]
        )

        // Only add chicken and butter, scaled to 4 servings (base is 2)
        let added = env.addSpecificIngredientsToGrocery(
            recipe: recipe,
            items: ["500g chicken thighs", "2 tbsp butter"],
            servings: 4
        )

        XCTAssertEqual(added, 2)
        XCTAssertEqual(env.groceryItems.count, 2)
        XCTAssertTrue(env.groceryItems.contains { $0.ingredientName.contains("1000g") || $0.ingredientName.contains("1kg") || $0.ingredientName.contains("1000") })
        XCTAssertTrue(env.groceryItems.contains { $0.ingredientName.contains("4 tbsp") || $0.ingredientName.contains("4") })
    }

    func testDeduplicationWithinSameRecipe() {
        let env = AppEnvironment()
        env.finishGrocery(dish: nil)

        let recipe = makeRecipe(
            id: "r2",
            title: "Pasta",
            ingredients: ["200g pasta", "1 tsp salt"]
        )

        let first = env.addSpecificIngredientsToGrocery(recipe: recipe, items: ["200g pasta"], servings: 2)
        XCTAssertEqual(first, 1)
        XCTAssertEqual(env.groceryItems.count, 1)

        // Adding the same ingredient again should be de-duped
        let addedAgain = env.addSpecificIngredientsToGrocery(recipe: recipe, items: ["200g pasta"], servings: 2)
        XCTAssertEqual(addedAgain, 0)
        XCTAssertEqual(env.groceryItems.count, 1)
    }
}

// MARK: - Health & diet checks


final class HealthCheckTests: XCTestCase {
    private func recipe(_ items: [String]) -> Recipe {
        Recipe(id: "t", ownerId: "t", title: "t", servings: 2,
               ingredients: [IngredientGroup(groupName: nil, items: items)], directions: [])
    }

    func testAllergensMatchRealIngredientsOnly() {
        var p = HealthProfile()
        p.allergens = [.peanuts, .dairy, .eggs, .wheat]
        let texts = Set(HealthCheck.flags(for: recipe(["2 tbsp peanut butter", "1 cup coconut milk",
                                                        "1 eggplant", "1 cup almond flour"]), profile: p).map(\.text))
        XCTAssertEqual(texts, ["Contains peanuts"])
    }

    func testDietAndFaithAreHardConditionsSoft() {
        var p = HealthProfile()
        p.diets = [.vegetarian]
        p.faith = [.halal]
        p.conditions = [.diabetes]
        let flags = HealthCheck.flags(for: recipe(["200g bacon", "1 tbsp honey"]), profile: p)
        XCTAssertTrue(flags.contains(HealthFlag(text: "Not vegetarian", hard: true)))
        XCTAssertTrue(flags.contains(HealthFlag(text: "Not halal", hard: true)))
        XCTAssertTrue(flags.contains(HealthFlag(text: "High sugar or refined carb", hard: false)))
    }

    func testTargetsConvertPercentToGrams() {
        let t = NutritionTargets(calories: 2000, carbsPercent: 50, fatPercent: 30, proteinPercent: 20)
        XCTAssertEqual(t.carbsGrams, 250)
        XCTAssertEqual(t.fatGrams, 66)
        XCTAssertEqual(t.proteinGrams, 100)
    }

    func testOldSavedProfileStillDecodes() throws {
        let data = Data(#"{"allergens":["peanuts"]}"#.utf8)
        let p = try JSONDecoder().decode(HealthProfile.self, from: data)
        XCTAssertEqual(p.allergens, [.peanuts])
        XCTAssertEqual(p.targets, NutritionTargets())
    }

    @MainActor
    func testSuggestedForHealthBackfillsSafeRecipes() {
        let env = AppEnvironment()
        var p = HealthProfile()
        p.diets = [.vegetarian]
        env.healthProfile = p

        let safeRecipes = (1...15).map { i in
            Recipe(id: "veg_\(i)", ownerId: "chef", title: "Veggie Dish \(i)", servings: 2,
                   ingredients: [IngredientGroup(groupName: nil, items: ["lettuce", "cucumber", "tomato"])],
                   directions: [])
        }
        let meatRecipes = (1...10).map { i in
            Recipe(id: "meat_\(i)", ownerId: "chef", title: "Meat Dish \(i)", servings: 2,
                   ingredients: [IngredientGroup(groupName: nil, items: ["beef steak", "butter"])],
                   directions: [])
        }
        env.recipes = safeRecipes + meatRecipes

        let fitting = env.suggestedForHealth
        XCTAssertTrue(
            fitting.count > 4,
            "suggestedForHealth must supply enough recipes for grid and More picks rail, got \(fitting.count)"
        )
        for r in fitting {
            XCTAssertFalse(
                env.healthFlags(for: r).contains(where: \.hard),
                "No recipe in suggestedForHealth should violate hard health flags"
            )
        }
    }

    func testAllHealthConditionsTriggerAppropriateFlags() {
        for condition in HealthCondition.allCases {
            var profile = HealthProfile()
            profile.conditions = [condition]

            let testIngredients: [String] = switch condition {
            case .diabetes: ["1 cup sugar"]
            case .prediabetes: ["2 tbsp maple syrup"]
            case .highCholesterol: ["1 cup heavy cream"]
            case .hypertension: ["2 tbsp soy sauce"]
            case .heartDisease: ["100g bacon"]
            case .kidneyDisease: ["2 potatoes", "1 tbsp bouillon"]
            case .gerd: ["1 can tomato paste", "1 tsp chili"]
            case .ibs: ["2 cloves garlic", "1 onion"]
            case .crohns: ["2 tbsp chili flakes", "popcorn"]
            case .ulcerativeColitis: ["deep-fried chicken"]
            case .celiac: ["1 cup wheat flour"]
            case .gout: ["200g beef steak", "1 bottle beer"]
            case .liverDisease: ["1 cup red wine"]
            case .pancreatitis: ["1 cup vodka", "2 tbsp butter"]
            }

            let flags = HealthCheck.flags(for: recipe(testIngredients), profile: profile)
            XCTAssertFalse(
                flags.isEmpty,
                "Selecting \(condition.title) must generate health flags for triggering ingredients"
            )

            if condition == .celiac {
                XCTAssertTrue(flags.contains(where: \.hard), "Celiac condition must generate a hard flag")
            } else {
                XCTAssertTrue(flags.contains(where: { !$0.hard }), "\(condition.title) must generate soft flags")
            }
        }
    }

    func testFlaggedIngredientsMatchesInlineTriggers() {
        var profile = HealthProfile()
        profile.conditions = [.gerd, .hypertension]
        profile.allergens = [.peanuts]

        let testRecipe = recipe([
            "1 tbsp peanut butter",
            "1 can tomato paste",
            "2 tbsp soy sauce",
            "1 pinch black pepper"
        ])

        let flagged = HealthCheck.flaggedIngredients(for: testRecipe, profile: profile)
        XCTAssertEqual(flagged["1 tbsp peanut butter"], "Contains peanuts")
        XCTAssertEqual(flagged["1 can tomato paste"], "Acid reflux (acidic/citrus/tomato)")
        XCTAssertEqual(flagged["2 tbsp soy sauce"], "High sodium")
        XCTAssertNil(flagged["1 pinch black pepper"])
    }
}

final class TargetReminderTests: XCTestCase {
    func testTipsUseTheUsersOwnNumbers() {
        let t = NutritionTargets(calories: 1800, carbsPercent: 40, fatPercent: 30, proteinPercent: 30)
        let tips = TargetReminderScheduler.tips(for: t)
        XCTAssertEqual(tips.count, 7)
        XCTAssertTrue(tips[0].title.contains("1,800"))
        XCTAssertTrue(tips[1].title.contains("\(t.proteinGrams) g"))
    }
}

final class CustomHealthEntryTests: XCTestCase {
    func testOwnIngredientsAndConditionsRaiseFlags() {
        var p = HealthProfile()
        p.customAvoid = ingredientWords(from: "Mushroom, coriander ;")
        p.customConditions = [CustomCondition(name: "Migraine", watch: ["red wine"])]
        let r = Recipe(id: "t", ownerId: "t", title: "t", servings: 2,
                       ingredients: [IngredientGroup(groupName: nil, items: ["200g mushrooms", "1 cup red wine", "salt"])],
                       directions: [])
        let flags = HealthCheck.flags(for: r, profile: p)
        XCTAssertEqual(p.customAvoid, ["mushroom", "coriander"])
        XCTAssertTrue(flags.contains(HealthFlag(text: "Contains mushroom", hard: true)))
        XCTAssertTrue(flags.contains(HealthFlag(text: "Has red wine · Migraine", hard: false)))
        XCTAssertFalse(flags.contains { $0.text.contains("coriander") })
    }
}

final class GroceryDuplicateTests: XCTestCase {
    func testHandAddedDuplicatesMergeButRecipeItemsStay() {
        let items = [
            GroceryItem(id: "1", ingredientName: "Milk", checked: true),
            GroceryItem(id: "2", ingredientName: "milk ", checked: false),
            GroceryItem(id: "3", ingredientName: "Milk", checked: false, recipeName: "Pancakes")
        ]
        let merged = AppEnvironment.mergingHandAddedDuplicates(items)
        XCTAssertEqual(merged.map(\.id), ["1", "3"])
        XCTAssertFalse(merged[0].checked)
    }
}

final class IndianIngredientNameTests: XCTestCase {
    private func hi(_ s: String) -> String { IndianIngredientNames.apply(s) }

    func testCommonIngredientsUseIndianNames() {
        XCTAssertEqual(hi("1/2 cup almonds, soaked"), "1/2 cup badam, soaked")
        XCTAssertEqual(hi("1 tsp turmeric powder"), "1 tsp haldi powder")
        XCTAssertEqual(hi("250g okra"), "250g bhindi")
        XCTAssertEqual(hi("1 small cauliflower"), "1 small gobi")
        XCTAssertEqual(hi("2 cups shredded cabbage"), "2 cups shredded patta gobi")
        XCTAssertEqual(hi("3 tomatoes, chopped"), "3 tamatar, chopped")
        XCTAssertEqual(hi("2 bay leaves"), "2 tej patta")
        XCTAssertEqual(hi("2 green chillies, slit"), "2 hari mirch, slit")
    }

    func testLongerPhraseWinsOverItsParts() {
        XCTAssertEqual(hi("1 tsp red chilli powder"), "1 tsp lal mirch powder")
        XCTAssertEqual(hi("1 tbsp ginger-garlic paste"), "1 tbsp adrak lahsun paste")
        XCTAssertEqual(hi("4 cloves garlic, minced"), "4 lahsun ki kali, minced")
        XCTAssertEqual(hi("4 cloves"), "4 laung")
        XCTAssertEqual(hi("1 cup all purpose flour"), "1 cup maida")
        XCTAssertEqual(hi("1 cup chickpea flour"), "1 cup besan")
        XCTAssertEqual(hi("1 can chickpeas"), "1 can chhole")
    }

    func testLeavesOtherWordsAlone() {
        XCTAssertEqual(hi("2 tbsp peanut butter"), "2 tbsp peanut butter")
        XCTAssertEqual(hi("1 tsp chilli flakes"), "1 tsp chilli flakes")
        XCTAssertEqual(hi("1 pineapple"), "1 ananas")
        XCTAssertEqual(hi("1 cup chicken stock"), "1 cup chicken stock")
        XCTAssertEqual(hi("Peanuts and gingerbread"), "Moongphali and gingerbread")
    }

    func testCapitalStaysCapital() {
        XCTAssertEqual(hi("Almonds, toasted"), "Badam, toasted")
        XCTAssertEqual(hi("Add the onion and cumin seeds"), "Add the pyaz and jeera")
    }

    func testSearchFindsEnglishRecipeByIndianName() {
        let r = Recipe(id: "b", ownerId: "t", title: "Almond Cake", servings: 2,
                       ingredients: [IngredientGroup(groupName: nil, items: ["1 cup almonds"])], directions: [])
        let other = Recipe(id: "c", ownerId: "t", title: "Lemon Rice", servings: 2,
                           ingredients: [IngredientGroup(groupName: nil, items: ["1 lemon"])], directions: [])
        let found = RecipeSearch.search([other, r], query: "badam", filters: RecipeFilters()).recipes
        XCTAssertEqual(found.first?.id, "b")
        XCTAssertEqual(IndianIngredientNames.englishNames(for: "gobi").sorted(), ["cabbage", "cauliflower", "red cabbage"])
    }
}

final class NutritionSignatureTests: XCTestCase {
    /// The same recipe must always give the same signature, or the cached estimate is found on one
    /// read and missed on the next (the recipe card showed "0 kcal", then "Calculating…").
    func testSignatureIsStableAcrossCallsAndReload() throws {
        let r = Recipe(id: "p", ownerId: "t", title: "Palak Paneer", servings: 4,
                       ingredients: [IngredientGroup(groupName: "Gravy", items: ["250g paneer", "500g spinach", "2 tbsp ghee"]),
                                     IngredientGroup(groupName: nil, items: ["1 tsp salt"])],
                       directions: [])
        let first = NutritionEstimator.cacheSignature(for: r)
        let reloaded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(r))
        for _ in 0..<50 { XCTAssertEqual(NutritionEstimator.cacheSignature(for: r), first) }
        XCTAssertEqual(NutritionEstimator.cacheSignature(for: reloaded), first)
    }
}

final class OnboardingAnswerTests: XCTestCase {
    private func recipe(_ id: String, _ title: String, _ items: [String], cook: String? = nil) -> Recipe {
        var r = Recipe(id: id, ownerId: "t", title: title, servings: 2,
                       ingredients: [IngredientGroup(groupName: nil, items: items)], directions: [])
        r.cookTime = cook
        return r
    }

    func testVegetarianExcludesEggButEggetarianAllowsIt() {
        let omelette = recipe("o", "Masala Omelette", ["3 eggs", "1 onion"])
        let curry = recipe("c", "Chicken Curry", ["500g chicken", "1 onion"])
        var veg = HealthProfile(); veg.diets = [.vegetarian]
        var egg = HealthProfile(); egg.diets = [.eggetarian]
        XCTAssertTrue(HealthCheck.flags(for: omelette, profile: veg).contains { $0.hard })
        XCTAssertFalse(HealthCheck.flags(for: omelette, profile: egg).contains { $0.hard })
        XCTAssertTrue(HealthCheck.flags(for: curry, profile: egg).contains { $0.hard })
    }

    func testPickedCuisineAndQuickGoalComeFirst() {
        let pasta = recipe("p", "Spaghetti Carbonara", ["200g spaghetti", "parmesan"], cook: "20 min")
        let slowDal = recipe("d", "Dal Makhani", ["1 cup urad dal", "2 tbsp ghee"], cook: "1 hr 30 min")
        let quickPaneer = recipe("q", "Paneer Bhurji", ["200g paneer", "1 tsp garam masala"], cook: "15 min")
        let ordered = RecommendationEngine.answerOrdered(
            [pasta, slowDal, quickPaneer], goals: [.quick], preferredCuisines: ["indian"], nutrition: { _ in nil })
        XCTAssertEqual(ordered.map(\.id), ["q", "d", "p"])   // Indian+quick 50, Indian 30, quick 20
    }

    func testNoMoreThanTwoOfOneCuisineInARow() {
        let indian = (1...4).map { recipe("i\($0)", "Paneer Dish \($0)", ["paneer", "garam masala"]) }
        let italian = recipe("it", "Pasta", ["spaghetti", "basil"])
        let ordered = RecommendationEngine.answerOrdered(indian + [italian], goals: [], preferredCuisines: ["indian"],
                                                         nutrition: { _ in nil })
        XCTAssertEqual(ordered.prefix(3).map(\.id), ["i1", "i2", "it"])
    }

    func testHowToFollowsWhereRecipesComeFrom() {
        XCTAssertEqual(RecipeHabit.primary(of: [.printed, .websites]), .websites)
        XCTAssertEqual(RecipeHabit.primary(of: []), .social)
        XCTAssertEqual(RecipeHabit.printed.howTo.title, "Save a family recipe")
    }

    func testAnswersSurviveSaveAndOldGoalIdsStillRead() throws {
        var a = OnboardingAnswers()
        a.eating = .eggetarian; a.allergens = [.peanuts]; a.cuisines = ["indian"]
        a.goals = [.quick, .protein]; a.habits = [.social]; a.language = "hi"; a.indianNames = true
        let back = try JSONDecoder().decode(OnboardingAnswers.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(back, a)
        XCTAssertEqual(CookingGoal(rawValue: "improve"), .improve)   // saved by the old onboarding
        XCTAssertEqual(EatingStyle(diets: [.eggetarian, .highProtein]), .eggetarian)
    }
}

final class MealSlotWordTests: XCTestCase {
    func testWholeWordsOnly() {
        let curry = MealSlot.classify(title: "Restaurant Paneer Butter Masala", description: nil,
                                      ingredients: ["1-inch ginger piece", "start with oil"])
        XCTAssertFalse(curry.contains(.snack))
        XCTAssertTrue(MealSlot.classify(title: "Apple Pie", description: nil, ingredients: []).contains(.snack))
        XCTAssertTrue(MealSlot.classify(title: "Masala Dosa", description: nil, ingredients: []).contains(.breakfast))
        XCTAssertEqual(HomeScreen.heading(for: .snack, hour: 23), "Late-night bites")
        XCTAssertEqual(HomeScreen.heading(for: .breakfast, hour: 8), "Breakfast ideas")
    }
}

final class MealCourseThaliTests: XCTestCase {
    private func recipe(_ id: String, _ title: String, description: String? = nil) -> Recipe {
        var r = Recipe(id: id, ownerId: "t", title: title, servings: 2, ingredients: [], directions: [])
        r.description = description
        return r
    }

    func testDrinksAndBreadsAreNotACourse() {
        for title in ["Spiced Masala Chai", "Punjabi Mango Lassi", "Roasted Garlic Butter Naan"] {
            XCTAssertNil(MealCourse.classify(title: title, description: "Creamy masala curry side"), title)
        }
        XCTAssertEqual(MealCourse.classify(title: "Punjabi Rajma Masala", description: nil), .main)
        XCTAssertEqual(MealCourse.classify(title: "Banarasi Aloo Tikki Chaat", description: nil), .starter)
    }

    func testClassifiesStarterMainAndDessert() {
        XCTAssertEqual(MealCourse.classify(recipe("1", "Crispy Delhi Street Samosa Chaat")), .starter)
        XCTAssertEqual(MealCourse.classify(recipe("2", "Royal Chicken Tikka Masala")), .main)
        XCTAssertEqual(MealCourse.classify(recipe("3", "Royal Cardamom Rose Gulab Jamun")), .dessert)
        // Whole words only: "piece" must not trigger "pie"
        XCTAssertEqual(MealCourse.classify(recipe("4", "Ginger Piece Curry")), .main)
    }

    func testDosaIsAMainNotADessert() {
        let dosa = recipe("5", "Crispy Masala Dosa", description: "A thin, golden rice-and-lentil crepe with potato filling.")
        XCTAssertEqual(MealCourse.classify(dosa), .main)
        XCTAssertNotEqual(MealCourse.classify(recipe("6", "Fluffy Buttermilk Pancakes")), .dessert)
    }

    func testPickThaliReturnsThreeDistinctCourseMatchedDishes() {
        let pool = [recipe("s1", "Crispy Vegetable Gyoza"), recipe("s2", "French Onion Soup"),
                    recipe("m1", "Authentic Butter Chicken"), recipe("m2", "Creamy Dal Makhani"),
                    recipe("d1", "Molten Dark Chocolate Lava Cakes"), recipe("d2", "Espresso Tiramisu")]
        guard let first = MealCourse.pickThali(from: pool) else { return XCTFail("no plate") }
        XCTAssertEqual(MealCourse.classify(first.starter), .starter)
        XCTAssertEqual(MealCourse.classify(first.main), .main)
        XCTAssertEqual(MealCourse.classify(first.dessert), .dessert)
        XCTAssertEqual(first.ids.count, 3)

        let second = MealCourse.pickThali(from: pool, avoiding: (first.starter.id, first.main.id, first.dessert.id))
        XCTAssertNotEqual(second?.starter.id, first.starter.id)
        XCTAssertNotEqual(second?.main.id, first.main.id)
        XCTAssertNotEqual(second?.dessert.id, first.dessert.id)
    }

    func testNoPlateWithoutARealDessert() {
        let pool = [recipe("1", "Samosa Chaat"), recipe("2", "Dal Makhani"), recipe("3", "Paneer Butter Masala")]
        XCTAssertFalse(MealCourse.canPlate(pool))
        XCTAssertNil(MealCourse.pickThali(from: pool))
    }

    func testTitleDecidesBeforeDescription() {
        let chaat = recipe("c", "Crispy Delhi Street Samosa Chaat", description: "Topped with spicy chole masala.")
        XCTAssertEqual(MealCourse.classify(chaat), .starter)
    }

    func testEveryCourseIsRightForALunchOrDinnerPlate() {
        let expected: [(String, MealCourse?)] = [
            ("Traditional Rasam", nil),                         // goes with rice, not a starter
            ("Golden Brioche French Toast", nil),               // breakfast
            ("Sourdough Avocado Toast with Poached Eggs", nil),
            ("Baked Ham and Cheddar Omelet Roll", nil),
            ("Fluffy Golden Buttermilk Pancakes", nil),
            ("Roasted Red Pepper and Feta Hummus", nil),        // a dip, not a course
            ("Classic Fresh Chunky Guacamole", nil),
            ("Homestyle Golden Chicken Pot Pie", .main),        // savoury pie
            ("Almost Apple Pie", .dessert),
            ("Creamy Sour Cream Chicken Enchiladas", .main),
            ("Creamy Chicken and Gnocchi Soup", .starter),
            ("Savory Beef Udon Noodle Bowl", .main),
            ("Spicy Paneer Tikka Wrap", .main),
            ("Dhaba Style Palak Paneer", .main),
            ("Creamy Fettuccine Alfredo", .main),
            ("Royal Chicken Tikka Masala", .main),
            ("Crispy Lace-Skirt Vegetable Gyoza", .starter),
            ("Classic Creamy Garlic Caesar Salad", .starter),
            ("Sweet Crepes with Fresh Strawberry Cream", .dessert),
        ]
        for (title, course) in expected {
            XCTAssertEqual(MealCourse.classify(title: title, description: nil), course, title)
        }
        // A side by name stays off even when its description sounds like a soup.
        XCTAssertNil(MealCourse.classify(title: "Traditional Rasam", description: "Tangy tamarind soup"))
    }

    func testUnknownDishesStayOffThePlate() {
        XCTAssertNil(MealCourse.classify(recipe("x", "Fresh Fire-Roasted Restaurant Salsa")))
        XCTAssertNil(MealCourse.classify(recipe("w", "Mystery Plate")))
        XCTAssertTrue(MealCourse.isIndianSweet(recipe("g", "Royal Cardamom Rose Gulab Jamun")))
        XCTAssertFalse(MealCourse.isIndianSweet(recipe("t", "Espresso Tiramisu")))
    }

    func testPickThaliRequiresAtLeastThreeRecipes() {
        XCTAssertNil(MealCourse.pickThali(from: [recipe("1", "Samosa Chaat"), recipe("2", "Dal Makhani")]))
    }

    func testSwapKeepsTheCourse() {
        let pool = [recipe("s1", "Samosa Chaat"), recipe("m1", "Dal Makhani"),
                    recipe("d1", "Gulab Jamun"), recipe("d2", "Rice Kheer")]
        guard let plate = MealCourse.pickThali(from: pool) else { return XCTFail("no plate") }
        let swapped = MealCourse.pickReplacement(for: .dessert, in: pool, current: plate)
        XCTAssertNotNil(swapped)
        XCTAssertEqual(swapped.flatMap { MealCourse.classify($0) }, .dessert)
        XCTAssertNil(MealCourse.pickReplacement(for: .starter, in: pool, current: plate))
    }

    func testPlateOfTheDayIsStableAndCourseMatched() {
        let pool = [recipe("s1", "Samosa Chaat"), recipe("s2", "Onion Pakora"),
                    recipe("m1", "Dal Makhani"), recipe("m2", "Chicken Biryani"),
                    recipe("d1", "Gulab Jamun"), recipe("d2", "Rice Kheer")]
        let a = MealCourse.plateOfTheDay(from: pool)
        XCTAssertNotNil(a)
        XCTAssertEqual(a, MealCourse.plateOfTheDay(from: pool.reversed()))   // same plate on every redraw
        XCTAssertEqual(a.flatMap { MealCourse.classify($0.dessert) }, .dessert)
    }

    func testQuickTagIsTwentyMinutesOrLess() {
        var r = recipe("q", "Egg Bhurji")
        XCTAssertFalse(HomeScreen.isQuick(r))          // no time given: no tag
        r.cookTime = "15 min"
        XCTAssertTrue(HomeScreen.isQuick(r))
        r.cookTime = "45 min"
        XCTAssertFalse(HomeScreen.isQuick(r))
    }
}

/// Grocery names become what a student would type into Instamart's search box.
final class InstamartSearchTermTests: XCTestCase {
    func testFillerWordsAreDropped() {
        XCTAssertEqual(SwiggyBridgeClient.searchTerm(for: "inch ginger piece"), "ginger")
        XCTAssertEqual(SwiggyBridgeClient.searchTerm(for: "garlic clove"), "garlic")
        XCTAssertEqual(SwiggyBridgeClient.searchTerm(for: "salt to taste"), "salt")
    }

    func testRealProductNamesSurvive() {
        XCTAssertEqual(SwiggyBridgeClient.searchTerm(for: "bay leaf"), "bay leaf")
        XCTAssertEqual(SwiggyBridgeClient.searchTerm(for: "cinnamon stick"), "cinnamon stick")
        XCTAssertEqual(SwiggyBridgeClient.searchTerm(for: "inch cinnamon stick"), "cinnamon stick")
        XCTAssertEqual(SwiggyBridgeClient.searchTerm(for: "paneer"), "paneer")
    }

    func testWaterIsNotBought() {
        XCTAssertNil(SwiggyBridgeClient.searchTerm(for: "water"))
        XCTAssertNil(SwiggyBridgeClient.searchTerm(for: "warm water"))
    }
}

final class ShortDishNameTests: XCTestCase {
    func testMarketingWordsAreDropped() {
        XCTAssertEqual(GrocerySort.shortDishName("Restaurant Paneer Butter Masala"), "Paneer Butter Masala")
        XCTAssertEqual(GrocerySort.shortDishName("Restaurant Style Paneer Butter Masala"), "Paneer Butter Masala")
        XCTAssertEqual(GrocerySort.shortDishName("Easy Homemade Dal Tadka"), "Dal Tadka")
        XCTAssertEqual(GrocerySort.shortDishName("10-Minute Garlic Noodles"), "Garlic Noodles")
    }

    func testNotesAndSubtitlesAreDropped() {
        XCTAssertEqual(GrocerySort.shortDishName("Chole (Punjabi Style)"), "Chole")
        XCTAssertEqual(GrocerySort.shortDishName("Rajma | Kidney Bean Curry"), "Rajma")
        XCTAssertEqual(GrocerySort.shortDishName("Masala Dosa - The Best Recipe"), "Masala Dosa")
    }

    func testRealNamesAreKept() {
        XCTAssertEqual(GrocerySort.shortDishName("Toasted Sesame Noodles"), "Toasted Sesame Noodles")
        XCTAssertEqual(GrocerySort.shortDishName("Added by you"), "Added by you")
        XCTAssertEqual(GrocerySort.shortDishName("Easy Recipe"), "Easy Recipe")   // nothing left -> original
    }
}

@MainActor
final class PackFitTests: XCTestCase {
    private func line(need: Double?, pack: Double?, unit: String = "g", quantity: Int = 1) -> SwiggyBridgeClient.CartLine {
        SwiggyBridgeClient.CartLine(query: "paneer", spinId: "s", skuId: "k", name: "Paneer", variant: "200 g x 2",
                                    need: "300g", packAmount: pack, packUnit: unit, needAmount: need,
                                    quantity: quantity, maxQuantity: 5, price: 100, mrp: 110, imageUrl: nil)
    }

    func testPackThatCoversTheRecipe() {
        let fit = InstamartCartSheet.packFit(line(need: 300, pack: 400))
        XCTAssertEqual(fit?.text, "You get 400 g")
        XCTAssertEqual(fit?.covers, true)
    }

    func testShortPackSaysByHowMuch() {
        let fit = InstamartCartSheet.packFit(line(need: 500, pack: 200))
        XCTAssertEqual(fit?.text, "You get 200 g · 300 g short")
        XCTAssertEqual(fit?.covers, false)
    }

    func testMorePacksAddUp() {
        let fit = InstamartCartSheet.packFit(line(need: 500, pack: 250, quantity: 2))
        XCTAssertEqual(fit?.text, "You get 500 g (2 × 250 g)")
        XCTAssertEqual(fit?.covers, true)
    }

    func testLargeAmountsAndVolumes() {
        XCTAssertEqual(InstamartCartSheet.amount(1500, "g"), "1.5 kg")
        XCTAssertEqual(InstamartCartSheet.amount(1000, "ml"), "1 L")
        XCTAssertEqual(InstamartCartSheet.amount(250, "ml"), "250 ml")
    }

    func testCountsAreNotCompared() {
        XCTAssertNil(InstamartCartSheet.packFit(line(need: nil, pack: 400)))
    }
}

// MARK: - A recipe already on the grocery list

@MainActor
final class GroceryServingsTests: XCTestCase {
    private let recipe = makeRecipe(id: "gs1", title: "Tzatziki Dip",
                                    ingredients: ["200g sour cream", "2 cloves garlic"])

    func testNotOnListHasNoServings() {
        let env = AppEnvironment()
        env.finishGrocery(dish: nil)
        XCTAssertNil(env.groceryServings(for: recipe))
    }

    func testAddingRemembersServings() {
        let env = AppEnvironment()
        env.finishGrocery(dish: nil)
        env.addSpecificIngredientsToGrocery(recipe: recipe, items: recipe.ingredients.flatMap(\.items), servings: 4)
        XCTAssertEqual(env.groceryServings(for: recipe), 4)
    }

    func testChangingServingsRescalesInPlaceAndKeepsTicks() {
        let env = AppEnvironment()
        env.finishGrocery(dish: nil)
        env.addSpecificIngredientsToGrocery(recipe: recipe, items: recipe.ingredients.flatMap(\.items), servings: 2)
        let ticked = env.groceryItems.first { $0.ingredientName.contains("garlic") }!
        env.toggleGroceryItemLocal(id: ticked.id)

        env.setGroceryServings(recipe: recipe, to: 6)

        XCTAssertEqual(env.groceryItems.count, 2, "never doubled")
        XCTAssertEqual(env.groceryServings(for: recipe), 6)
        XCTAssertTrue(env.groceryItems.contains { $0.ingredientName.contains("600") })
        let garlic = env.groceryItems.first { $0.id == ticked.id }
        XCTAssertEqual(garlic?.checked, true, "ticks survive a servings change")
        XCTAssertTrue(garlic?.ingredientName.contains("6") == true)
    }
}

// MARK: - Swiggy offers on cart lines

final class CartOfferTests: XCTestCase {
    private func line(mrp: Double, price: Double) -> SwiggyBridgeClient.CartLine {
        SwiggyBridgeClient.CartLine(query: "banana", spinId: "s", skuId: "k", name: "Poovan Banana",
                                    variant: "500 g", need: nil, packAmount: nil, packUnit: nil,
                                    needAmount: nil, quantity: 1, maxQuantity: nil, price: price,
                                    mrp: mrp, imageUrl: nil)
    }

    func testPercentOffMatchesSwiggy() {
        XCTAssertEqual(InstamartCartSheet.percentOff(line(mrp: 63, price: 46)), 27)   // Swiggy shows 27% OFF
        XCTAssertEqual(InstamartCartSheet.percentOff(line(mrp: 218, price: 120)), 45)
    }

    func testNoBadgeWithoutAnOffer() {
        XCTAssertNil(InstamartCartSheet.percentOff(line(mrp: 27, price: 27)))
        XCTAssertNil(InstamartCartSheet.percentOff(line(mrp: 0, price: 0)))
        XCTAssertNil(InstamartCartSheet.percentOff(line(mrp: 1000, price: 996)))       // under 1%
    }
}

final class RecipeAmountsAndNamesTests: XCTestCase {
    /// "gram flour (besan)" became "besan (besan)". The echo goes; a bracket that adds something stays.
    func testIndianNameInBracketsIsNotRepeated() {
        XCTAssertEqual(IndianIngredientNames.apply("Make a batter of gram flour (besan) and water."),
                       "Make a batter of besan and pani.")
        XCTAssertEqual(IndianIngredientNames.apply("1 cup chickpea flour (Besan)"), "1 cup besan")
        XCTAssertEqual(IndianIngredientNames.apply("besan (sifted)"), "besan (sifted)")
    }

    func testEverydayStaplesInSteps() {
        XCTAssertEqual(IndianIngredientNames.apply("Heat oil, add salt and a pinch of sugar."),
                       "Heat tel, add namak and a pinch of cheeni.")
        XCTAssertEqual(IndianIngredientNames.apply("Serve with paneer butter masala and fried rice."),
                       "Serve with paneer butter masala and fried rice.")
        XCTAssertEqual(IndianIngredientNames.apply("2 tbsp olive oil"), "2 tbsp olive oil")
    }

    /// A recipe that never says how much: servings can't change it, and the page says so.
    func testRowsWithoutAmount() {
        XCTAssertEqual(IngredientListFormat.rowsWithoutAmount(["rajma", "rice", "salt"]), 3)
        XCTAssertEqual(IngredientListFormat.rowsWithoutAmount(["1 cup rajma", "salt", "Garlic — 4 cloves"]), 1)
        XCTAssertTrue(IngredientListFormat.hasAmount("6 to 8 garlic cloves"))
        XCTAssertFalse(IngredientListFormat.hasAmount("coriander to garnish"))
    }
}

final class WebRecipeStepsTests: XCTestCase {
    private func recipe(_ instructions: String) -> Recipe? {
        let block = """
        {"@context":"https://schema.org","@type":"Recipe","name":"Aloo Paratha",
         "recipeIngredient":["2 cups wheat flour","3 potatoes"],
         "recipeInstructions":\(instructions)}
        """
        return WebRecipeParser.recipe(blocks: [block], pageURL: URL(string: "https://example.com/aloo")!, ownerId: "me")
    }

    func testSectionNamesTravelWithTheirSteps() {
        let r = recipe("""
        [{"@type":"HowToSection","name":"Preparation","itemListElement":[
            {"@type":"HowToStep","text":"Boil the potatoes."},{"@type":"HowToStep","text":"Make the dough."}]},
         {"@type":"HowToSection","name":"Frying","itemListElement":[
            {"@type":"HowToStep","text":"Heat the tawa."}]}]
        """)
        XCTAssertEqual(r?.directions.map(\.text), ["Boil the potatoes.", "Make the dough.", "Heat the tawa."])
        XCTAssertEqual(r?.directions.map(\.section), ["Preparation", "Preparation", "Frying"])
    }

    func testOneSectionOrNoneGivesNoHeadings() {
        let one = recipe("""
        [{"@type":"HowToSection","name":"Instructions","itemListElement":[
            {"@type":"HowToStep","text":"Boil the potatoes."},{"@type":"HowToStep","text":"Make the dough."}]}]
        """)
        XCTAssertEqual(one?.directions.compactMap(\.section), [])
        let flat = recipe(#"[{"@type":"HowToStep","text":"Boil the potatoes."}]"#)
        XCTAssertEqual(flat?.directions.first?.section, nil)
    }

    func testOldSavedStepsDecodeWithoutSection() throws {
        let step = try JSONDecoder().decode(DirectionStep.self, from: Data(#"{"stepIndex":1,"text":"Boil."}"#.utf8))
        XCTAssertNil(step.section)
    }
}

@MainActor
final class RecipeLanguageTests: XCTestCase {
    private func recipe() -> Recipe {
        Recipe(id: "r1", ownerId: "me", title: "Jeera rice", description: "Quick rice",
               prepTime: nil, cookTime: nil, servings: 2,
               ingredients: [IngredientGroup(groupName: nil, items: ["1 cup rice", "1 tsp cumin"])],
               directions: [DirectionStep(stepIndex: 1, text: "Cook the rice.")],
               thumbnailUrl: nil, ownerUsername: nil, sourceLanguage: nil, nutrition: nil, sourceUrl: nil)
    }

    func testHindiRecipeKeepsEnglishIngredientsForShopping() {
        let hindi = ["जीरा चावल", "झटपट चावल", "1 कप चावल", "1 छोटा चम्मच जीरा", "चावल पकाएं।"]
        let out = AppEnvironment.applyingTranslation(recipe(), translated: hindi, english: nil, target: .hindi)
        XCTAssertEqual(out.title, "जीरा चावल")
        XCTAssertEqual(out.ingredients[0].items, ["1 कप चावल", "1 छोटा चम्मच जीरा"])
        XCTAssertEqual(out.directions[0].text, "चावल पकाएं।")
        XCTAssertEqual(out.ingredientsForMatching[0].items, ["1 cup rice", "1 tsp cumin"])   // nutrition + shopping
        XCTAssertEqual(out.englishLine(for: "1 कप चावल"), "1 cup rice")
    }

    func testServerEnglishWinsForANonEnglishSource() {
        var spanish = recipe()
        spanish.ingredients = [IngredientGroup(groupName: nil, items: ["1 taza de arroz", "1 cdta comino"])]
        let out = AppEnvironment.applyingTranslation(spanish, translated: nil,
                                                     english: ["1 cup rice", "1 tsp cumin"], target: .tamil)
        XCTAssertEqual(out.englishIngredients?[0].items, ["1 cup rice", "1 tsp cumin"])
        XCTAssertEqual(out.ingredients, spanish.ingredients)          // no reply: shown as it came
    }

    func testWrongLengthReplyIsIgnoredAndEnglishNeedsNoCopy() {
        let english = AppEnvironment.applyingTranslation(recipe(), translated: ["only one"], english: nil, target: .english)
        XCTAssertEqual(english.title, "Jeera rice")
        XCTAssertNil(english.englishIngredients)
        XCTAssertNil(recipe().englishLine(for: "1 cup rice"))
    }

    func testHindiListMergesAndSortsByAisleInEnglish() {
        let rows = [
            GroceryItem(id: "a", ingredientName: "1 कप चावल", checked: false, recipeName: "राजमा चावल", englishName: "1 cup rice"),
            GroceryItem(id: "b", ingredientName: "2 कप चावल", checked: false, recipeName: "जीरा चावल", englishName: "2 cups rice"),
            GroceryItem(id: "c", ingredientName: "2 टमाटर", checked: false, recipeName: "राजमा चावल", englishName: "2 tomatoes"),
        ]
        let merged = GrocerySort.merged(rows)
        XCTAssertEqual(merged.count, 2)                                  // rice from both dishes is one row
        XCTAssertEqual(merged.first { $0.items.count == 2 }?.recipes.count, 2)
        let aisles = GrocerySort.groupedMerged(rows).map(\.aisle)
        XCTAssertFalse(aisles.contains(.other))                         // both found an aisle
    }

    func testSwiggyCartReadsTheAisleListInEnglish() {
        let rows = [
            GroceryItem(id: "a", ingredientName: "1 कप चावल", checked: false, recipeName: "राजमा चावल", englishName: "1 cup rice"),
            GroceryItem(id: "b", ingredientName: "2 टमाटर", checked: false, recipeName: "राजमा चावल", englishName: "2 tomatoes"),
            GroceryItem(id: "c", ingredientName: "2 कप चावल", checked: false, recipeName: "जीरा चावल", englishName: "2 cups rice"),
        ]
        let cart = GrocerySort.cartItems(rows)
        XCTAssertEqual(cart.count, 2)                                    // rice once, for both dishes
        XCTAssertTrue(cart.allSatisfy { $0.name.unicodeScalars.allSatisfy(\.isASCII) })   // Swiggy gets English
        XCTAssertEqual(cart.first { $0.name.contains("rice") }?.need, "3 cups")
        XCTAssertTrue(cart.first?.name.contains("tomato") == true)       // produce comes before pantry
    }

    func testIngredientsAreReadFromStepsWhenTheListIsEmpty() {
        var r = Recipe(id: "x", ownerId: "", title: "Caramelised onion toast", servings: 2, ingredients: [],
                       directions: ["Heat 1 tbsp butter in a pan and add 200g onion.",
                                    "Add 1 tsp sugar to the pan with the onion and butter.",
                                    "Toast 2 slices of bread in a tray for 5 minutes, then add cheese."]
                        .enumerated().map { DirectionStep(stepIndex: $0.offset + 1, text: $0.element) })
        let items = RecipeExtractor.withIngredientsFromSteps(r).ingredients.flatMap(\.items)
        XCTAssertEqual(items, ["1 tbsp butter", "200g onion", "1 tsp sugar", "2 slices bread", "cheese"])
        r.ingredients = [IngredientGroup(groupName: nil, items: ["butter"])]
        XCTAssertEqual(RecipeExtractor.withIngredientsFromSteps(r).ingredients.flatMap(\.items), ["butter"])  // a list is kept
    }

    func testStepBulletsAreDropped() {
        XCTAssertEqual(RecipeExtractor.clean("- पैन गरम करें और उसमें 1 प्याज डालें."), "पैन गरम करें और उसमें 1 प्याज डालें.")
        XCTAssertEqual(RecipeExtractor.clean("2. Heat the pan."), "Heat the pan.")
        XCTAssertEqual(RecipeExtractor.clean("2 eggs go in."), "2 eggs go in.")       // an amount is kept
    }

    // MARK: Library follows the recipe language

    private func libRecipe(_ title: String, _ items: [String], _ steps: [String]) -> Recipe {
        Recipe(id: "r1", ownerId: "me", title: title, servings: 2,
               ingredients: [IngredientGroup(groupName: nil, items: items)],
               directions: steps.enumerated().map { DirectionStep(stepIndex: $0.offset + 1, text: $0.element) })
    }

    func testLibraryTranslationComesBackAfterARefresh() {
        let english = libRecipe("Onion toast", ["1 onion"], ["Fry the onion."])
        let hindi = libRecipe("प्याज टोस्ट", ["1 प्याज"], ["प्याज भूनें।"])
        let entry = LibraryTranslation(language: "hi", original: RecipeText(english), translated: RecipeText(hindi))
        // The server or catalog put the original back: the Hindi comes back, no network.
        let kept = LibraryLanguage.overlay([english], ["r1": entry])
        XCTAssertEqual(kept?.first?.title, "प्याज टोस्ट")
        XCTAssertNil(LibraryLanguage.overlay([hindi], ["r1": entry]))            // already Hindi: nothing to do
        XCTAssertTrue(LibraryLanguage.isDone(hindi, entry: entry, language: "hi"))
        XCTAssertFalse(LibraryLanguage.isDone(hindi, entry: entry, language: "en"))
        var old = entry
        old.version = nil                                                          // made by older rules
        XCTAssertFalse(LibraryLanguage.isDone(hindi, entry: old, language: "hi"))  // so it is redone once
    }

    func testLanguageSwitchStartsFromTheOriginalAndKeepsEdits() {
        let english = libRecipe("Onion toast", ["1 onion"], ["Fry the onion."])
        let hindi = libRecipe("प्याज टोस्ट", ["1 प्याज"], ["प्याज भूनें।"])
        let entry = LibraryTranslation(language: "hi", original: RecipeText(english), translated: RecipeText(hindi))
        XCTAssertEqual(LibraryLanguage.base(of: hindi, entry: entry).title, "Onion toast")   // Hindi -> Tamil starts from English
        var edited = hindi
        edited.title = "मेरा टोस्ट"
        XCTAssertEqual(LibraryLanguage.base(of: edited, entry: entry).title, "मेरा टोस्ट")    // an edit is the new original
        XCTAssertNil(LibraryLanguage.overlay([edited], ["r1": entry]))                        // and is never overwritten
    }

    func testOldImportsAreRepairedWithoutLosingText() {
        let long = String(repeating: "Stir gently and keep the heat low so nothing catches. ", count: 12)
        let broken = libRecipe("Onion toast", [], ["- Heat 1 tbsp butter in a pan and add 200g onion.", long])
        let fixed = LibraryLanguage.repaired(RecipeText(broken), on: broken)
        XCTAssertEqual(fixed.directions[0].text, "Heat 1 tbsp butter in a pan and add 200g onion.")   // bullet gone
        XCTAssertEqual(fixed.directions[1].text, long)                                               // never shortened
        XCTAssertEqual(fixed.ingredients.flatMap(\.items), ["1 tbsp butter", "200g onion"])           // read back from steps
        XCTAssertEqual(LibraryLanguage.repaired(fixed, on: broken), fixed)                           // once is enough
        let hindi = libRecipe("टोस्ट", [], ["पैन में 1 प्याज डालें।"])
        XCTAssertTrue(LibraryLanguage.repaired(RecipeText(hindi), on: hindi).ingredients.flatMap(\.items).isEmpty)    // no guessing in Hindi
    }

    func testOnlyTheOriginalTextLeavesThePhone() {
        let english = libRecipe("Onion toast", ["1 onion"], ["Fry the onion."])
        let hindi = libRecipe("प्याज टोस्ट", ["1 प्याज"], ["प्याज भूनें।"])
        let entry = LibraryTranslation(language: "hi", original: RecipeText(english), translated: RecipeText(hindi))
        XCTAssertEqual(LibraryLanguage.uploadCopy(hindi, entry: entry).title, "Onion toast")
        XCTAssertEqual(LibraryLanguage.uploadCopy(english, entry: nil).title, "Onion toast")
    }

    func testOnlyAMissingServerCountsAsUnreachable() {
        // These try the next server, or keep the reel and import it once a server is back.
        XCTAssertTrue(APIClient.serverUnreachable(URLError(.cannotConnectToHost)))
        XCTAssertTrue(APIClient.serverUnreachable(APIError.networkError(URLError(.timedOut))))
        XCTAssertTrue(APIClient.serverUnreachable(APIError.serverError("Server error (530)")))   // Cloudflare tunnel down
        XCTAssertTrue(APIClient.serverUnreachable(APIError.serverError("Server error (503)")))   // backup without yt-dlp
        // These are about the request itself: shown as a normal error.
        XCTAssertFalse(APIClient.serverUnreachable(APIError.serverError("Server error (500)")))
        XCTAssertFalse(APIClient.serverUnreachable(APIError.serverError("Server error (422)")))
        XCTAssertFalse(APIClient.serverUnreachable(APIError.notFound))
        XCTAssertFalse(APIClient.serverUnreachable(URLError(.badURL)))
    }

    func testTheSameReelSharedTwiceIsOneImport() {
        let key = Recipe.importKey("https://www.instagram.com/reel/DcX4bjdwnSf/?stkn=MW9kcXdhaW8")
        XCTAssertEqual(key, "ig:DcX4bjdwnSf")
        XCTAssertEqual(Recipe.importKey("https://instagram.com/reels/DcX4bjdwnSf"), key)
        XCTAssertEqual(Recipe.importKey("https://youtu.be/abc123?si=x"), Recipe.importKey("https://www.youtube.com/watch?v=abc123"))
        XCTAssertEqual(Recipe.importKey("https://www.youtube.com/shorts/abc123"), "yt:abc123")
        XCTAssertEqual(Recipe.importKey("https://www.indianhealthyrecipes.com/aloo-paratha/?utm=x"),
                       "indianhealthyrecipes.com/aloo-paratha")
        XCTAssertNotEqual(Recipe.importKey("https://www.instagram.com/reel/AAA/"), key)   // another reel
        XCTAssertNil(Recipe.importKey("cravecircle://import/reel/123x"))
    }

    func testGroceryShoppingNameIsEnglish() {
        var item = GroceryItem(id: "g", ingredientName: "1 कप चावल", checked: false)
        XCTAssertEqual(item.shoppingName, "1 कप चावल")
        item.englishName = "1 cup rice"
        XCTAssertEqual(item.shoppingName, "1 cup rice")
    }
}

final class WebTitleTests: XCTestCase {
    func testSearchEngineTitlesBecomeTheDish() {
        XCTAssertEqual(WebRecipeParser.dishTitle("Aloo Paratha Recipe | Potato Stuffed Paratha"), "Aloo Paratha")
        XCTAssertEqual(WebRecipeParser.dishTitle("Paneer Butter Masala Recipe"), "Paneer Butter Masala")
        XCTAssertEqual(WebRecipeParser.dishTitle("Chocolate Chip Cookies"), "Chocolate Chip Cookies")
        XCTAssertEqual(WebRecipeParser.dishTitle("Recipe"), "Recipe")                 // never empty
        XCTAssertEqual(WebRecipeParser.dishTitle("Recipe Box Cake | Site"), "Recipe Box Cake")
    }
}

final class TidyTextTests: XCTestCase {
    func testNestedBracketsFromFoodSites() {
        XCTAssertEqual(IngredientListFormat.tidyText("2 cups whole wheat flour ((240 grams) (atta))"),
                       "2 cups whole wheat flour (240 grams) (atta)")
        XCTAssertEqual(IngredientListFormat.tidyText("1 tablespoon oil ((optional, refer notes))"),
                       "1 tablespoon oil (optional, refer notes)")
        XCTAssertEqual(IngredientListFormat.tidyText("1 green chilli (chopped (optional))"),
                       "1 green chilli (chopped, optional)")
        XCTAssertEqual(IngredientListFormat.tidyText("water (as needed for kneading (I used ¾ cup + 2 tbsps))"),
                       "water (as needed for kneading, I used ¾ cup + 2 tbsps)")
        XCTAssertEqual(IngredientListFormat.tidyText("2 cups atta ((240 g) )"), "2 cups atta (240 g)")
        XCTAssertEqual(IngredientListFormat.tidyText("salt ( )"), "salt")
    }

    func testSpaceAfterCommaButNotInNumbers() {
        XCTAssertEqual(IngredientListFormat.tidyText("Add flour,oil and salt"), "Add flour, oil and salt")
        XCTAssertEqual(IngredientListFormat.tidyText("1,000 ml water, cold"), "1,000 ml water, cold")
        XCTAssertEqual(IngredientListFormat.tidyText("Plain step. No brackets"), "Plain step. No brackets")
    }
}

final class TranscriptStepTests: XCTestCase {
    private let dump = "Super delicious caramelized onion toast Just with onion cheese, in the toast taste Let's see how to make it Add butter in a pan Add onion after melting Now saute for 1 minute and add garlic Add onion butter and caramelize well Add milk now Add oregano and chilli flakes Mix well Now add cheese and mix well This will give a creamy texture Turn off the stove and add coriander leaves That's it, caramelized onion bread is ready Kids will also like this toast Try it"

    func testRawTranscriptGetsItsFullStopsBack() {
        let text = DirectionStepParser.pageText(dump)
        XCTAssertTrue(text.contains("Add butter in a pan. Add onion after melting. Now saute for 1 minute and add garlic."), text)
        XCTAssertTrue(text.hasSuffix("Try it."), text)
    }

    func testNamesAfterGlueWordsStayInTheSentence() {
        let long = Array(repeating: "stir it well and keep going", count: 7).joined(separator: " ")
        let text = DirectionStepParser.pageText(long + " then add Kashmiri chilli with Maggi masala Serve hot")
        XCTAssertTrue(text.contains("add Kashmiri chilli with Maggi masala. Serve hot."), text)
    }

    func testPunctuatedStepsAreLeftAlone() {
        let step = "Boil potatoes just until fork tender. To pressure cook, cook for 3 whistles."
        XCTAssertEqual(DirectionStepParser.pageText(step), step)
    }

    func testBuiltInOnionToastHasRealSteps() {
        let toast = Recipe.foodComRecipes.first { $0.id == "recipe-5ad6d086" }
        XCTAssertEqual(toast?.directions.count, 7)
        XCTAssertFalse(toast?.directions.contains { $0.text.contains("Arrange the bread") } ?? true)
    }
}

// MARK: - Sync and draft (backlog P0s fixed 2026-12-19)
@MainActor
final class DebouncedToggleWritesTests: XCTestCase {
    /// Waits until the writer has nothing pending (or gives up after a second).
    private func settle(_ writes: DebouncedToggleWrites) async {
        for _ in 0..<100 where !writes.pendingKeys.isEmpty {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func testRapidTapsSendOnlyTheFinalStateOnce() async {
        let writes = DebouncedToggleWrites(delay: .milliseconds(30))
        var following = false
        var sent: [Bool] = []
        for _ in 0..<5 {   // follow, unfollow, follow, unfollow, follow
            following.toggle()
            writes.schedule("chef", current: { following },
                            send: { value in sent.append(value); return true },
                            revert: { following = $0 })
        }
        await settle(writes)
        XCTAssertEqual(sent, [true], "five quick taps must reach the server as one final write")
        XCTAssertTrue(following)
    }

    func testRefusedWriteIsUndoneOnThePhone() async {
        let writes = DebouncedToggleWrites(delay: .milliseconds(10))
        var liked = true   // the user just tapped the heart
        writes.schedule("r1", current: { liked }, send: { _ in false }, revert: { liked = $0 })
        await settle(writes)
        XCTAssertFalse(liked, "the server refused, so the heart must go back to what the server has")
    }

    func testAcceptedWriteIsKept() async {
        let writes = DebouncedToggleWrites(delay: .milliseconds(10))
        var saved = true
        writes.schedule("r1", current: { saved }, send: { _ in true }, revert: { saved = $0 })
        await settle(writes)
        XCTAssertTrue(saved)
        XCTAssertTrue(writes.pendingKeys.isEmpty)
    }

    func testANewerTapWinsOverAnOlderFailedReply() async {
        let writes = DebouncedToggleWrites(delay: .milliseconds(10))
        var following = true
        // First write is slow and fails; meanwhile the user taps again.
        writes.schedule("chef", current: { following }, send: { _ in
            try? await Task.sleep(for: .milliseconds(60)); return false
        }, revert: { following = $0 })
        try? await Task.sleep(for: .milliseconds(25))   // first write is on its way
        following = false
        writes.schedule("chef", current: { following }, send: { _ in true }, revert: { following = $0 })
        await settle(writes)
        try? await Task.sleep(for: .milliseconds(80))   // let the old reply arrive
        XCTAssertFalse(following, "the old failed reply must not undo the newer tap")
    }

    func testPendingKeysCoverWaitingWrites() {
        let writes = DebouncedToggleWrites(delay: .seconds(5))
        writes.schedule("a", current: { true }, send: { _ in true }, revert: { _ in })
        XCTAssertEqual(writes.pendingKeys, ["a"])
    }
}

final class ToggleSetMergeTests: XCTestCase {
    /// 2026-12-26: unliked on the Simulator, the phone kept the heart and sent the like back.
    func testTheServerDecidesForSettledIds() {
        let result = ToggleSetMerge.merge(local: ["a", "b"], server: ["b", "c"], pending: [])
        XCTAssertEqual(result.merged, ["b", "c"], "'a' was removed on another device; 'c' was added there")
        XCTAssertTrue(result.resend.isEmpty, "never send an old like back")
    }

    func testAPendingUnlikeIsNotFlippedBackByTheServer() {
        // The user just un-hearted "b"; the server still has it because the write hasn't gone yet.
        let result = ToggleSetMerge.merge(local: ["a"], server: ["a", "b"], pending: ["b"])
        XCTAssertEqual(result.merged, ["a"], "a refresh must not re-light a heart the user just turned off")
        XCTAssertTrue(result.resend.isEmpty)
    }

    func testAPendingLikeIsKeptAndNotSentTwice() {
        let result = ToggleSetMerge.merge(local: ["a", "n"], server: ["a"], pending: ["n"])
        XCTAssertEqual(result.merged, ["a", "n"])
        XCTAssertTrue(result.resend.isEmpty, "the waiting write will send it; don't send a second copy")
    }
}

final class RecipeWizardDraftTests: XCTestCase {
    private func draft(title: String = "", ingredients: [String] = [""], steps: [String] = [""],
                       photo: String? = nil) -> RecipeWizardDraft {
        var recipe = Recipe.placeholderRecipes[0]
        recipe.title = title
        recipe.description = nil
        return RecipeWizardDraft(recipe: recipe, ingredientRows: ingredients, directionRows: steps,
                                 step: 0, photoFile: photo)
    }

    func testEmptyWizardIsBlankAndNotWorthKeeping() {
        XCTAssertTrue(draft().isBlank)
        XCTAssertTrue(draft(title: "   ", ingredients: [" "], steps: ["\n"]).isBlank)
    }

    func testAnythingTypedOrPickedIsKept() {
        XCTAssertFalse(draft(title: "Maggi").isBlank)
        XCTAssertFalse(draft(ingredients: ["2 eggs"]).isBlank)
        XCTAssertFalse(draft(steps: ["Boil water"]).isBlank)
        XCTAssertFalse(draft(photo: "wizard_draft_x.jpg").isBlank)
    }

    func testStoredDraftComesBackAndDiscardRemovesIt() async {
        let uid = "test-\(UUID().uuidString)"
        let kept = draft(title: "Paneer bhurji", ingredients: ["200 g paneer"], steps: ["Crumble the paneer"])
        RecipeWizardDraft.store(kept, userId: uid)
        var loaded: RecipeWizardDraft?
        for _ in 0..<100 where loaded == nil {   // the store writes in the background
            try? await Task.sleep(for: .milliseconds(10))
            loaded = RecipeWizardDraft.load(userId: uid)
        }
        XCTAssertEqual(loaded, kept, "closing the wizard by accident must not lose the recipe")
        RecipeWizardDraft.clear(userId: uid)
        XCTAssertNil(RecipeWizardDraft.load(userId: uid))
    }
}

final class ActivityFeedTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testLikesCloseTogetherShareOneRowAndUnlikeTakesTheDishOut() {
        var feed = ActivityFeed.liking("a", title: "Dal", in: [], now: t0)
        feed = ActivityFeed.liking("b", title: "Poha", in: feed, now: t0.addingTimeInterval(60))
        XCTAssertEqual(feed.count, 1)
        XCTAssertEqual(feed[0].message, "You liked 'Poha' and 1 other")
        let titles = ["a": "Dal", "b": "Poha"]
        feed = ActivityFeed.unliking("b", in: feed) { titles[$0] }
        XCTAssertEqual(feed[0].message, "You liked 'Dal'", "an unliked dish must leave the row")
        XCTAssertEqual(feed[0].recipeId, "a")
        feed = ActivityFeed.unliking("a", in: feed) { titles[$0] }
        XCTAssertTrue(feed.isEmpty, "nothing left to say: the row goes")
    }

    func testASeenRowIsNotBroughtBackAsUnread() {
        var feed = ActivityFeed.liking("a", title: "Dal", in: [], now: t0)
        feed[0].isRead = true
        let seenTime = feed[0].createdAt
        feed = ActivityFeed.liking("b", title: "Poha", in: feed, now: t0.addingTimeInterval(60))
        XCTAssertEqual(feed.count, 2, "a new like after the row was seen starts a new row")
        XCTAssertTrue(feed[1].isRead)
        XCTAssertEqual(feed[1].createdAt, seenTime)
    }

    func testARowThatOnlySharesTheTitleIsNeverMerged() {
        var other = CircleNotificationItem(title: "Liked Recipe", message: "Priya liked your recipe",
                                           timeAgo: "Just now", symbol: "person.fill", isRead: false,
                                           recipeId: "x", createdAt: t0)
        other.kind = "someone-liked-yours"
        let feed = ActivityFeed.liking("a", title: "Dal", in: [other], now: t0.addingTimeInterval(10))
        XCTAssertEqual(feed.count, 2)
        XCTAssertEqual(feed[1].message, "Priya liked your recipe")
    }

    func testLikesFarApartGetTheirOwnRows() {
        var feed = ActivityFeed.liking("a", title: "Dal", in: [], now: t0)
        feed = ActivityFeed.liking("b", title: "Poha", in: feed, now: t0.addingTimeInterval(ActivityFeed.likeWindow + 1))
        XCTAssertEqual(feed.count, 2)
    }

    func testBellIgnoresRequestsAlreadySeen() {
        let r1 = UUID(), r2 = UUID()
        let seen = ActivityFeed.seenRequestIds(ActivityFeed.seenRequestsValue(incomingRequestIds: [r1]))
        XCTAssertFalse(ActivityFeed.bellIsLit(hasUnread: false, incomingRequestIds: [r1], seenRequestIds: seen))
        XCTAssertTrue(ActivityFeed.bellIsLit(hasUnread: false, incomingRequestIds: [r1, r2], seenRequestIds: seen))
        XCTAssertTrue(ActivityFeed.bellIsLit(hasUnread: true, incomingRequestIds: [], seenRequestIds: seen))
    }

    func testTimeLabelComesFromTheRealTime() {
        let item = CircleNotificationItem(title: "x", message: "y", timeAgo: "Just now", symbol: "s",
                                          isRead: false, recipeId: nil, createdAt: t0)
        XCTAssertEqual(ActivityFeed.timeLabel(item, now: t0.addingTimeInterval(20)), "Just now")
        XCTAssertNotEqual(ActivityFeed.timeLabel(item, now: t0.addingTimeInterval(3 * 3600)), "Just now",
                          "a row from hours ago must not keep saying Just now")
    }

    func testShareNotificationsUseRealTimestampsAndDeduplicateBurstsAndLegacyCache() {
        let now = Date(timeIntervalSince1970: 1_766_250_000)
        let todayShare = now.addingTimeInterval(-30 * 60)              // 30 min ago
        let weekOldShare = now.addingTimeInterval(-7 * 24 * 3600)       // 7 days ago
        let monthOldShare = now.addingTimeInterval(-54 * 24 * 3600)     // ~2 months ago

        let gyoza = SharedRecipeRecord(
            id: "fd0b7cdb-0828-4df6-91a6-ca72b6a97eef",
            recipeId: "recipe-crispy-gyoza",
            fromUserId: "aditya-id",
            toUserId: "shreyasi-id",
            createdAt: todayShare,
            channel: "in-app",
            recipeTitle: "Crispy Lace-Skirt Vegetable Gyoza",
            fromName: "Aditya Gupta",
            fromUsername: "@adityagupta2646"
        )
        let rasam = SharedRecipeRecord(
            id: "0064fc90-edb7-4ca3-a3c0-34f656310628",
            recipeId: "recipe-rasam",
            fromUserId: "aditya-id",
            toUserId: "shreyasi-id",
            createdAt: weekOldShare,
            channel: "in-app",
            recipeTitle: "Traditional Rasam",
            fromName: "Aditya Gupta",
            fromUsername: "@adityagupta2646"
        )
        let wrapLatest = SharedRecipeRecord(
            id: "ad9d179b-deb9-4ef1-87f1-92d753b0d366",
            recipeId: "recipe-spicy-paneer-wrap",
            fromUserId: "aditya-id",
            toUserId: "shreyasi-id",
            createdAt: monthOldShare,
            channel: "in-app",
            recipeTitle: "Spicy Paneer Tikka Wrap",
            fromName: "Aditya Gupta",
            fromUsername: "@adityagupta2646"
        )
        // Accidental double-tap 0.7s earlier for the exact same wrap & sender/recipient
        let wrapBurstDup = SharedRecipeRecord(
            id: "53b0e9b2-1ae9-4991-aa8e-5542d2a2962f",
            recipeId: "recipe-spicy-paneer-wrap",
            fromUserId: "aditya-id",
            toUserId: "shreyasi-id",
            createdAt: monthOldShare.addingTimeInterval(-0.7),
            channel: "in-app",
            recipeTitle: "Spicy Paneer Tikka Wrap",
            fromName: "Aditya Gupta",
            fromUsername: "@adityagupta2646"
        )

        // Simulate a buggy legacy cache with duplicate rows stamped as "Just now"
        let staleDuplicate1 = CircleNotificationItem(
            title: "Recipe shared with you",
            message: "Someone shared 'Spicy Paneer Tikka Wrap' with you",
            timeAgo: "Just now",
            symbol: "tray.and.arrow.down.fill",
            isRead: true,
            recipeId: "recipe-spicy-paneer-wrap",
            createdAt: now
        )
        let staleDuplicate2 = CircleNotificationItem(
            title: "Recipe shared with you",
            message: "Someone shared 'Spicy Paneer Tikka Wrap' with you",
            timeAgo: "Just now",
            symbol: "tray.and.arrow.down.fill",
            isRead: false,
            recipeId: "recipe-spicy-paneer-wrap",
            createdAt: now
        )

        let merged = ActivityFeed.reconcilingShareNotifications(
            shares: [gyoza, rasam, wrapLatest, wrapBurstDup],
            newlyReceivedIds: [gyoza.id, rasam.id],
            in: [staleDuplicate1, staleDuplicate2],
            recipientId: "shreyasi-id",
            titleForRecipe: { _ in nil },
            now: now
        )

        XCTAssertEqual(merged.count, 3, "4 DB rows (with 1 burst duplicate) + 2 stale rows must collapse to 3")
        XCTAssertEqual(merged.map(\.recipeId), ["recipe-crispy-gyoza", "recipe-rasam", "recipe-spicy-paneer-wrap"],
                       "newest share must sit at the top")
        XCTAssertEqual(merged[0].createdAt, todayShare)
        XCTAssertEqual(merged[1].createdAt, weekOldShare)
        XCTAssertEqual(merged[2].createdAt, monthOldShare)
        XCTAssertNotEqual(merged[1].timeAgo, "Just now")
        XCTAssertNotEqual(merged[2].timeAgo, "Just now")
        XCTAssertTrue(merged[2].isRead, "read flag preserved when collapsing duplicates")
        XCTAssertTrue(merged[2].message.contains("Aditya Gupta (@adityagupta2646)"))

        // Re-running with no newlyReceivedIds must not duplicate or revive cleared notifications
        let resynced = ActivityFeed.reconcilingShareNotifications(
            shares: [gyoza, rasam, wrapLatest, wrapBurstDup],
            newlyReceivedIds: [],
            in: [],
            recipientId: "shreyasi-id",
            titleForRecipe: { _ in nil },
            now: now
        )
        XCTAssertTrue(resynced.isEmpty, "Clear all stays cleared when no new shares arrived")
    }
}

final class CircleInviteTests: XCTestCase {
    func testContactMatchNeedsTheWholeName() {
        XCTAssertFalse(ContactMatch.isSamePerson(contactName: "Mom", creatorName: "Mom's Kitchen Diaries"),
                       "a short contact name must not match every creator containing it")
        XCTAssertFalse(ContactMatch.isSamePerson(contactName: "Priya", creatorName: "Priya Sharma"))
        XCTAssertTrue(ContactMatch.isSamePerson(contactName: "priya  SHARMA", creatorName: "Priya Sharma"))
        XCTAssertTrue(ContactMatch.isSamePerson(contactName: "Priya K. Sharma", creatorName: "Priya Sharma"))
        XCTAssertTrue(ContactMatch.isSamePerson(contactName: "Zoë Lee", creatorName: "Zoe Lee"))
        XCTAssertFalse(ContactMatch.isSamePerson(contactName: "", creatorName: ""))
    }

    func testInviteSaysWhoSentIt() {
        XCTAssertTrue(CircleInvite.message(inviterUsername: "@aditya").hasSuffix("@aditya"))
        XCTAssertFalse(CircleInvite.message(inviterUsername: nil).contains("@"))
        XCTAssertFalse(CircleInvite.message(inviterUsername: "Guest").contains("@"))
    }
}

final class VideoFileTests: XCTestCase {
    func testPickedVideoKeepsItsOwnExtension() {
        XCTAssertEqual(VideoFile.tempExtension(for: URL(fileURLWithPath: "/x/clip.MP4")), "mp4")
        XCTAssertEqual(VideoFile.tempExtension(for: URL(fileURLWithPath: "/x/IMG_1.HEVC")), "hevc")
        XCTAssertEqual(VideoFile.tempExtension(for: URL(fileURLWithPath: "/x/noext")), "mov")
    }
}

final class OnboardingCarryOverTests: XCTestCase {
    func testAnswersGoUpOnlyToAnEmptyProfile() {
        var answers = OnboardingAnswers()
        XCTAssertFalse(answers.shouldUpload(profileCuisines: [], profileGoals: [], profileSources: []),
                       "nothing answered, nothing to send")
        answers.cuisines = ["north-indian"]
        answers.goals = [.quick]
        XCTAssertTrue(answers.shouldUpload(profileCuisines: [], profileGoals: [], profileSources: []))
        XCTAssertFalse(answers.shouldUpload(profileCuisines: ["italian"], profileGoals: [], profileSources: []),
                       "answers from another phone are never overwritten")
    }
}

final class OwnerCallsTests: XCTestCase {
    func testGuestsAlwaysSignInToLikeOrComment() {
        XCTAssertTrue(AppEnvironment.GuestPromptReason.like.alwaysNeedsAccount)
        XCTAssertTrue(AppEnvironment.GuestPromptReason.comment.alwaysNeedsAccount)
        XCTAssertFalse(AppEnvironment.GuestPromptReason.save.alwaysNeedsAccount)
    }

    func testOnlyAStudioUploadCanBePublished() {
        var recipe = Recipe.placeholderRecipes[0]
        recipe.sourceUrl = Recipe.videoImportSource(reelLink: nil, studioUpload: true, id: "r1")
        XCTAssertFalse(recipe.staysOnThisPhone, "a creator's own clip from Studio can be published")
        recipe.sourceUrl = Recipe.videoImportSource(reelLink: nil, studioUpload: false, id: "r1")
        XCTAssertTrue(recipe.staysOnThisPhone, "a video picked outside Studio may be someone else's reel")
        recipe.sourceUrl = Recipe.videoImportSource(reelLink: "https://www.instagram.com/reel/abc", studioUpload: true, id: "r1")
        XCTAssertTrue(recipe.staysOnThisPhone, "a link is never a Studio upload")
    }
}

final class GuestImportAllowanceTests: XCTestCase {
    func testAGuestGetsFiveImportsThenSignsIn() {
        XCTAssertEqual(GuestImportAllowance.limit, 5)
        XCTAssertTrue(GuestImportAllowance.canImport(used: 0))
        XCTAssertTrue(GuestImportAllowance.canImport(used: 4), "the 5th import is still free")
        XCTAssertFalse(GuestImportAllowance.canImport(used: 5), "the 6th asks them to sign in")
        XCTAssertEqual(GuestImportAllowance.remaining(used: 7), 0)
    }
}

final class SwiggyCartPeekTests: XCTestCase {
    func testDemoModePeekNeverRebuildsCachedCart() throws {
        let json = Data(#"{"spinIds":[],"count":0,"demo":true}"#.utf8)
        let peek = try JSONDecoder().decode(SwiggyBridgeClient.CartPeek.self, from: json)
        XCTAssertTrue(peek.isDemo)
        XCTAssertFalse(peek.needsRebuild(for: ["spin-1", "spin-2"]),
                       "demo bridge always returns spinIds=[]; keep the cached demo cart")
    }

    func testLiveModePeekRebuildsOnlyWhenLinesMissing() throws {
        let partial = try JSONDecoder().decode(
            SwiggyBridgeClient.CartPeek.self,
            from: Data(#"{"spinIds":["spin-1"],"count":1}"#.utf8)
        )
        XCTAssertFalse(partial.isDemo)
        XCTAssertTrue(partial.needsRebuild(for: ["spin-1", "spin-2"]))
        XCTAssertFalse(partial.needsRebuild(for: ["spin-1"]))
    }

    func test502WithBridgeErrorJsonSurfacesSwiggyReasonInsteadOfOffline() {
        let json = Data(#"{"error":"update_cart: All items in your cart are currently out of stock."}"#.utf8)
        let err = SwiggyBridgeClient.classifyError(statusCode: 502, data: json)
        guard case .server(let msg) = err else {
            return XCTFail("expected .server when bridge returned JSON error, got \(err)")
        }
        XCTAssertTrue(msg.contains("out of stock"))
    }

    /// Swiggy turning CraveCircle away is not "our server is offline" (2026-12-25).
    func testSwiggyRefusalIsToldAsSuch() {
        let now = Data(#"{"error":"Swiggy isn't accepting CraveCircle carts right now.","code":"swiggy_refused"}"#.utf8)
        guard case .swiggyRefused = SwiggyBridgeClient.classifyError(statusCode: 403, data: now) else { return XCTFail("new bridge") }
        let old = Data(#"{"error":"Swiggy MCP HTTP 403: <html lang=\"en\">"}"#.utf8)
        guard case .swiggyRefused = SwiggyBridgeClient.classifyError(statusCode: 502, data: old) else { return XCTFail("old bridge") }
        XCTAssertNil(SwiggyBridgeClient.BridgeError.swiggyRefused.retryDelay, "waiting won't help: no automatic retry")
        XCTAssertFalse(SwiggyBridgeClient.BridgeError.swiggyRefused.errorDescription?.contains("offline") ?? true)
    }

    func test502WithoutJsonFallsBackToOffline() {
        let html = Data("<html><body>502 Bad Gateway</body></html>".utf8)
        let err = SwiggyBridgeClient.classifyError(statusCode: 502, data: html)
        guard case .offline = err else {
            return XCTFail("expected .offline on HTML/empty 502, got \(err)")
        }
    }

    func testDecodesSavedAddressesReply() throws {
        let json = Data(#"{"addresses":[{"id":"a1","label":"HOME","addressLine":"Unnati Griham","isDefault":true},{"id":"a2","label":"","addressLine":"Excello Estancia","isDefault":false}],"selectedId":"a2"}"#.utf8)
        let reply = try JSONDecoder().decode(SwiggyBridgeClient.AddressesReply.self, from: json)
        XCTAssertEqual(reply.selectedId, "a2")
        XCTAssertEqual(reply.addresses.count, 2)
        XCTAssertEqual(reply.addresses[0].displayLabel, "HOME")
        XCTAssertEqual(reply.addresses[1].displayLabel, "Saved address")
    }
}

final class ReelURLValidationTests: XCTestCase {
    func testAcceptsInstagramShareAndReelLinks() {
        XCTAssertTrue(ReelURL.isValid("https://www.instagram.com/reel/ABC123/"))
        XCTAssertTrue(ReelURL.isValid("https://www.instagram.com/share/BAabcdef"))
        XCTAssertTrue(ReelURL.isValid("https://www.instagram.com/share/reel/ABC123"))
        XCTAssertFalse(ReelURL.isValid("https://example.com/pasta"))
    }
}

final class SharedRecipeAttributionTests: XCTestCase {
    func testDisplayPersonFormatsNameAndHandle() {
        XCTAssertEqual(SharedRecipeRecord.displayPerson(name: "Aditya Gupta", username: "aditya"), "Aditya Gupta (@aditya)")
        XCTAssertEqual(SharedRecipeRecord.displayPerson(name: "Aditya", username: "@aditya"), "@aditya")
        XCTAssertEqual(SharedRecipeRecord.displayPerson(name: nil, username: "shreyasi"), "@shreyasi")
        XCTAssertEqual(SharedRecipeRecord.displayPerson(name: "Shreyasi", username: nil), "Shreyasi")
        XCTAssertNil(SharedRecipeRecord.displayPerson(name: nil, username: nil))
    }

    func testDecodesLegacyShareRowsWithoutSenderFields() throws {
        let json = Data(#"{"id":"s1","recipeId":"r1","fromUserId":"u1","toUserId":"u2","createdAt":0,"channel":"in-app","recipeTitle":"Pasta"}"#.utf8)
        let record = try JSONDecoder().decode(SharedRecipeRecord.self, from: json)
        XCTAssertEqual(record.id, "s1")
        XCTAssertNil(record.senderDisplay)
    }
}

final class BlankIngredientSanitizationTests: XCTestCase {
    func testDropsEmptyParentheticalAndBulletOnlyIngredients() throws {
        let json = Data(#"{"groupName":"Dough","items":["","   ","\u200B","()","(For the cookie)","•","—","- 2.5 cups flour (360 g)","1 egg"]}"#.utf8)
        let group = try JSONDecoder().decode(IngredientGroup.self, from: json)
        XCTAssertEqual(group.items, ["2.5 cups flour (360 g)", "1 egg"])
    }

    func testEditorEmptyDraftPreservesBlankRowWhileDisplayCheckRejectsIt() {
        let draft = IngredientGroup.emptyDraft()
        XCTAssertEqual(draft.items, [""])
        XCTAssertFalse(IngredientListFormat.isDisplayableIngredient(""))
        XCTAssertFalse(IngredientListFormat.isDisplayableIngredient("(Optional)"))
        XCTAssertFalse(IngredientListFormat.isDisplayableIngredient("•"))
        XCTAssertTrue(IngredientListFormat.isDisplayableIngredient("250 g melted butter"))
        XCTAssertTrue(IngredientListFormat.isDisplayableIngredient("1 प्याज"))
    }

    func testSanitizedGroceryItemsFiltersBlankRows() {
        let items = [
            GroceryItem(id: "1", ingredientName: "", checked: false, recipeName: "Cookie Pita"),
            GroceryItem(id: "2", ingredientName: "(For the cookie pita)", checked: false, recipeName: "Cookie Pita"),
            GroceryItem(id: "3", ingredientName: " \u{200B} ", checked: false, recipeName: "Cookie Pita"),
            GroceryItem(id: "4", ingredientName: "2.5 cups of flour (360 g)", checked: false, recipeName: "Cookie Pita")
        ]
        let cleaned = AppEnvironment.sanitizedGroceryItems(items)
        XCTAssertEqual(cleaned.map(\.id), ["4"])
    }
}

final class RecipeWebSearchTests: XCTestCase {
    private func q(_ query: String?) -> String? {
        URLComponents(url: RecipeWebSearch.url(for: query), resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "q" }?.value
    }

    func testTheDishTypedIsWhatGoogleSearches() {
        XCTAssertEqual(q("  jalebi "), "jalebi recipe")
        XCTAssertEqual(q("Paneer   butter masala"), "Paneer butter masala recipe")
        XCTAssertEqual(q("जलेबी"), "जलेबी recipe")
        XCTAssertTrue(WebRecipeParser.isSearchHost(RecipeWebSearch.url(for: "jalebi")))
    }

    func testRecipeIsNotSaidTwice() {
        XCTAssertEqual(q("Jalebi Recipe"), "Jalebi Recipe")
        XCTAssertEqual(q("how to make jalebi"), "how to make jalebi")
    }

    func testSpecialCharactersStayInTheSearch() {
        XCTAssertEqual(q("mac & cheese"), "mac & cheese recipe")
        XCTAssertTrue(RecipeWebSearch.url(for: "rice + dal?").absoluteString.contains("%2B"))
    }

    func testNothingTypedOpensGooglesFrontPage() {
        for empty in [nil, "", "  ", "a"] as [String?] {
            XCTAssertEqual(RecipeWebSearch.url(for: empty), RecipeWebSearch.home)
        }
        XCTAssertNil(RecipeWebSearch.dish(" "))
    }
}

final class WebImportGuideTests: XCTestCase {
    private func step(_ url: String, recipe: Bool = false, read: Bool = false, video: Bool = false) -> WebImportGuide {
        WebImportGuide.step(url: URL(string: url), hasRecipe: recipe, pageRead: read, tappedVideo: video)
    }

    func testEachPageSaysWhatToDoNext() {
        XCTAssertEqual(step("https://www.google.com/"), .search)
        XCTAssertEqual(step("https://www.google.com/search?q=jalebi+recipe"), .pickWebsite)
        XCTAssertEqual(step("https://www.google.com/search?q=jalebi+recipe", video: true), .thatWasVideo)
        XCTAssertEqual(step("https://www.google.com/sorry/index?continue=x"), .robotCheck)
        XCTAssertEqual(step("https://food.example/jalebi"), .looking)
        XCTAssertEqual(WebImportGuide.step(url: URL(string: "https://www.google.com/url?q=x"), hasRecipe: false, pageRead: false,
                                           tappedVideo: false, opening: true), .opening, "not \"Search for a dish\" over a recipe page")
        XCTAssertEqual(WebImportGuide.step(url: URL(string: "https://food.example/"), hasRecipe: false, pageRead: false,
                                           tappedVideo: false, failed: true), .unreachable)
        XCTAssertEqual(step("https://food.example/jalebi", read: true), .noRecipe)
        XCTAssertEqual(step("https://food.example/jalebi", recipe: true, read: true), .found)
    }

    func testVideoSitesAreKnownAndFoodSitesAreNot() throws {
        for site in ["https://www.youtube.com/watch?v=1", "https://m.youtube.com/shorts/1", "https://youtu.be/1",
                     "https://www.instagram.com/reel/1/"] {
            XCTAssertTrue(WebImportGuide.isVideoSite(try XCTUnwrap(URL(string: site))), site)
        }
        for site in ["https://www.indianhealthyrecipes.com/jalebi/", "https://notyoutube.com/x", "https://www.google.com/search?q=youtube.com"] {
            XCTAssertFalse(WebImportGuide.isVideoSite(try XCTUnwrap(URL(string: site))), site)
        }
    }
}

/// An import must never freeze the screen. With SWIFT_APPROACHABLE_CONCURRENCY on, a plain
/// `static func … async` runs on its caller's thread, and imports are started from the main
/// thread: reading audio, video frames and text there froze the app for seconds (2026-12-21).
@MainActor
final class ImportKeepsScreenFreeTests: XCTestCase {
    private static let limit = Duration.milliseconds(250)

    /// Work done on the main thread stalls it every time; a busy Mac only now and then (0.41 s once,
    /// 2026-12-21). So a stall counts only when three runs in a row show it. The limit is unchanged.
    private func longestStall(_ work: @MainActor () async -> Void) async -> Duration {
        var best = await stallOnce(work)
        for _ in 0..<2 where best >= Self.limit { best = min(best, await stallOnce(work)) }
        return best
    }

    /// Longest time the main thread could not answer while `work` ran.
    private func stallOnce(_ work: @MainActor () async -> Void) async -> Duration {
        let clock = ContinuousClock()
        var worst = Duration.zero
        let beat = Task { @MainActor in
            var last = clock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
                let now = clock.now
                worst = max(worst, last.duration(to: now))
                last = now
            }
        }
        try? await Task.sleep(for: .milliseconds(30))
        await work()
        try? await Task.sleep(for: .milliseconds(30))
        beat.cancel()
        return worst
    }

    private func recipePhoto() -> UIImage {
        let text = (1...40).map { "\($0) cups of flour, mix and bake for \($0) minutes" }.joined(separator: "\n")
        return UIGraphicsImageRenderer(size: CGSize(width: 1500, height: 2600)).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 1500, height: 2600))
            (text as NSString).draw(in: CGRect(x: 40, y: 40, width: 1420, height: 2500),
                                    withAttributes: [.font: UIFont.systemFont(ofSize: 44)])
        }
    }

    private func longAudio() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stall-\(UUID().uuidString).caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480_000))
        buffer.frameLength = 480_000
        for _ in 0..<20 { try file.write(from: buffer) }   // 200 s, longer than the 90 s cap
        return url
    }

    func testBuildingTheRecipeLeavesTheScreenFree() async {
        let steps = (1...400).map { "Add \($0) g onion and cook for \($0) minutes, then stir in 2 tbsp butter." }.joined(separator: "\n")
        let stall = await longestStall {
            _ = await RecipeExtractor.extract(transcript: steps, caption: steps, ownerId: "", sourceLanguage: nil, onScreenText: steps)
        }
        print("STALL extract \(stall)")
        XCTAssertLessThan(stall, Self.limit)
    }

    func testReadingAPhotoLeavesTheScreenFree() async {
        let photo = recipePhoto()
        let stall = await longestStall { _ = await PhotoTextOCR.recognize(photo) }
        print("STALL photo \(stall)")
        XCTAssertLessThan(stall, Self.limit)
    }

    func testSavingPhotosLeavesTheScreenFree() async {
        let photos = Array(repeating: recipePhoto(), count: 6)
        let names = (0..<6).map { "stall-test-\($0).jpg" }
        var saved: [String] = []
        let stall = await longestStall { saved = await ImportPhotos.save(photos, as: names) }
        names.forEach { LocalStore.remove($0) }
        print("STALL save photos \(stall)")
        XCTAssertEqual(saved, names)
        XCTAssertLessThan(stall, Self.limit)
    }

    /// Also proves a failed listen comes back instead of waiting for ever.
    func testListeningLeavesTheScreenFree() async throws {
        let audio = try longAudio()
        defer { try? FileManager.default.removeItem(at: audio) }
        let stall = await longestStall { _ = try? await OnDeviceTranscriber.transcribe(url: audio, localeID: "xx-XX") }
        print("STALL listen \(stall)")
        XCTAssertLessThan(stall, Self.limit)
    }

    func testReadingTheCaptionsLanguageLeavesTheScreenFree() async {
        var locale = ""
        let stall = await longestStall { locale = await SpokenLanguage.speechLocale(forHint: "Mix the flour and butter, then bake for twelve minutes") }
        print("STALL language \(stall)")
        XCTAssertEqual(locale, "en-US")
        XCTAssertLessThan(stall, Self.limit)
    }

    func testAddingARecipeToABigLibraryLeavesTheScreenFree() async {
        let env = AppEnvironment()
        env.recipes = (0..<2_000).map { i in
            makeRecipe(id: "big-\(i)", title: "Dish \(i) curry", ingredients: ["200g paneer", "2 onions", "1 tsp salt", "1 tbsp oil"])
        }
        try? await Task.sleep(for: .seconds(1))
        let stall = await longestStall { env.recipes.insert(Recipe.placeholderRecipes[0], at: 0) }
        print("STALL insert \(stall)")
        XCTAssertLessThan(stall, Self.limit)
    }

    func testARealFreezeIsStillCaught() async {
        let stall = await longestStall { usleep(400_000) }   // on the main thread
        XCTAssertGreaterThan(stall, Self.limit)
    }
}

/// The nutrition numbers, checked against figures worked out by hand from IFCT 2017 / USDA.
final class NutritionAccuracyTests: XCTestCase {
    private func whole(_ line: String) -> RecipeNutrition {
        var r = makeRecipe(title: "x", ingredients: [line]); r.servings = 1
        return NutritionEstimator.estimate(for: r)
    }

    func testTheFoodTableIsReadable() { XCTAssertTrue(FoodTable.isWellFormed) }

    func testAWordInsideAnotherWordIsNotThatFood() {
        XCTAssertLessThan(whole("100 g eggplant").calories, 40)            // was egg: 155
        XCTAssertLessThan(whole("2 boiled potatoes").calories, 300)         // "boiled" holds "oil"
        XCTAssertGreaterThan(whole("100 g peanut butter").proteinG, 20)     // was butter: 1
        XCTAssertLessThan(whole("1 tbsp fish sauce").calories, 15)
        XCTAssertLessThan(whole("1 cup chicken stock").calories, 30)
        XCTAssertLessThan(whole("100 g green beans").calories, 45)
    }

    func testRiceAndDalAreWeighedRaw() {
        XCTAssertEqual(whole("100 g basmati rice").calories, 356, accuracy: 10)     // was 130
        XCTAssertEqual(whole("100 g toor dal").proteinG, 23, accuracy: 2)           // was 9
        XCTAssertEqual(whole("100 g cooked rice").calories, 130, accuracy: 8)
        XCTAssertEqual(whole("1 cup cooked rice").calories, 208, accuracy: 15)
        XCTAssertEqual(whole("100 g pasta").calories, 365, accuracy: 10)
        XCTAssertGreaterThan(whole("1 cup chickpeas, soaked overnight").calories, 650)
        XCTAssertLessThan(whole("1 can chickpeas").calories, 420)
    }

    func testAmountsAreReadAsWritten() throws {
        func g(_ line: String) throws -> Double { try XCTUnwrap(NutritionEstimator.parse(line)?.grams, line) }
        XCTAssertEqual(try g("1½ cups sugar"), 300, accuracy: 1)            // was half a cup
        XCTAssertEqual(try g("1 1/2 cups sugar"), 300, accuracy: 1)
        XCTAssertEqual(try g("1/4 cup sugar"), 50, accuracy: 1)
        XCTAssertEqual(try g("2-3 tbsp butter"), 35, accuracy: 2)
        XCTAssertEqual(try g("2 (400 g) cans tomatoes"), 800, accuracy: 1)
        XCTAssertEqual(try g("2 x 400g tins tomatoes"), 800, accuracy: 1)
        XCTAssertEqual(try g("1-inch piece ginger"), 6, accuracy: 1)
        XCTAssertEqual(try g("4 cloves garlic"), 16, accuracy: 1)
        XCTAssertLessThan(try g("4 cloves"), 1)                             // the spice
        XCTAssertLessThan(try g("2 cups oil for deep frying"), 80)          // most stays in the pan
        XCTAssertEqual(try g("500 g paneer, cut in 1 inch cubes"), 500, accuracy: 1)
    }

    /// Navratan Korma: the vegetables and the nuts were dropped, so it showed only the paneer.
    func testNavratanKormaCountsEveryIngredient() throws {
        var r = makeRecipe(title: "Navratan Korma", ingredients: [
            "1 cup mixed vegetables (carrots, beans, peas, cauliflower)", "100g paneer, cubed", "1/4 cup mixed nuts and raisins"])
        r.servings = 4
        let n = NutritionEstimator.estimate(for: r)
        XCTAssertNil(n.uncounted)
        XCTAssertEqual(n.breakdown?.count, 3)
        XCTAssertEqual(n.calories, 127, accuracy: 12)                       // was 66
        XCTAssertEqual(n.calories, n.carbsG * 4 + n.proteinG * 4 + n.fatG * 9, accuracy: 25)
    }

    func testWhatCannotBeCountedIsSaid() {
        let n = whole("1 cup mystery ingredient")
        XCTAssertEqual(n.calories, 0)
        XCTAssertEqual(n.uncounted?.count, 1)
    }
}

/// A recipe shown in Hindi is counted and checked from its English ingredients.
final class HindiRecipeTests: XCTestCase {
    private func hindi() -> Recipe {
        var r = makeRecipe(title: "मूंगफली चाट", ingredients: ["200 ग्राम मूंगफली", "2 अंडे"])
        r.servings = 2
        r.englishIngredients = [IngredientGroup(groupName: nil, items: ["200 g peanuts", "2 eggs"])]
        return r
    }

    func testNutritionIsTheSameInHindiAndNamedInHindi() throws {
        var english = makeRecipe(title: "Peanut chaat", ingredients: ["200 g peanuts", "2 eggs"]); english.servings = 2
        let h = NutritionEstimator.estimate(for: hindi()), e = NutritionEstimator.estimate(for: english)
        XCTAssertEqual(h.calories, e.calories)
        XCTAssertEqual(h.proteinG, e.proteinG)
        XCTAssertTrue(try XCTUnwrap(h.breakdown).contains { $0.name.contains("मूंगफली") })
    }

    func testAllergyWarningsWorkInHindi() {
        var profile = HealthProfile()
        profile.allergens = [.peanuts, .eggs]
        let flags = HealthCheck.flags(for: hindi(), profile: profile).map(\.text)
        XCTAssertTrue(flags.contains("Contains peanuts"), "a person with a peanut allergy must be warned in any language")
        XCTAssertTrue(flags.contains("Contains eggs"))
        XCTAssertEqual(HealthCheck.flaggedIngredients(for: hindi(), profile: profile).count, 2)
    }

    func testAMissingEnglishCopyIsNoticed() {
        XCTAssertFalse(hindi().needsEnglishIngredients)
        XCTAssertTrue(makeRecipe(title: "चाट", ingredients: ["200 ग्राम मूंगफली"]).needsEnglishIngredients)
        XCTAssertFalse(makeRecipe(title: "Chaat", ingredients: ["200 g peanuts", "1 jalapeño"]).needsEnglishIngredients)
    }
}

/// No imported recipe may show an empty box or a blank checklist row.
final class RecipeFinishTests: XCTestCase {
    private func messy() -> Recipe {
        var r = makeRecipe(title: "Dal", ingredients: ["x"])
        var good = IngredientGroup(groupName: "Main", items: ["1 cup dal"]); good.items = ["1 cup dal", "", " \u{200B}", "•", "2 onions"]
        var blank = IngredientGroup(groupName: "Tadka", items: []); blank.items = ["", "-"]
        r.ingredients = [good, blank]
        r.directions = ["Boil the dal.", "", "  ", "3.", "Step 4:", "\u{200B}", "Add the onions."].enumerated()
            .map { DirectionStep(stepIndex: $0.offset + 1, text: $0.element) }
        return r
    }

    func testBlankLinesGroupsAndStepsAreGone() {
        let r = RecipeFinish.clean(messy())
        XCTAssertEqual(r.ingredients.map(\.items), [["1 cup dal", "2 onions"]])
        XCTAssertEqual(r.directions.map(\.text), ["Boil the dal.", "Add the onions."])
        XCTAssertEqual(r.directions.map(\.stepIndex), [1, 2])
    }

    func testTheEnglishCopyStaysInStep() {
        var r = messy()
        var e = r.ingredients
        e[0].items = ["1 cup lentils", "a", "b", "c", "2 onions EN"]; e[1].items = ["d", "e"]
        r.englishIngredients = e
        XCTAssertEqual(RecipeFinish.clean(r).englishIngredients?.map(\.items), [["1 cup lentils", "2 onions EN"]])
    }

    func testMissingIngredientsAreReadFromTheSteps() {
        var r = makeRecipe(title: "Toast", ingredients: ["x"]); r.ingredients = []
        r.directions = [DirectionStep(stepIndex: 1, text: "Heat 1 tbsp butter in a pan and add 200g onion.")]
        XCTAssertFalse(RecipeFinish.finish(r).ingredients.isEmpty)
    }

    func testEveryImportHasNoBlankRow() async {
        for text in ["", "• \n - \n\n", "Dal tadka\n200g dal\n1 onion\n\nBoil the dal.\n\n\nFry the onion.", "🔥🔥🔥\n#food #reel\nAdd 2 tbsp oil and fry 100g paneer"] {
            let r = await RecipeExtractor.extract(transcript: text, caption: nil, ownerId: "", sourceLanguage: nil)
            XCTAssertTrue(r.ingredients.allSatisfy { !$0.items.isEmpty && $0.items.allSatisfy(IngredientListFormat.isDisplayableIngredient) }, text)
            XCTAssertTrue(r.directions.allSatisfy { RecipeFinish.isRealStep($0.text) }, text)
        }
    }

    func testFoodsUsedInTheStepsAreNotForgotten() {
        var r = makeRecipe(title: "Caramelised onion toast", ingredients: ["1 onion", "1 tbsp butter"])
        r.directions = ["Heat the butter and fry the onions.", "Spread on the bread and add cheese.", "Serve with rice."].enumerated()
            .map { DirectionStep(stepIndex: $0.offset + 1, text: $0.element) }
        let items = RecipeFinish.finish(r).ingredients.flatMap(\.items)
        XCTAssertTrue(items.contains("bread"), "a toast needs its bread")
        XCTAssertTrue(items.contains("cheese"))
        XCTAssertFalse(items.contains("rice"), "only served with it")
        XCTAssertEqual(items.filter { $0.contains("onion") }.count, 1)
        XCTAssertEqual(items.filter { $0.contains("butter") }.count, 1)
        XCTAssertEqual(RecipeFinish.finish(r, servingsKnown: true).ingredients.flatMap(\.items).count, 2, "a website's list is left alone")
    }

    func testServingsComeFromTheSource() {
        XCTAssertEqual(RecipeFinish.statedServings(in: "Best dal ever! Serves 4"), 4)
        XCTAssertEqual(RecipeFinish.statedServings(in: "Servings: 4-6"), 5)
        XCTAssertEqual(RecipeFinish.statedServings(in: "makes 3 servings"), 3)
        XCTAssertEqual(RecipeFinish.statedServings(in: "biryani for 6 people"), 6)
        XCTAssertNil(RecipeFinish.statedServings(in: "370 kcal per serving, 30 g protein"))
        XCTAssertNil(RecipeFinish.statedServings(in: "serving 200 g"))
        XCTAssertGreaterThan(RecipeFinish.likelyServings(makeRecipe(title: "Chicken", ingredients: ["1 kg chicken", "4 tbsp oil", "2 cups rice"])), 3)
    }

    func testAWebPageKeepsItsFractions() throws {
        let block = #"{"@type":"Recipe","name":"Dal","recipeIngredient":["&frac12; cup dal","&#189; tsp salt",""," "],"recipeInstructions":["","Boil."],"recipeYield":"4"}"#
        let r = try XCTUnwrap(WebRecipeParser.recipe(blocks: [block], pageURL: try XCTUnwrap(URL(string: "https://food.example/dal")), ownerId: "me"))
        XCTAssertEqual(r.ingredients.flatMap(\.items).count, 2)
        XCTAssertEqual(try XCTUnwrap(NutritionEstimator.parse("½ cup dal")).grams, 97.5, accuracy: 2)
        XCTAssertTrue(r.ingredients[0].items[0].contains("½") || r.ingredients[0].items[0].contains("1/2"))
        XCTAssertEqual(r.directions.count, 1)
        XCTAssertEqual(r.servings, 4)
    }
}

/// What the in-app browser reads from a real page, in a real web view.
@MainActor
final class WebPageReadingTests: XCTestCase, WKNavigationDelegate {
    private var loaded: CheckedContinuation<Void, Never>?
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated { loaded?.resume(); loaded = nil }
    }

    private func recipe(_ html: String) async throws -> Recipe? {
        let page = try XCTUnwrap(URL(string: "https://food.example/jalebi"))
        let view = WKWebView()
        view.navigationDelegate = self
        await withCheckedContinuation { loaded = $0; view.loadHTMLString(html, baseURL: page) }
        let read = WebImportModel.pageRead(from: try await view.evaluateJavaScript(WebImportModel.script))
        return WebRecipeParser.recipe(blocks: read.blocks, pageURL: page, ownerId: "me", pageImage: read.image)
    }

    func testARecipeBehindThousandsOfCommentsIsFound() async throws {
        let reviews = (0..<1500).map { "{\"@type\":\"Review\",\"reviewBody\":\"Lovely jalebi, made it twice this week \($0)\"}" }.joined(separator: ",")
        let block = "{\"@graph\":[{\"@type\":\"WebPage\",\"name\":\"x\"},{\"@type\":[\"Recipe\"],\"review\":[\(reviews)],\"name\":\"Jalebi\",\"recipeYield\":\"8\",\"recipeIngredient\":[\"1 cup maida\",\"1 squeeze bottle\"],\"recipeInstructions\":[{\"@type\":\"HowToStep\",\"text\":\"Mix\nwell.\"}]}]}"
        XCTAssertGreaterThan(block.count, 80_000)
        let r = try await recipe("<html><body><script type='application/ld+json'>\(block)</script></body></html>")
        XCTAssertEqual(r?.title, "Jalebi")
        XCTAssertEqual(r?.servings, 8)
        XCTAssertEqual(r?.ingredients.flatMap(\.items), ["1 cup maida"], "a bottle is not an ingredient")
        XCTAssertEqual(r?.directions.count, 1)
    }

    func testAnOlderSiteWithoutABlockIsRead() async throws {
        let r = try await recipe("""
        <html><body><div itemscope itemtype="https://schema.org/Recipe"><h1 itemprop="name">Jalebi</h1>
        <ul><li itemprop="recipeIngredient">1 cup maida</li><li itemprop="ingredients">2 cups sugar</li></ul>
        <span itemprop="recipeYield">4</span><div itemprop="recipeInstructions"><ol><li>Mix.</li><li>Fry.</li></ol></div></div></body></html>
        """)
        XCTAssertEqual(r?.ingredients.flatMap(\.items).count, 2)
        XCTAssertEqual(r?.directions.map(\.text), ["Mix.", "Fry."])
        XCTAssertEqual(r?.servings, 4)
    }

    func testAnArticleIsNotARecipe() async throws {
        let r = try await recipe("<html><body><script type='application/ld+json'>{\"@type\":\"Article\",\"name\":\"Best Recipe books\"}</script><p>Hi</p></body></html>")
        XCTAssertNil(r)
    }

    func testTheSamePageIsRecognised() {
        func page(_ id: String, _ url: String?, _ items: [String] = ["1 cup maida"]) -> Recipe {
            var r = makeRecipe(id: id, title: "Jalebi", ingredients: items); r.sourceUrl = url; return r
        }
        let mine = page("a", "https://www.food.example/jalebi/?utm_source=x")
        XCTAssertEqual(page("b", "https://food.example/jalebi").samePage(in: [mine])?.id, "a")
        XCTAssertNil(page("b", "https://food.example/imarti").samePage(in: [mine]))
        XCTAssertNil(page("b", nil).samePage(in: [mine]))
        XCTAssertNil(page("b", "https://food.example/jalebi").samePage(in: [page("a", "https://food.example/jalebi", [])]), "an empty copy may be saved again")
    }
}

/// The cookie reel from the screenshot (2026-12-21): "How to make" and a paragraph of steps were
/// checkboxes in the ingredient list, at 2,554 kcal "per serving".
final class StepsInTheIngredientListTests: XCTestCase {
    private func cookies() -> Recipe {
        var r = makeRecipe(title: "Hazelnut cookies", ingredients: ["x"])
        var group = IngredientGroup(groupName: nil, items: ["x"])
        group.items = ["2.5 cups of flour (360 g)", "1 cup brown sugar (160 g)", "1 finger less granulated sugar from 1 cup (100 g)",
                       "250 g melted butter", "1 egg", "1 egg yolk", "1 level teaspoon of baking soda", "1 pack of vanillin", "pinch of salt",
                       "1 tea glass of chocolate chips (100 g)", "5 scoops of hazelnut cream", "How to make",
                       "First of all, let's put the melted butter and sugar in a bowl and mix them well. Let's add the egg and egg yolk and continue mixing. Then, let's prepare a soft cookie dough by adding flour, baking soda, vanillin and salt. Finally, let's add the chocolate chips."]
        r.ingredients = [group]
        r.directions = [DirectionStep(stepIndex: 1, text: "Fill each ball with frozen hazelnut cream and bake at 180 degrees for 12 minutes.")]
        r.servings = 2
        r.sourceUrl = "https://www.instagram.com/reel/abc"
        return r
    }

    func testOnlyFoodIsLeftAndTheStepsMoveToTheSteps() {
        let r = RecipeFinish.finish(cookies())
        let items = r.ingredients.flatMap(\.items)
        XCTAssertEqual(Array(items.prefix(11)), Array(cookies().ingredients[0].items.prefix(11)), "every real ingredient stays")
        XCTAssertFalse(items.contains { $0.contains("How to make") || $0.contains("First of all") })
        XCTAssertEqual(r.directions.count, 5)
        XCTAssertTrue(r.directions[0].text.hasPrefix("First of all"))
        XCTAssertTrue(r.directions[4].text.contains("bake at 180"), "the steps it had come after")
        XCTAssertEqual(r.directions.map(\.stepIndex), [1, 2, 3, 4, 5])
    }

    func testAServingIsOnePlate() throws {
        XCTAssertGreaterThan(NutritionEstimator.estimate(for: cookies()).calories, 1_500)
        var fixed = cookies(); fixed.servings = try XCTUnwrap(RecipeFinish.correctedServings(cookies()))
        XCTAssertLessThan(NutritionEstimator.estimate(for: fixed).calories, 700)
        var typed = cookies(); typed.sourceUrl = nil
        XCTAssertNil(RecipeFinish.correctedServings(typed), "a number the person wrote is theirs")
    }

    func testARecipeAlreadySavedIsRepairedOnceAndStaysRepaired() {
        let once = LibraryLanguage.repaired(RecipeText(cookies()), on: cookies())
        XCTAssertFalse(once.ingredients.flatMap(\.items).contains("How to make"))
        XCTAssertEqual(LibraryLanguage.repaired(once, on: once.applied(to: cookies())), once)
        var typed = cookies(); typed.sourceUrl = nil
        XCTAssertEqual(LibraryLanguage.repaired(RecipeText(typed), on: typed).ingredients, typed.ingredients)
    }

    func testStepsAlreadyInTheMethodAreNotRepeated() {
        var r = makeRecipe(title: "Dal", ingredients: ["1 cup dal", "Add the dal to the pot and boil it", "Method"])
        r.directions = [DirectionStep(stepIndex: 1, text: "Add the dal to the pot and boil it for 20 minutes.")]
        let out = RecipeFinish.movingStepsOut(r)
        XCTAssertEqual(out.ingredients.flatMap(\.items), ["1 cup dal"])
        XCTAssertEqual(out.directions.count, 1)
    }

    func testHindiStepsMoveWithTheirEnglishCopy() {
        var r = makeRecipe(title: "दाल", ingredients: ["1 कप दाल", "बनाने की विधि", "दाल को 20 मिनट उबालें।"])
        r.englishIngredients = [IngredientGroup(groupName: nil, items: ["1 cup dal", "How to make", "Boil the dal for 20 minutes."])]
        r.directions = []
        let out = RecipeFinish.movingStepsOut(r)
        XCTAssertEqual(out.ingredients.flatMap(\.items), ["1 कप दाल"])
        XCTAssertEqual(out.englishIngredients?.flatMap(\.items), ["1 cup dal"])
        XCTAssertEqual(out.directions.map(\.text), ["दाल को 20 मिनट उबालें।"])
    }

    /// Lines that look a little like steps but are food.
    func testRealIngredientsAreNeverTakenAway() {
        for line in ["Salt and freshly ground black pepper to taste", "Mix vegetables, 1 cup", "Oil for deep frying the jalebi until crisp",
                     "Roast chicken, shredded and still warm", "Set curd, thick and not sour", "Mixed fresh herbs such as basil, parsley and thyme",
                     "1 finger less granulated sugar from 1 cup (100 g)", "Bake beans in tomato sauce"] {
            XCTAssertEqual(IngredientLine.kind(line), .ingredient, line)
        }
        for recipe in Recipe.placeholderRecipes {
            XCTAssertEqual(RecipeFinish.movingStepsOut(recipe).ingredients, recipe.ingredients, recipe.title)
        }
    }
}

/// Sharing a link into the app (2026-12-21): a second link did nothing, and the screen froze.
final class SharedLinkTests: XCTestCase {
    func testAFinishedOrFailedImportDoesNotBlockTheNextLink() {
        XCTAssertFalse(ImportFlowState.idle.isBusy)
        XCTAssertFalse(ImportFlowState.done(recipeId: "1").isBusy)
        XCTAssertFalse(ImportFlowState.failed(message: "x").isBusy)
        XCTAssertTrue(ImportFlowState.submitting.isBusy)
        XCTAssertTrue(ImportFlowState.polling(jobId: "1", status: .downloading).isBusy)
    }

    func testASlowDownloadDoesNotHoldTheImport() async {
        let clock = ContinuousClock()
        var late: Int? = 0
        let took = await clock.measure {
            late = await TimeLimit.run(.milliseconds(100)) { try await Task.sleep(for: .seconds(30)); return 1 }
        }
        XCTAssertNil(late)
        XCTAssertLessThan(took, .seconds(5))
        let quick = await TimeLimit.run(.seconds(5)) { 7 }
        XCTAssertEqual(quick, 7)
        let failed: Int? = await TimeLimit.run(.seconds(5)) { throw URLError(.badURL) }
        XCTAssertNil(failed)
    }

    /// A finished import is told with iOS's own pieces, not a custom capsule (2026-12-25).
    func testImportOutcomes() {
        XCTAssertEqual(ImportOutcome.of(.done(recipeId: "r"), duplicate: false, savedForLater: false), .ready(recipeId: "r"))
        XCTAssertEqual(ImportOutcome.of(.done(recipeId: "r"), duplicate: true, savedForLater: false), .alreadySaved(recipeId: "r"))
        XCTAssertEqual(ImportOutcome.of(.failed(message: "offline"), duplicate: false, savedForLater: true), .savedForLater)
        XCTAssertEqual(ImportOutcome.of(.failed(message: "We couldn't find a recipe in this reel"), duplicate: false, savedForLater: false).alertTitle, "No recipe found")
        XCTAssertEqual(ImportOutcome.of(.failed(message: "timed out"), duplicate: false, savedForLater: false).alertTitle, "Import didn't finish")
        XCTAssertNil(ImportOutcome.of(.submitting, duplicate: false, savedForLater: false).alertTitle, "no alert while it runs")
        XCTAssertNil(ImportOutcome.ready(recipeId: "r").alertTitle, "good news is the notification, not an alert")
    }

    /// The feedback sheet waits until someone has opened 5 recipes (2026-12-25).
    func testFeedbackWaitsForFiveRecipes() {
        XCTAssertFalse(ImportFeedbackRule.mayAsk(recipesOpened: 1, importedRecently: true, asksInWindow: 0, maxPerWindow: 2))
        XCTAssertFalse(ImportFeedbackRule.mayAsk(recipesOpened: 4, importedRecently: true, asksInWindow: 0, maxPerWindow: 2))
        XCTAssertTrue(ImportFeedbackRule.mayAsk(recipesOpened: 5, importedRecently: true, asksInWindow: 0, maxPerWindow: 2))
        XCTAssertFalse(ImportFeedbackRule.mayAsk(recipesOpened: 9, importedRecently: false, asksInWindow: 0, maxPerWindow: 2))
        XCTAssertFalse(ImportFeedbackRule.mayAsk(recipesOpened: 9, importedRecently: true, asksInWindow: 2, maxPerWindow: 2))
    }

    func testServerLogLinesAreNeverShown() {
        XCTAssertFalse(ImportErrorText.shown("ERROR: [youtube] abc: Requested format is not available").contains("ERROR"))
        XCTAssertFalse(ImportErrorText.shown(ImportErrorText.badKey).contains("key"))
        let real = "That video is unavailable or was removed."
        XCTAssertEqual(ImportErrorText.shown(real), real)
    }

    /// The feed is read several times per share. The second read must cost next to nothing.
    func testReadingTheSameFeedAgainIsFast() throws {
        let feed = (0..<200).map { i in
            makeRecipe(id: "feed-\(i)", title: "Dish \(i)", ingredients: (0..<12).map { "\($0 + i) cups chopped onion no \($0) (\(i) grams)" })
        }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let data = try encoder.encode(feed)
        let clock = ContinuousClock()
        var first: [Recipe] = [], again: [Recipe] = []
        let cold = try clock.measure { first = try SupabaseRecipeDecoder.decode(data) }
        let warm = try clock.measure { again = try SupabaseRecipeDecoder.decode(data) }
        print("FEED first \(cold) again \(warm)")
        XCTAssertEqual(first, again)
        XCTAssertEqual(first.count, 200)
        XCTAssertLessThan(warm, .milliseconds(250))
    }
}

/// Every recipe the app ships can be cooked from. The Food.com ones came with jokes and insults as
/// steps ("you are too stupid to cook", ":(.", "Hint-."), found 2026-12-21.
final class BuiltInRecipesTests: XCTestCase {
    func testEveryBuiltInRecipeHasIngredientsAndRealSteps() {
        let junk = ["stupid", "idiot", "dominos", "blah", "reviews", "http", ":(", ":)"]
        XCTAssertGreaterThan(Recipe.placeholderRecipes.count, 80)
        for r in Recipe.placeholderRecipes {
            XCTAssertFalse(r.ingredients.flatMap(\.items).isEmpty, r.title)
            XCTAssertGreaterThanOrEqual(r.directions.count, 2, r.title)
            XCTAssertEqual(r.directions.map(\.stepIndex), Array(1...max(r.directions.count, 1)), r.title)
            for step in r.directions {
                XCTAssertTrue(RecipeFinish.isRealStep(step.text), "\(r.title): \(step.text)")
                XCTAssertFalse(junk.contains { step.text.lowercased().contains($0) }, "\(r.title): \(step.text)")
            }
        }
    }

    func testALabelAloneIsNotAStep() {
        for text in ["Hint-.", "Note:", "Tips", "Optional.", ":(."] { XCTAssertFalse(RecipeFinish.isRealStep(text), text) }
        for text in ["Repeat.", "Drain.", "Note: rest the dough for 10 minutes", "Tip the rice into a bowl"] { XCTAssertTrue(RecipeFinish.isRealStep(text), text) }
    }
}

/// The music-only onion toast reel, imported for real on 2026-12-21.
final class ReelCaptionTests: XCTestCase {
    private let caption = "Caramelised onion toast😋\n\n#oniontoast #caramalisedoniontoast #cooking #food #breadspread"

    func testWhoPostedItIsNotTheDish() {
        for t in ["Video by hemas_cookery", "Reel by someone", "Cooking Reel", "hema on Instagram", " "] { XCTAssertNil(ReelCaption.dishTitle(t), t) }
        for t in ["Caramelised onion toast", "Pasta by the sea", "Video game cookies"] { XCTAssertEqual(ReelCaption.dishTitle(t), t) }
    }

    func testATitleAndHashtagsAreNotARecipe() async {
        let r = await RecipeExtractor.extract(transcript: "", caption: caption, ownerId: "", sourceLanguage: nil, onScreenText: "")
        for step in r.directions {
            XCTAssertFalse(step.text.contains("#"), step.text)
            XCTAssertFalse(step.text.contains("Video by"), step.text)
            XCTAssertFalse(ReelCaption.sameWords(step.text, "Caramelised onion toast"), step.text)
        }
        XCTAssertFalse(RecipeFinish.isRealStep("#oniontoast #cooking #food"))
        XCTAssertTrue(RecipeFinish.isRealStep("Fry the onion until golden #yum"))
    }

    func testARecipeNeedsStepsOrAList() {
        var r = makeRecipe(title: "Toast", ingredients: ["onion"]); r.directions = []
        XCTAssertFalse(ReelCaption.isEnough(r))
        r.directions = [DirectionStep(stepIndex: 1, text: "Fry the onion")]
        XCTAssertTrue(ReelCaption.isEnough(r))
        r = makeRecipe(title: "Toast", ingredients: ["1 onion", "2 slices bread", "1 tbsp butter"]); r.directions = []
        XCTAssertTrue(ReelCaption.isEnough(r))
    }

    func testACaptionWithTheRecipeStillWorks() async {
        let full = "Onion toast\n2 cups onion\n1 tbsp butter\nFry the onion in the butter until golden.\nSpread it on the toast.\n#toast #food"
        let r = await RecipeExtractor.extract(transcript: "", caption: full, ownerId: "", sourceLanguage: nil, onScreenText: "")
        XCTAssertTrue(ReelCaption.isEnough(r))
        XCTAssertGreaterThanOrEqual(r.directions.count, 2)
        XCTAssertGreaterThanOrEqual(r.ingredients.flatMap(\.items).count, 2)
    }
}

/// "briyani" said "We don't have it yet" above our own Dum Biryani (2026-12-21).
final class DishSpellingTests: XCTestCase {
    private func found(_ query: String) -> (guess: Bool, titles: [String]) {
        let r = RecipeSearch.search(Recipe.placeholderRecipes, query: query, filters: RecipeFilters())
        return (r.isGuess, r.recipes.map(\.title))
    }

    func testEverySpellingOfADishWeHaveFindsItFirst() {
        for (query, dish) in [("biryani", "Biryani"), ("briyani", "Biryani"), ("biriyani", "Biryani"), ("biriani", "Biryani"), ("Biryanni", "Biryani"),
                              ("panner", "Paneer"), ("panir", "Paneer"), ("samossa", "Samosa"), ("gulab jamoon", "Gulab Jamun"),
                              ("massala dosa", "Dosa"), ("tikka masla", "Masala"), ("chiken", "Chicken"), ("lasagne", "Lasagna"),
                              ("brownees", "Brownies"), ("pan cake", "Pancake"), ("quesadila", "Quesadilla")] {
            let r = found(query)
            XCTAssertFalse(r.guess, "\(query): said we don't have it")
            XCTAssertTrue(r.titles.first?.contains(dish) ?? false, "\(query) -> \(r.titles.prefix(3))")
        }
    }

    func testADishWeDoNotHaveIsStillSaidPlainly() {
        for query in ["sushi", "croissant", "haleem", "momos", "pavlova", "zzzz"] {
            XCTAssertTrue(found(query).guess, "\(query) -> \(found(query).titles.prefix(3))")
        }
    }

    func testDifferentFoodsAreNotMixedUp() {
        for (a, b) in [("dal", "dahi"), ("roti", "rice"), ("chicken", "chickpea"), ("cake", "bake"), ("korma", "kofta"), ("pasta", "pizza"), ("idli", "imli")] {
            XCTAssertFalse(DishSpelling.same(a, b), "\(a) / \(b)")
        }
    }
}


// MARK: - Favourite cuisines first, never only them

final class FavouriteCuisineOrderTests: XCTestCase {
    func testOtherCuisinesFollowTheFavourites() {
        let tikka = makeRecipe(id: "in1", title: "Chicken Tikka", ingredients: ["tikka", "masala"])
        let dal = makeRecipe(id: "in2", title: "Dal Tadka", ingredients: ["dal", "ghee"])
        let carbonara = makeRecipe(id: "it1", title: "Carbonara", ingredients: ["pasta", "parmesan"])
        let tacos = makeRecipe(id: "mx1", title: "Tacos", ingredients: ["tortilla", "salsa"])
        let out = RecommendationEngine.favouritesThenEverything(
            ranked: [tikka], all: [carbonara, tikka, tacos, dal], preferredCuisines: ["indian"])
        XCTAssertEqual(out.map(\.id), ["in1", "in2", "it1", "mx1"])
    }

    func testEveryDishOnceWithNoFavourites() {
        let a = makeRecipe(id: "a", title: "Carbonara", ingredients: ["pasta"])
        let b = makeRecipe(id: "b", title: "Tacos", ingredients: ["tortilla"])
        let out = RecommendationEngine.favouritesThenEverything(ranked: [b, b], all: [a, b], preferredCuisines: [])
        XCTAssertEqual(out.map(\.id), ["b", "a"])
    }
}


// MARK: - "I have this at home" on the grocery list

final class AtHomeListTests: XCTestCase {
    private func row(_ id: String, _ name: String, checked: Bool = false, dish: String? = "Dal") -> GroceryItem {
        GroceryItem(id: id, ingredientName: name, checked: checked, recipeName: dish)
    }

    func testPickerListsEachFoodOnceStaplesFirst() {
        let foods = AtHomeList.foods([row("1", "200 g paneer"), row("2", "1 tsp salt"),
                                      row("3", "salt", dish: "Rice"), row("4", "1/2 tsp haldi")])
        XCTAssertEqual(foods.map(\.core), ["salt", "haldi", "paneer"])
        XCTAssertEqual(foods.first?.items.map(\.id), ["2", "3"])   // one tick covers both dishes
    }

    func testIndianStapleNamesAreOffered() {
        for core in ["namak", "kali mirch", "chaat masala", "tej patta"] {
            XCTAssertTrue(PantryStaples.isStaple(core), core)
        }
    }

    func testTypedNameMatchesListRows() {
        XCTAssertEqual(AtHomeList.core(ofTyped: "  2 tbsp Mustard Oil "), "mustard oil")
        XCTAssertEqual(AtHomeList.core(ofTyped: "   "), "")
    }
}


// MARK: - Cook time shown on screen

final class CookTimeTextTests: XCTestCase {
    func testNoCookDishShowsNoTime() {
        XCTAssertNil(makeRecipe(title: "Açaí bowl", ingredients: ["açaí"], cook: "0 min").totalTimeText)
        XCTAssertEqual(makeRecipe(title: "Dal", ingredients: ["dal"], cook: "25 mins").totalTimeText, "25 min")
        XCTAssertEqual(makeRecipe(title: "Biryani", ingredients: ["rice"], cook: "1 hr 10 min").totalTimeText, "1 hr 10 min")
        XCTAssertNil(makeRecipe(title: "Salad", ingredients: ["lettuce"]).totalTimeText)
    }
}

// MARK: - The Library's importing card and Home shelf

final class ImportPreviewTests: XCTestCase {
    func testRealYouTubeShortShowsTheDishNotALink() {
        // Real import, 25 Dec: the description starts with the blog link.
        let out = ImportPreview.tagline(
            caption: "Written recipe: http://www.vegrecipesofindia.com/easy-dry-paneer-bhurji/\nPaneer bhurji is quick",
            siteTitle: "paneer bhurji recipe | how to make dry paneer bhurji recipe")
        XCTAssertEqual(out, "Paneer Bhurji")
        XCTAssertEqual(ImportPreview.tagline(caption: "Full recipe: https://x.co/abc\nCrispy aloo tikki 🥔", siteTitle: nil),
                       "Crispy aloo tikki 🥔")
    }

    func testReelTitlesBecomeDishNames() {
        XCTAssertEqual(ReelCaption.dishName("paneer bhurji recipe | how to make dry paneer bhurji recipe"), "Paneer Bhurji")
        XCTAssertEqual(ReelCaption.dishName("How to make Butter Chicken at home"), "Butter Chicken at home")
        XCTAssertEqual(ReelCaption.dishName("Crispy Aloo Tikki Recipe"), "Crispy Aloo Tikki")
        XCTAssertNil(ReelCaption.dishName("Video by hemas_cookery"))
    }

    func testTaglineIsTheCaptionsFirstRealLine() {
        XCTAssertEqual(ImportPreview.tagline(caption: "#reels #food\nS'mores cookie bars! 🍪\nRecipe below", siteTitle: nil),
                       "S'mores cookie bars! 🍪")
        XCTAssertEqual(ImportPreview.tagline(caption: "@chef_amy 5-minute paneer tikka", siteTitle: nil), "5-minute paneer tikka")
    }

    func testFallsBackToADishTitleButNotToVideoBy() {
        XCTAssertEqual(ImportPreview.tagline(caption: "S'mores bars", siteTitle: "Butter Chicken"), "Butter Chicken")
        XCTAssertNil(ImportPreview.tagline(caption: nil, siteTitle: "Video by hemas_cookery"))
    }

    func testLongTaglinesAreCutAtAWord() {
        let long = "The creamiest one pot garlic butter pasta you will ever make in just fifteen minutes flat tonight"
        let out = ImportPreview.tagline(caption: long, siteTitle: nil, limit: 40)
        XCTAssertEqual(out, "The creamiest one pot garlic butter…")
    }

}


// MARK: - Community safety (report, block, rules)

@MainActor
final class CommunitySafetyTests: XCTestCase {
    private func freshSafety() -> CommunitySafety {
        let suite = "community-tests-\(UUID().uuidString)"
        return CommunitySafety(defaults: UserDefaults(suiteName: suite) ?? .standard)
    }

    func testHandlesMatchWhateverTheirCaseAndAt() {
        XCTAssertEqual(CommunitySafety.key("@Chef_Amy "), "chef_amy")
        XCTAssertEqual(CommunitySafety.key(nil), "")
    }

    func testAReportedCommentHidesOnlyThatComment() {
        let safety = freshSafety()
        let rude = RecipeComment(recipeId: "r", authorName: "A", authorUsername: "@amy", text: "rude", timeAgo: "now")
        let kind = RecipeComment(recipeId: "r", authorName: "A", authorUsername: "@amy", text: "nice", timeAgo: "now")
        safety.hideComment(rude.id)
        XCTAssertTrue(safety.hides(rude))
        XCTAssertFalse(safety.hides(kind))
        XCTAssertFalse(safety.isBlocked("@amy"))
    }

    func testRulesAgreementIsRemembered() {
        let safety = freshSafety()
        XCTAssertFalse(safety.acceptedRules)
        safety.acceptRules()
        XCTAssertTrue(safety.acceptedRules)
    }

    func testEachAccountKeepsItsOwnBlocksAndRules() {
        let safety = freshSafety()
        let rude = RecipeComment(recipeId: "r", authorName: "A", authorUsername: "@amy", text: "rude", timeAgo: "now")
        safety.load(for: "user-1")
        safety.hideComment(rude.id)
        safety.acceptRules()
        safety.load(for: "user-2")
        XCTAssertFalse(safety.hides(rude))
        XCTAssertFalse(safety.acceptedRules)
        safety.load(for: "user-1")
        XCTAssertTrue(safety.hides(rude))
        XCTAssertTrue(safety.acceptedRules)
    }

    func testEveryReportReasonHasItsOwnCode() {
        let codes = CommunityReportReason.allCases.map(\.code)
        XCTAssertEqual(Set(codes).count, codes.count)
        XCTAssertFalse(codes.contains(""))
    }
}


// MARK: - One reel imports once

final class ImportQueueRulesTests: XCTestCase {
    func testOtherCopiesOfTheSameReelLeaveTheQueue() {
        let queue = ["https://www.youtube.com/shorts/MUzjIceBV70",
                     "https://youtube.com/shorts/MUzjIceBV70?si=share123",
                     "https://www.instagram.com/reel/DgIJCwaT0Il/"]
        XCTAssertEqual(ImportQueueRules.without("https://www.youtube.com/shorts/MUzjIceBV70", in: queue),
                       ["https://www.instagram.com/reel/DgIJCwaT0Il/"])
    }
}


// MARK: - Recipe titles read like titles

final class RecipeTitleTests: XCTestCase {
    func testTitlesStartWithACapitalAndLoseSearchTails() {
        XCTAssertEqual(RecipeFinish.titled("paneer bhurji recipe | how to make dry paneer bh"), "Paneer bhurji recipe")
        XCTAssertEqual(RecipeFinish.titled("  aloo gobi "), "Aloo gobi")
        XCTAssertEqual(RecipeFinish.titled("Mom's Dal"), "Mom's Dal")
        XCTAssertEqual(RecipeFinish.titled("éclair"), "Éclair")
    }

    func testServingsReadRight() {
        XCTAssertEqual(Recipe.servingsLabel(1), "1 serving")
        XCTAssertEqual(Recipe.servingsLabel(4), "4 servings")
    }
}

// MARK: - A music-only reel with the recipe written on screen

final class OnScreenRecipeTests: XCTestCase {
    /// What Vision read from the real reel (one frame a second), 25 Dec 2026: "NAME - amount, note".
    static let hebbarsScreen = """
    OIL - 2 tbsp
    CUMIN (jeera) - 1 tsp
    GINGER-GARLIC PASTE - 1 tsp
    ONION - 1, finely chopped
    TOMATO - 1, finely chopped
    CHILI POWDER - 1/2 tsp
    SALT - to taste
    SAUTE - low flame
    PANEER (cottage cheese) - 2 cups, crumbled
    KASURI METHI - 1 tsp, crushed
    MIX GENTLY
    music courtesy:
    hooksounds.com
    HEBBARS KITCHEN
    """

    /// The on-device model's answer varies run to run; what it drops from the written list comes back.
    func testWrittenLinesTheModelDroppedComeBack() {
        let screen = OnScreenText.normalized(Self.hebbarsScreen)
        let plain = makeRecipe(title: "Paneer Bhurji", ingredients: ["2 tbsp oil", "salt, to taste", "1/2 tsp chili powder", "1 onion, finely chopped"])
        let model = makeRecipe(title: "Paneer Bhurji", ingredients: ["2 tbsp oil", "1/2 tsp red chilli powder", "1 onion, chopped"])
        let items = RecipeExtractor.withListedOnScreen(model, plain: plain, onScreenText: screen).ingredients.flatMap(\.items)
        XCTAssertEqual(items, ["2 tbsp oil", "1/2 tsp red chilli powder", "1 onion, chopped", "salt, to taste"],
                       "salt comes back; chilli and onion are already there in other words")
        let spoken = makeRecipe(title: "x", ingredients: ["salt, to taste", "some random words"])
        XCTAssertEqual(RecipeExtractor.withListedOnScreen(model, plain: spoken, onScreenText: nil).ingredients.flatMap(\.items).count, 3,
                       "no written list, nothing added")
        XCTAssertEqual(RecipeExtractor.foodKey("1/2 tsp Chilli Powder, to taste"), "chili powder")
    }

    func testNameDashAmountLinesBecomeIngredients() async {
        let recipe = await RecipeExtractor.extract(
            transcript: "", caption: "Paneer Bhurji", ownerId: "me", sourceLanguage: nil,
            onScreenText: Self.hebbarsScreen, targetLanguage: .english, allowModel: false)
        let items = recipe.ingredients.flatMap(\.items).map { $0.lowercased() }
        for food in ["oil", "cumin", "onion", "tomato", "paneer", "kasuri methi", "salt"] {
            XCTAssertTrue(items.contains { $0.contains(food) }, "\(food) missing from \(items)")
        }
        XCTAssertFalse(items.contains { $0.contains("hooksounds") || $0.contains("saute") }, "\(items)")
        let shown = recipe.ingredients.flatMap(\.items)
        XCTAssertFalse(shown.contains { $0.contains("PANEER") || $0.contains("GARLIC") || $0.contains(" ,") }, "\(shown)")
        XCTAssertTrue(items.contains { $0.contains("ginger-garlic paste") }, "\(items)")
    }

    func testCaptionLinesReadLikeRecipeLines() {
        XCTAssertEqual(OnScreenText.line("ONION - 1, finely chopped"), "1 onion, finely chopped")
        XCTAssertEqual(OnScreenText.line("PANEER (cottage cheese) - 2 cups, crumbled"), "2 cups paneer, crumbled")
        XCTAssertEqual(OnScreenText.line("GINGER-GARLIC PASTE - 1 tsp"), "1 tsp ginger-garlic paste")
        XCTAssertEqual(OnScreenText.line("OIL - 2 tbsp"), "2 tbsp oil")
        XCTAssertEqual(OnScreenText.line("SALT - to taste"), "salt, to taste")
        XCTAssertEqual(OnScreenText.line("Add the onions - stir well"), "Add the onions - stir well")   // not a caption
        XCTAssertEqual(OnScreenText.line("MIX GENTLY"), "MIX GENTLY")
    }

    func testOneFrameASecondSoShortCaptionsAreCaught() {
        XCTAssertEqual(VideoTextOCR.frameCount(duration: 68), 68)
        XCTAssertEqual(VideoTextOCR.frameCount(duration: 300), 75)
        XCTAssertEqual(VideoTextOCR.frameCount(duration: 0.4), 1)
    }
}

/// One Report sheet, any number of reasons (owner call 2026-12-25).
final class RecipeReportReasonTests: XCTestCase {
    func testOwnRecipeHidesCommunityReasons() {
        let own = RecipeReportReason.options(isOwnRecipe: true)
        XCTAssertFalse(own.contains(.offensive))
        XCTAssertFalse(own.contains(.spam))
        XCTAssertTrue(own.contains(.wrongNutrition))
        XCTAssertEqual(RecipeReportReason.options(isOwnRecipe: false).count, RecipeReportReason.allCases.count)
    }

    func testOnlyCommunityReasonsReachTheModerationQueue() {
        XCTAssertNil(RecipeReportReason.communityCode(for: [.wrongNutrition, .wrongSteps], isOwnRecipe: false))
        XCTAssertEqual(RecipeReportReason.communityCode(for: [.spam, .offensive], isOwnRecipe: false), "harassment")
        XCTAssertEqual(RecipeReportReason.communityCode(for: [.spam, .other], isOwnRecipe: false), "spam")
        XCTAssertNil(RecipeReportReason.communityCode(for: [.offensive], isOwnRecipe: true))
    }

    func testSeveralReasonsAndPhotosRoundTrip() throws {
        let recipe = makeRecipe(id: "r1", title: "Paneer Bhurji", ingredients: [])
        let titles = RecipeReportReason.titles([.wrongSteps, .wrongNutrition])
        XCTAssertEqual(titles, ["Wrong nutrition", "Wrong or missing steps"], "keeps the sheet's order")
        let text = RecipeReport.content(note: "salt twice", reasons: titles, photos: ["AAA", "BBB"],
                                        reporter: "me", reporterId: "u1", recipe: recipe)
        let payload = try XCTUnwrap(RecipeReport.parse(text))
        XCTAssertEqual(payload.allReasons, titles)
        XCTAssertEqual(payload.allPhotos, ["AAA", "BBB"])
        XCTAssertEqual(payload.photo, "AAA", "older admin builds still see one photo")
    }

    func testOldSingleReasonReportsStillRead() throws {
        // A report saved before 2026-12-25: one reason, one photo, no lists.
        let before = RecipeReport.Payload(note: "x", reason: "Wrong nutrition", reasons: nil, photo: "P", photos: nil,
                                          reporter: nil, reporterId: nil,
                                          recipe: makeRecipe(id: "r1", title: "T", ingredients: []))
        let data = try JSONEncoder().encode(before)
        let payload = try XCTUnwrap(RecipeReport.parse(String(data: data, encoding: .utf8)))
        XCTAssertEqual(payload.allReasons, ["Wrong nutrition"])
        XCTAssertEqual(payload.allPhotos, ["P"])
    }

    func testGuestsSignInToReport() {
        XCTAssertTrue(AppEnvironment.GuestPromptReason.report.alwaysNeedsAccount)
        XCTAssertTrue(AppEnvironment.GuestPromptReason.feedback.alwaysNeedsAccount, "a letter needs someone to reply to")
        XCTAssertFalse(AppEnvironment.GuestPromptReason.save.alwaysNeedsAccount)
    }
}


/// Every reel shared gets its own card; the line survives closing the app (2026-12-25).
final class ImportLineTests: XCTestCase {
    func testEachWaitingReelHasItsPlace() {
        let q = ["https://www.instagram.com/reel/AAA/", "https://youtu.be/BBB", "https://www.instagram.com/reel/CCC/?igsh=x"]
        let cards = ImportQueueRules.waiting(queue: q, offline: ["https://www.tiktok.com/@a/video/1"])
        XCTAssertEqual(cards.map(\.status), ["Up next", "3rd in line", "4th in line", "Waiting for connection"])
        XCTAssertEqual(cards.map(\.source), ["Instagram reel", "YouTube video", "Instagram reel", "TikTok video"])
    }

    func testTheSameReelTwiceIsOneCard() {
        let cards = ImportQueueRules.waiting(queue: ["https://www.instagram.com/reel/AAA/"],
                                             offline: ["https://www.instagram.com/reel/AAA/?igsh=abc"])
        XCTAssertEqual(cards.count, 1)
    }

    func testPlacesReadRight() {
        XCTAssertEqual(ImportQueueRules.place(2), "Up next")
        XCTAssertEqual(ImportQueueRules.place(11), "11th in line")
        XCTAssertEqual(ImportQueueRules.place(21), "21st in line")
        XCTAssertEqual(ImportQueueRules.place(23), "23rd in line")
    }
}

/// Share from anywhere; a link opens the app, or a page with the dish (2026-12-25).
final class RecipeLinkTests: XCTestCase {
    func testLinksOpenTheAppsRecipePage() {
        XCTAssertEqual(RecipeLink.url("abc-123")?.absoluteString, "https://import.cravecircle.cc/recipe/abc-123")
    }

    func testLinkSharedRecipesReadBackFromTheServer() throws {
        let json = #"{"id":"r1","title":"Dal","visibility":"link"}"#.data(using: .utf8)!
        let v = try JSONDecoder().decode([String: String].self, from: json)["visibility"]
        XCTAssertEqual(RecipeVisibility(rawValue: v ?? ""), .link)
    }

    func testGuestsSignInToShareImports() {
        XCTAssertTrue(AppEnvironment.GuestPromptReason.shareImport.alwaysNeedsAccount)
    }
}


/// The database pass is renewed before it runs out (2026-12-25: likes undid themselves after an hour).
final class SessionClockTests: XCTestCase {
    private func token(exp: TimeInterval) -> String {
        let claims = (try? JSONSerialization.data(withJSONObject: ["sub": "u1", "exp": exp])) ?? Data()
        let body = claims.base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        return "eyJhbGciOiJIUzI1NiJ9.\(body).sig"
    }

    func testRenewsJustBeforeTheHourRunsOut() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(SessionClock.needsRenewal(token(exp: 1_000_000 + 3_000), now: now), "50 minutes left")
        XCTAssertTrue(SessionClock.needsRenewal(token(exp: 1_000_000 + 30), now: now), "30 seconds left")
        XCTAssertTrue(SessionClock.needsRenewal(token(exp: 1_000_000 - 600), now: now), "already expired")
        XCTAssertFalse(SessionClock.needsRenewal("not-a-jwt", now: now))
        XCTAssertFalse(SessionClock.needsRenewal(nil, now: now))
    }

    func testOneRenewalAtATime() async {
        let counter = Counter()
        async let a = SessionRefresher.shared.renew { await counter.bump(); try? await Task.sleep(for: .milliseconds(200)); return true }
        async let b = SessionRefresher.shared.renew { await counter.bump(); return true }
        let results = await [a, b]
        XCTAssertEqual(results, [true, true])
        let n = await counter.value
        XCTAssertEqual(n, 1, "the second caller waits for the first renewal instead of starting its own")
    }

    private actor Counter {
        var value = 0
        func bump() { value += 1 }
    }
}

/// Imported recipes reach your other devices, privately (2026-12-26).
final class PrivateImportSyncTests: XCTestCase {
    func testAnImportDeletedOnAnotherDeviceGoesHereToo() {
        let gone = PrivateImportSync.deletedElsewhere(local: ["a", "b", "new"], knownOnServer: ["a", "b"], onServer: ["a"])
        XCTAssertEqual(gone, ["b"], "'new' was never on the server: it's waiting to go up, not deleted")
    }

    func testOnlyNewOrEditedImportsGoUp() {
        XCTAssertEqual(PrivateImportSync.toUpload(local: ["a", "b", "new"], onServer: ["a", "b"], edited: ["b"]), ["b", "new"])
    }
}

/// A batch the database accepts has one set of fields per request (2026-12-26: a phone's three
/// imports, one with a cook time, were refused together and never synced).
final class RecipeRowBatchesTests: XCTestCase {
    func testRowsWithDifferentFieldsGoInSeparateRequests() {
        let rows: [[String: Any]] = [["id": "jalebi", "cook_time": 20], ["id": "maggi"], ["id": "jollof"]]
        let groups = RecipeRowBatches.split(rows)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.map { $0.compactMap { $0["id"] as? String } }, [["jalebi"], ["maggi", "jollof"]])
    }
}

/// App hung on open (2026-12-26): photos now come resized from the server and are decoded at size.
final class ImagePipelineTests: XCTestCase {
    private let storage = AppConfig.current.supabaseURL.absoluteString

    func testOurStoragePhotoIsAskedForAtCardSize() throws {
        let original = try XCTUnwrap(URL(string: storage + "/storage/v1/object/public/recipe-thumbnails/a.jpg"))
        let sized = ImagePipeline.sized(original, pixels: 720)
        XCTAssertEqual(sized.path, "/storage/v1/render/image/public/recipe-thumbnails/a.jpg")
        XCTAssertTrue(sized.absoluteString.contains("width=720"))
        XCTAssertEqual(ImagePipeline.original(of: sized), original)
    }

    func testOtherHostsAreLeftAlone() throws {
        let instagram = try XCTUnwrap(URL(string: "https://scontent.cdninstagram.com/v/a.jpg?x=1"))
        XCTAssertEqual(ImagePipeline.sized(instagram, pixels: 720), instagram)
    }

    func testDecodeShrinksToTheSizeAsked() throws {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 1400, height: 1000),
                                          format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            .image { ctx in UIColor.orange.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 1400, height: 1000)) }
        let data = try XCTUnwrap(big.jpegData(compressionQuality: 0.8))
        XCTAssertTrue(ImagePipeline.isImage(data))
        XCTAssertFalse(ImagePipeline.isImage(Data("not a photo".utf8)))
        let small = try XCTUnwrap(ImagePipeline.decodeNow(data, maxPixels: 700))
        XCTAssertEqual(small.cgImage?.width, 700)
        XCTAssertEqual(small.cgImage?.height, 500)
    }
}

/// The app opens to Home from the saved profile, but only the signed-in account's (2026-12-26).
final class LaunchProfileTests: XCTestCase {
    private func profile(_ id: String) -> UserProfile {
        UserProfile(id: id, username: "cook", fullName: nil, avatarUrl: nil, role: .user)
    }

    func testSavedProfileIsUsedForTheSameAccountOnly() {
        XCTAssertEqual(LaunchProfile.pick(profile("u1"), signedInId: "u1")?.id, "u1")
        XCTAssertNil(LaunchProfile.pick(profile("u1"), signedInId: "u2"))
        XCTAssertNil(LaunchProfile.pick(profile("u1"), signedInId: nil))
        XCTAssertNil(LaunchProfile.pick(profile("guest_1234"), signedInId: "guest_1234"))
    }
}
