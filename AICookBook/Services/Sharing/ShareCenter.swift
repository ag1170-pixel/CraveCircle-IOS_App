//
//  ShareCenter.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  "Share" in every long-press menu (Home, Library, Discover) opens the one share sheet
//  (owner call 2026-12-25). Cards set the recipe here; MainTabView shows RecipeShareSheet.
//

import Foundation
import Observation

@MainActor
@Observable
final class ShareCenter {
    static let shared = ShareCenter()

    /// The recipe whose share sheet is up, nil when none.
    var recipe: Recipe?

    func share(_ recipe: Recipe) {
        Haptics.tap()
        self.recipe = recipe
    }
}

/// The link a recipe is shared with: it opens CraveCircle when installed (universal link) and
/// otherwise a page with the dish and a way to get the app (tools/backup-server/recipe_page.py).
enum RecipeLink {
    static func url(_ id: String) -> URL? { URL(string: AppConfig.recipeWebLink(id)) }

    static func message(_ recipe: Recipe) -> String {
        "\(recipe.title) on CraveCircle"
    }
}

import SwiftUI

extension View {
    /// Long-press on a recipe card that has no other menu: Share, and Save for someone else's
    /// recipe (owner calls 2026-12-25: Share everywhere; Save in Discover).
    func shareMenu(_ recipe: Recipe) -> some View {
        modifier(RecipeCardMenu(recipe: recipe))
    }
}

private struct RecipeCardMenu: ViewModifier {
    let recipe: Recipe
    @Environment(AppEnvironment.self) private var environment

    func body(content: Content) -> some View {
        content.contextMenu {
            Button {
                ShareCenter.shared.share(recipe)
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            if !environment.isOwner(of: recipe) {
                let saved = environment.isSaved(recipeId: recipe.id)
                Button {
                    Haptics.select()
                    environment.toggleSaveRecipe(id: recipe.id, recipe: recipe)
                } label: {
                    Label(saved ? "Remove from Saved" : "Save Recipe", systemImage: saved ? "bookmark.fill" : "bookmark")
                }
            }
        }
    }
}
