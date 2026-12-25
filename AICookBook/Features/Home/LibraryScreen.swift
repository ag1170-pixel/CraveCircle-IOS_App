//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: LibraryScreen.swift
// ==============================================================================
//
// 1. PURPOSE:
//    User's personal recipe repository housing saved, imported, and created dishes.
//
// 2. ARCHITECTURAL ROLE:
//    Tab-based library manager with category filters (All, Saved, Created, Imported) and collection organization.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "LibraryScreen represents the user's permanent cookbook. It filters dishes by origin, supports custom recipe collections, and provides fast search across saved recipes."
//
// ==============================================================================
//

//
//  LibraryScreen.swift
//  CraveCircle (AICookBook)
//
//  Your Library — every recipe you've imported or saved, in one grid with filters.
//  Reuses the photo-dominant RecipeCard. Coral + cream.
//

import SwiftUI

// MARK: - SwiftUI View Component
struct LibraryScreen: View {
    /// Which part of the library to show. Home's shortcuts open it on one of these.
    enum Filter: String, CaseIterable, Identifiable, Hashable {
        case all, imported, saved, liked, created
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "All"
            case .imported: "Imported"
            case .saved: "Saved"
            case .liked: "Liked"
            case .created: "Created"
            }
        }
        var symbol: String {
            switch self {
            case .all: "square.grid.2x2"
            case .imported: "square.and.arrow.down"
            case .saved: "bookmark"
            case .liked: "heart"
            case .created: "pencil"
            }
        }
    }

    @Environment(AppEnvironment.self) private var environment
    @State private var selected: Filter

    init(filter: Filter = .all) {
        _selected = State(initialValue: filter)
    }

    private let columns = [
        GridItem(.flexible(), spacing: AppSpacing.sm),
        GridItem(.flexible(), spacing: AppSpacing.sm)
    ]

    private func recipes(_ f: Filter) -> [Recipe] {
        switch f {
        case .all: environment.myLibraryRecipes
        case .imported: environment.importedRecipes
        case .saved: environment.savedRecipes
        case .liked: environment.likedRecipes
        case .created: environment.createdRecipes
        }
    }

    private var filteredRecipes: [Recipe] { recipes(selected) }

    /// All · Imported · Saved · Liked · Created, each with its count. Scrolls sideways on small phones.
    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Filter.allCases) { f in
                    let on = selected == f
                    Button {
                        Haptics.select()
                        withAnimation(AppMotion.snappy) { selected = f }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: f.symbol).font(.system(size: 13, weight: .semibold))
                            Text(f.title)   // no counts on the chips (owner call 2026-12-25)
                                .font(AppFont.body(14, weight: on ? .bold : .semibold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(on ? AppTheme.onAccent : AppTheme.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .background(on ? AppTheme.accent : AppTheme.surface, in: Capsule())
                        .overlay(Capsule().stroke(on ? .clear : AppTheme.hairline, lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.horizontal, AppSpacing.md)
        }
        .padding(.horizontal, -AppSpacing.md)
    }

    private var emptySymbol: String {
        switch selected {
        case .liked: "heart.slash"
        case .saved: "bookmark.slash"
        case .imported: "square.and.arrow.down"
        default: "tray"
        }
    }

    private var emptyTitle: String {
        switch selected {
        case .all: "Nothing in your library yet"
        case .imported: "No imports yet"
        case .saved: "No saved recipes"
        case .liked: "No liked recipes yet"
        case .created: "No recipes you wrote"
        }
    }

    private var emptyDetail: String {
        switch selected {
        case .all: "Import a reel or write a recipe and it lands here."
        case .imported: "Share a reel or a recipe link to CraveCircle and it lands here."
        case .saved: "Save recipes to find them quickly here."
        case .liked: "Tap the heart on any recipe to keep it here."
        case .created: "Write a recipe and it shows up here. Imports are under Imported."
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                filterChips

                if filteredRecipes.isEmpty {
                    VStack(spacing: AppSpacing.sm) {
                        Image(systemName: emptySymbol)
                            .font(.system(size: 32))
                            .foregroundStyle(selected == .liked ? Color(hex: "FF2D55") : AppTheme.textTertiary)
                        Text(emptyTitle)
                            .font(AppFont.body(16, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(emptyDetail)
                            .font(AppFont.body(14))
                            .foregroundStyle(AppTheme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, AppSpacing.lg)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, AppSpacing.xxl)
                } else {
                    LazyVGrid(columns: columns, spacing: AppSpacing.sm) {
                        ForEach(filteredRecipes) { recipe in
                            LibraryCard(recipe: recipe, zoomID: "libs-\(recipe.id)") { environment.selectRecipe(recipe, in: filteredRecipes) }
                                .onAppear {
                                    // Infinite scroll: load the next page as the last card appears
                                    // (only on the full "All" list — the other tabs are local subsets).
                                    if selected == .all, recipe.id == filteredRecipes.last?.id {
                                        Task { await environment.loadMoreRecipes() }
                                    }
                                }
                        }
                    }
                    if selected == .all && environment.isLoadingMore {
                        ProgressView()
                            .tint(AppTheme.accentInk)
                            .frame(width: 36, height: 36)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, AppSpacing.md)
                    }
                }
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.top, AppSpacing.xs)
            .padding(.bottom, AppSpacing.xl)
        }
        .background(AppScreenBackground())
        .scrollIndicators(.hidden)
        .navigationTitle("Your Library")
        .navigationBarTitleDisplayMode(.large)
        .task {
            if environment.recipes.isEmpty { await environment.refreshRecipes() }
        }
        .tint(AppTheme.accentInk)
    }
}
