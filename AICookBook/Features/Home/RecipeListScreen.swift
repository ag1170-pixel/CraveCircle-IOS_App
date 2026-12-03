//
//  RecipeListScreen.swift
//  CraveCircle (AICookBook)
//
//  "See all" behind a Home section (Suggested for you, Fresh in your Circle, Under 20 minutes):
//  the section's whole list, two to a row.
//

import SwiftUI

struct RecipeListScreen: View {
    /// What Home hands over: the title and the recipe ids in the section's order.
    struct List: Hashable, Identifiable {
        let title: String
        let ids: [String]
        var id: String { title }
    }

    let list: List
    @Environment(AppEnvironment.self) private var environment

    /// The latest copy of each recipe, in the order the section had them.
    private var recipes: [Recipe] {
        let byId = Dictionary(environment.recipes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return list.ids.compactMap { byId[$0] }
    }

    var body: some View {
        let shown = recipes
        ScrollView {
            if shown.isEmpty {
                Text("Nothing here yet.")
                    .font(AppFont.body(15))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, AppSpacing.xl)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: AppSpacing.md, alignment: .top),
                                    GridItem(.flexible(), spacing: AppSpacing.md, alignment: .top)],
                          spacing: AppSpacing.md) {
                    ForEach(shown) { recipe in
                        SuggestedGridCard(recipe: recipe, zoomID: "list-\(recipe.id)") {
                            environment.selectRecipe(recipe, in: shown)
                        }
                    }
                }
                .padding(.horizontal, AppSpacing.md)
                .padding(.top, AppSpacing.sm)
                .padding(.bottom, AppSpacing.xl)
            }
        }
        .scrollIndicators(.hidden)
        .background(AppScreenBackground())
        .navigationTitle(list.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
