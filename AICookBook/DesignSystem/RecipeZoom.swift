//
//  RecipeZoom.swift
//  CraveCircle (AICookBook)
//
//  Tapping a recipe anywhere on Home or Discover opens it by expanding the tapped photo into the
//  recipe page (the native iOS zoom), and going back shrinks it into the same card.
//
//  How it fits together:
//  • MainTabView owns one namespace and hands it down as `recipeZoomNamespace`.
//  • Each tappable photo is marked with `.recipeZoomSource(id)`. The id carries the section
//    ("fresh-<recipe>", "comm-<recipe>"), so a dish shown in two sections zooms from the card
//    that was actually tapped.
//  • Just before opening, the tap calls `environment.zoomNext(from:)`; `selectRecipe` uses that
//    id once. Openers that don't (notifications, meal plan, deep links) keep the normal slide.
//  • With Reduce Motion on, nothing zooms.
//

import SwiftUI

extension EnvironmentValues {
    /// The namespace the recipe page zooms out of. Nil outside the main tabs.
    @Entry var recipeZoomNamespace: Namespace.ID? = nil
}

private struct RecipeZoomSourceModifier: ViewModifier {
    let id: String?
    let cornerRadius: CGFloat
    @Environment(\.recipeZoomNamespace) private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let id, let namespace, !reduceMotion {
            content.matchedTransitionSource(id: id, in: namespace) { source in
                source.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        } else {
            content
        }
    }
}

private struct RecipeZoomDestinationModifier: ViewModifier {
    let sourceID: String?
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let sourceID, !reduceMotion {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            content
        }
    }
}

extension View {
    /// Mark this photo as where a recipe page expands from. Nil id: not a zoom source.
    func recipeZoomSource(_ id: String?, cornerRadius: CGFloat = AppRadius.tile) -> some View {
        modifier(RecipeZoomSourceModifier(id: id, cornerRadius: cornerRadius))
    }

    /// The recipe page: expand from `sourceID` when there is one, else the normal push.
    func recipeZoomDestination(from sourceID: String?, in namespace: Namespace.ID) -> some View {
        modifier(RecipeZoomDestinationModifier(sourceID: sourceID, namespace: namespace))
    }
}
