//
//  LibraryHomeScreen.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Home is your own cookbook: every recipe you imported, saved, liked or wrote, and the glowing
//  box of the one importing right now. Browsing other people's dishes lives in Discover.
//  Top: the date and the meal heading ("Cook tonight") as before, with meal plan and notifications.
//  Search opens under the heading when you pull the page down (a longer pull refreshes). Pro
//  lives in Profile. Cards are the same Library cards as always.
//

import SwiftUI

struct LibraryHomeScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Binding var showingImportSheet: Bool
    /// Switches to the Discover tab ("Explore recipes" on an empty Library).
    let onExplore: () -> Void

    @State private var filter: LibraryScreen.Filter = .all
    @State private var query = ""
    /// Search sits under "Cook tonight", hidden until you pull the page down (like WhatsApp);
    /// a longer pull refreshes. It stays while you type and tucks away again once you scroll on.
    @State private var searchShown = false
    private static let revealPull: CGFloat = 44
    @FocusState private var searchFocused: Bool
    @State private var showNotifications = false
    @State private var showMealPlan = false
    @State private var catHeld = false
    @State private var webSearch: WebDishSearch?
    @AppStorage("bell_seen_request_ids") private var seenRequestsRaw: String = ""

    private let columns = [
        GridItem(.flexible(), spacing: AppSpacing.md),
        GridItem(.flexible(), spacing: AppSpacing.md)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    topBar
                    if searchShown || searchFocused || !query.isEmpty {
                        searchField
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    content
                }
                .padding(.bottom, 72)   // clears the floating + button
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                if y < -Self.revealPull, !searchShown {
                    Haptics.select()
                    withAnimation(AppMotion.snappy) { searchShown = true }
                } else if y > 160, searchShown, query.isEmpty, !searchFocused {
                    withAnimation(AppMotion.snappy) { searchShown = false }
                }
            }
            .doodleScreenBackground()
            .scrollEdgeEffectStyle(.soft, for: .top)
            .overlayPreferenceValue(CardFramesKey.self) { frames in
                CatCompanion(cardFrames: frames, catHeld: $catHeld)
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(catHeld)
            .preference(key: TabSwipeLockKey.self, value: catHeld)
            .refreshable { await environment.refreshRecipes() }
            .task { if environment.recipes.isEmpty { await environment.refreshRecipes() } }
            .navigationDestination(isPresented: $showMealPlan) { MealPlanScreen() }
            .fullScreenCover(item: $webSearch) { search in
                WebImportScreen(search: search.dish) { webSearch = nil }
                    .environment(environment)
            }
            .navigationDestination(isPresented: $showNotifications) {
                CircleNotificationsScreen()
                    .onDisappear {
                        environment.markAllNotificationsRead()
                        seenRequestsRaw = ActivityFeed.seenRequestsValue(
                            incomingRequestIds: environment.incomingRequests.map(\.id))
                    }
            }
            // The + button belongs to this page itself: any page pushed on top hides it (G10).
            .onChange(of: showsPushedPage) { _, pushed in environment.hidesImportFAB = pushed || searchFocused }
            // Typing a search: the + would sit on the results above the keyboard, so it steps aside.
            .onChange(of: searchFocused) { _, typing in environment.hidesImportFAB = typing || showsPushedPage }
        }
        .tint(AppTheme.accentInk)
    }

    /// True while a page is pushed on this stack. Every `navigationDestination` must be listed
    /// here, or the + button floats over that page (guardrail G10 checks it).
    private var showsPushedPage: Bool {
        showMealPlan || showNotifications
    }

    // MARK: Top bar and heading

    /// The date and "Cook tonight" as before, with meal plan and notifications beside it. No logo,
    /// search icon or Pro here: search is a pull away, Pro lives in Profile.
    private var topBar: some View {
        HStack(alignment: .bottom, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                    .font(AppFont.label(13, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(AppTheme.textSecondary)
                Text(HomeScreen.heading(for: MealSlot.suggested(for: .now)))
                    .font(AppFont.display(34, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            iconButton("calendar", label: "Meal plan") { showMealPlan = true }
            let unread = ActivityFeed.bellIsLit(
                hasUnread: environment.circleNotifications.contains { !$0.isRead },
                incomingRequestIds: environment.incomingRequests.map(\.id),
                seenRequestIds: ActivityFeed.seenRequestIds(seenRequestsRaw))
            iconButton("bell", label: "Notifications", showsDot: unread) { showNotifications = true }
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.top, AppSpacing.md)
    }

    private func iconButton(_ symbol: String, label: String, showsDot: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap(); action()
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(width: 36, height: 36)
                if showsDot {
                    Circle().fill(Color.red).frame(width: 9, height: 9)
                        .overlay(Circle().stroke(AppTheme.background, lineWidth: 1.5))
                        .offset(x: -4, y: 4)
                        .accessibilityHidden(true)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(showsDot ? "\(label), new activity" : label)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
                .accessibilityHidden(true)
            TextField("Search your recipes", text: $query)
                .font(AppFont.body(16))
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    Haptics.tap(); query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(AppTheme.textTertiary)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, AppSpacing.md)
        .frame(height: 46)
        .background(AppTheme.surface, in: Capsule())
        .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
        .padding(.horizontal, AppSpacing.md)
    }

    // MARK: Library

    private var importing: Bool { environment.importState.isBusy }

    private func recipes(_ f: LibraryScreen.Filter) -> [Recipe] {
        switch f {
        case .all: environment.myLibraryRecipes
        case .imported: environment.importedRecipes
        case .saved: environment.savedRecipes
        case .liked: environment.likedRecipes
        case .created: environment.createdRecipes
        }
    }

    private var shown: [Recipe] {
        let list = recipes(filter)
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? list : RecipeSearch.apply(list, query: typed, filters: RecipeFilters())
    }

    /// The importing box sits first wherever a new import would land.
    private var showsImportingCard: Bool {
        importing && query.isEmpty && (filter == .all || filter == .imported)
    }

    /// One card per reel waiting its turn, after the one importing now.
    private var waitingImports: [ImportQueueRules.Waiting] {
        guard query.isEmpty, filter == .all || filter == .imported else { return [] }
        return ImportQueueRules.waiting(queue: environment.importQueue, offline: environment.offlineImports)
    }

    @ViewBuilder
    private var content: some View {
        if environment.myLibraryRecipes.isEmpty && !importing && typedQuery.isEmpty {
            if environment.isLoadingRecipes {
                RecipeGridSkeleton(columns: columns)   // first load: show the shape, not "empty"
            } else {
                LibraryHomeEmptyState(onImport: { showingImportSheet = true }, onExplore: onExplore)
            }
        } else {
            // No "Jump back in" rail (owner call 2026-12-25): the Library below already is your recipes.
            filterChips
            grid
        }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LibraryScreen.Filter.allCases) { f in
                    let on = filter == f
                    Button {
                        Haptics.select()
                        withAnimation(AppMotion.snappy) { filter = f }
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
        .background(GeometryReader { geo in
            Color.clear.preference(key: HorizontalScrollFrameKey.self, value: [geo.frame(in: .global)])
        })
    }

    @ViewBuilder
    private var grid: some View {
        let list = shown
        if list.isEmpty && !showsImportingCard && waitingImports.isEmpty {
            if typedQuery.isEmpty {
                Text("Nothing here yet.")
                    .font(AppFont.body(15))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, AppSpacing.xl)
            } else {
                // Never a dead end: not in your Library → look in CraveCircle, or on the web.
                LibrarySearchElsewhere(query: typedQuery, inLibraryMiss: true,
                                       onSearchAll: searchAllRecipes, onWeb: findOnWeb)
            }
        } else {
            LazyVGrid(columns: columns, alignment: .leading, spacing: AppSpacing.lg) {
                if showsImportingCard {
                    ImportingRecipeCard()
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
                ForEach(waitingImports) { item in
                    WaitingImportCard(item: item)
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
                ForEach(list) { recipe in
                    LibraryCard(recipe: recipe, zoomID: "home-\(recipe.id)") { environment.selectRecipe(recipe, in: list) }
                }
            }
            .padding(.horizontal, AppSpacing.md)
            .animation(AppMotion.smooth, value: showsImportingCard)
            .animation(AppMotion.smooth, value: waitingImports)
            if !typedQuery.isEmpty {
                // Found some here; the rest of CraveCircle and the web are one tap further.
                LibrarySearchElsewhere(query: typedQuery, inLibraryMiss: false,
                                       onSearchAll: searchAllRecipes, onWeb: findOnWeb)
            }
        }
    }

    private var typedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Home searches your Library; this hands the words to Discover, which searches everyone's.
    private func searchAllRecipes() {
        searchFocused = false
        environment.pendingDiscoverQuery = typedQuery
        environment.pendingSearchFocus = true
        environment.requestTabSwitch(.discover)
    }

    private func findOnWeb(_ dish: String) {
        searchFocused = false
        // A guest who has used up the free imports signs in before looking for one.
        guard environment.canStartImport else {
            environment.promptGuestToSignIn(reason: .importLimit)
            return
        }
        webSearch = WebDishSearch(dish: dish)
    }
}

// MARK: - Empty Library

struct LibraryHomeEmptyState: View {
    let onImport: () -> Void
    let onExplore: () -> Void

    var body: some View {
        VStack(spacing: AppSpacing.md) {
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .accessibilityHidden(true)
            Text("Your cookbook starts here")
                .font(AppFont.display(24, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
                .multilineTextAlignment(.center)
            Text("Share a cooking reel to CraveCircle from Instagram or YouTube and it turns into a recipe right here.")
                .font(AppFont.body(16))
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: AppSpacing.sm) {
                Button {
                    Haptics.tap(); onImport()
                } label: {
                    Label("Import a recipe", systemImage: "plus")
                        .font(AppFont.body(17, weight: .semibold))
                        .foregroundStyle(AppTheme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(AppTheme.accent, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                Button {
                    Haptics.tap(); onExplore()
                } label: {
                    Label("Explore recipes", systemImage: "safari")
                        .font(AppFont.body(17, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle())
            }
            .padding(.top, AppSpacing.sm)
        }
        .padding(AppSpacing.lg)
        .frame(maxWidth: .infinity)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
        .padding(.horizontal, AppSpacing.md)
    }
}
