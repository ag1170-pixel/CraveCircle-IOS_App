//
//  LibrarySearchElsewhere.swift
//  CraveCircle
//
//  Created by CraveCircle team.
//
//  Home's search looks in your Library only. When that misses (or after what it found), it
//  offers the next places to look instead of a dead end (owner call 2026-12-26):
//  every CraveCircle recipe (Discover, with the words already searched), then the web.
//

import SwiftUI

struct LibrarySearchElsewhere: View {
    let query: String
    /// True when nothing in the Library matched: a heading and the web as the main action.
    let inLibraryMiss: Bool
    let onSearchAll: () -> Void
    let onWeb: (String) -> Void

    var body: some View {
        VStack(alignment: inLibraryMiss ? .center : .leading, spacing: AppSpacing.sm) {
            if inLibraryMiss {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 30))
                    .foregroundStyle(AppTheme.textTertiary)
                Text("No “\(query)” in your Library")
                    .font(AppFont.body(16, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .multilineTextAlignment(.center)
                Text("Look in every CraveCircle recipe, or find it on the web and save it here.")
                    .font(AppFont.body(14))
                    .foregroundStyle(AppTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, AppSpacing.xs)
            } else {
                Text("Looking for something else?")
                    .font(AppFont.body(14, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            searchAllButton
            if let dish = RecipeWebSearch.dish(query) {
                WebSearchPrompt(dish: dish, style: inLibraryMiss ? .button : .link) { onWeb(dish) }
            }
        }
        .frame(maxWidth: .infinity, alignment: inLibraryMiss ? .center : .leading)
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, inLibraryMiss ? AppSpacing.lg : AppSpacing.sm)
    }

    private var searchAllButton: some View {
        Button {
            Haptics.tap()
            onSearchAll()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.brand)
                Text("Search all CraveCircle recipes")
                    .font(AppFont.body(15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.horizontal, AppSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(AppTheme.surface, in: Capsule())
            .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint("Opens Discover with “\(query)” searched")
    }
}
