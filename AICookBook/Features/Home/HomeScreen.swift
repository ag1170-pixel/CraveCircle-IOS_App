//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: HomeScreen.swift
// ==============================================================================
//
// 1. PURPOSE:
//    The primary dashboard where users browse recipe categories, recent imports, and trending dishes.
//
// 2. ARCHITECTURAL ROLE:
//    Main feed UI: combines search bar with voice dictation, filter chips (veg/non-veg, difficulty), horizontal hero carousels, and the recipe library grid.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "HomeScreen is our main feed. It features instant search with debounced typing and speech recognition, dietary filters, and lazy-loaded grids (LazyVGrid) for high performance. Tapping any card presents the RecipeDetailScreen."
//
// ==============================================================================
//

//
//  HomeScreen.swift
//  CraveCircle (AICookBook)
//
//  Browse surface, matched to the Figma "Main Dashboard": serif wordmark top bar,
//  then Your Library grid, Fresh in your Circle, and Suggested for You last.
//  Light-first warm/coral, full dark parity.
//

import SwiftUI

struct HorizontalScrollFrameKey: PreferenceKey {
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

// MARK: - SwiftUI View Component
struct HomeScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var heroZoomNamespace
    @Binding var showingImportSheet: Bool
    @State private var showNotifications = false
    @State private var showMealPlan = false
    /// Community Recipes shows this many cards; reaching the last one reveals the next batch.
    @State private var showCommunity = false
    /// A section's "See all" list.
    @State private var seeAll: RecipeListScreen.List?
    /// Home shows a taste of each section (App Store style); the › arrow opens the full list.
    private static let railLimit = 10
    private static let communityPreviewCount = 6
    @State private var query = ""                       // search moved here from the old Search tab
    @State private var searchQuery = ""
    @AppStorage("recent_home_searches") private var recentSearchesCSV: String = ""
    @State private var filters = RecipeFilters()
    /// Your Library, opened on one of its filters (All, Imported, Saved, Liked, Created).
    @State private var libraryFilter: LibraryScreen.Filter?
    /// The dish showing in the swipeable meal picks at the top.
    @State private var pickID: String?
    /// Current 3-course thali randomized on Home (Main + Starter + Dessert).
    @State private var thaliSelection: MealCourse.ThaliSelection?
    @State private var thaliShuffleCount = 0
    @ScaledMetric(relativeTo: .body) private var thaliPlateHeight: CGFloat = 256
    @State private var showShared = false
    @State private var voiceSearch = VoiceSearchController()
    @FocusState private var searchFocused: Bool
    @State private var catHeld = false                   // true while dragging the chef-cat → freeze scroll
    @AppStorage("last_opened_shared_screen") private var lastOpenedSharedScreen: Double = 0

    private var unreadSharedCount: Int {
        let lastDate = Date(timeIntervalSince1970: lastOpenedSharedScreen)
        let myId = environment.currentUser?.id ?? "me"
        return environment.sharedLog.filter {
            ($0.toUserId == myId || $0.toUserId == "me") && $0.createdAt > lastDate
        }.count
    }

    private let columns = [
        GridItem(.flexible(), spacing: AppSpacing.md),
        GridItem(.flexible(), spacing: AppSpacing.md)
    ]

    // Swiggy-style rotating search terms — only the quoted word cycles ("Search for 'pasta'").
    static let searchHints = ["pasta", "paneer", "cake", "biryani", "butter chicken", "something sweet"]

    private let cuisineSuggestions: [SearchCuisineSuggestion] = [
        SearchCuisineSuggestion(
            title: "North Indian", searchTerm: "paneer",
            gradientStart: Color(hex: "DDA64A"), gradientEnd: Color(hex: "573612"),
            usesOutlinePlate: false
        ),
        SearchCuisineSuggestion(
            title: "Italian", searchTerm: "pasta",
            gradientStart: Color(hex: "E0603F"), gradientEnd: Color(hex: "5E1B0F"),
            usesOutlinePlate: false
        ),
        SearchCuisineSuggestion(
            title: "Japanese", searchTerm: "ramen",
            gradientStart: Color(hex: "CDA77F"), gradientEnd: Color(hex: "47311F"),
            usesOutlinePlate: true
        ),
        SearchCuisineSuggestion(
            title: "Mexican", searchTerm: "taco",
            gradientStart: Color(hex: "E3A442"), gradientEnd: Color(hex: "5B2A12"),
            usesOutlinePlate: true
        ),
        SearchCuisineSuggestion(
            title: "Thai", searchTerm: "thai",
            gradientStart: Color(hex: "EBC76E"), gradientEnd: Color(hex: "7A4A1C"),
            usesOutlinePlate: true
        ),
        SearchCuisineSuggestion(
            title: "Desserts", searchTerm: "chocolate",
            gradientStart: Color(hex: "E99090"), gradientEnd: Color(hex: "58232F"),
            usesOutlinePlate: true
        )
    ]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    // Brand header lives INSIDE the scroll content so it scrolls away as you scroll
                    // down and returns at the top (Instagram-style), instead of staying pinned.
                    topBar
                    searchSection.id("home-search")
                    if searchFocused && !isSearching {
                        searchSuggestions
                    } else if isSearching {
                        searchResultsSection
                    } else {
                        homeFeed
                    }
                }
                // Just enough breathing room so the floating `+` FAB doesn't cover the last
                // card's reason chip. TabView already reserves its own safe-area inset for
                // the tab bar, so we only need to clear the FAB — ~72pt is enough. More than
                // that leaves a visible gap of doodle wallpaper below the end marker, which
                // reads as unfinished page.
                .padding(.bottom, 72)
            }
            .doodleScreenBackground()   // static wallpaper behind text/gaps; cards stay opaque
            // Content scrolling under the clock fades softly instead of running behind it.
            .scrollEdgeEffectStyle(.soft, for: .top)
            .overlayPreferenceValue(CardFramesKey.self) { frames in
                CatCompanion(cardFrames: frames, catHeld: $catHeld)   // peeks, walks, and is draggable
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(catHeld)          // don't let the page scroll (and cancel the drag) while held
            .refreshable {
                await environment.refreshRecipes()
                await environment.fetchSuggestedFeed(force: true)
            }
            .task {
                await environment.refreshRecipes()
                await environment.fetchSuggestedFeed(force: true)
                await environment.loadSearchDemands()
            }
            .task(id: searchMissQuery) {
                guard let searchMissQuery else { return }
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled else { return }
                await environment.noteSearchMiss(searchMissQuery)
            }
            // The "Search" quick action lands here and asks for the search box to be keyboard-ready.
            .onChange(of: environment.pendingSearchFocus) { _, want in
                if want { focusSearchSoon(proxy) }
            }
            .onAppear {
                if environment.pendingSearchFocus { focusSearchSoon(proxy) }
                syncThali(with: thaliPool)
            }
            .onChange(of: thaliPool.map(\.id)) { _, _ in
                syncThali(with: thaliPool)
            }
            }
            .navigationDestination(isPresented: $showMealPlan) {
                MealPlanScreen()
            }
            .onChange(of: showMealPlan) { _, open in environment.hidesImportFAB = open }
            .navigationDestination(item: $libraryFilter) { filter in
                LibraryScreen(filter: filter)
            }
            .navigationDestination(isPresented: $showCommunity) {
                CommunityRecipesScreen()
            }
            .navigationDestination(item: $seeAll) { list in
                RecipeListScreen(list: list)
            }
            .navigationDestination(isPresented: $showNotifications) {
                CircleNotificationsScreen()
                    .onDisappear {
                        // Opening the page is proof they've seen the activity — clear the badge
                        // so the bell on home stops saying "new" the moment they come back.
                        environment.markAllNotificationsRead()
                    }
            }
            .navigationDestination(for: FeaturedPickTarget.self) { target in
                RecipeDetailPager(
                    start: environment.resolvedNutritionRecipe(target.recipe),
                    context: target.context
                )
                .environment(environment)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbarVisibility(.hidden, for: .tabBar)
                .modifier(ZoomNavigationTransitionModifier(
                    sourceID: "home-pick-\(target.recipeID)",
                    namespace: heroZoomNamespace
                ))
                .onAppear {
                    Haptics.tap()
                    environment.hidesImportFAB = true
                    _ = environment.canViewRecipe(target.recipeID)
                }
                .onDisappear {
                    environment.hidesImportFAB = false
                }
            }
            .sheet(isPresented: $showShared) {
                SharedScreen()
            }
        }
        .tint(AppTheme.accentInk)
    }

    // MARK: Top bar (brand)

    private var topBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                    .font(AppFont.label(13, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(AppTheme.textSecondary)
                Text(Self.heading(for: MealSlot.suggested(for: .now)))
                    .font(AppFont.display(34, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            iconButton("calendar", label: "Meal plan") {
                Haptics.tap(); showMealPlan = true
            }
            // A single red dot when there's anything new (unread activity or a follow request).
            let unread = environment.circleNotifications.contains { !$0.isRead }
                        || !environment.incomingRequests.isEmpty
            iconButton("bell", label: "Notifications", showsDot: unread) {
                Haptics.tap(); showNotifications = true
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.top, AppSpacing.md)
    }

    /// `showsDot` → simple red dot in the top-right corner. No number, no capsule — matches
    /// Instagram's "there's something new" indicator.
    private func iconButton(_ symbol: String, label: String, showsDot: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(width: 36, height: 36)

                if showsDot {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().stroke(AppTheme.background, lineWidth: 1.5))
                        .offset(x: -4, y: 4)
                        .accessibilityHidden(true)
                }
            }
            // HIG: 44×44 minimum hit target (the glyph itself stays 36pt).
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(showsDot ? "\(label), new activity" : label)
    }

    // MARK: Search (moved here from the old Search tab)

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty || filters.isActive
    }

    private var normalizedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Focus the search box after the Home tab has settled on screen (focus set during the tab
    /// switch gets dropped), scrolling the field into view by clearing any active search first.
    private func focusSearchSoon(_ proxy: ScrollViewProxy) {
        environment.pendingSearchFocus = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            withAnimation(.easeOut(duration: 0.25)) {
                proxy.scrollTo("home-search", anchor: .top)
            }
            searchFocused = true
        }
    }

    private var searchResult: RecipeSearch.Result {
        let performanceStart = PerformanceDiagnostics.start()
        let result = RecipeSearch.search(environment.recipes, query: normalizedSearchQuery, filters: filters)
        PerformanceDiagnostics.record("Search · \(environment.recipes.count) recipes", since: performanceStart)
        return result
    }

    /// A paused search that found no real dish. Typing does not count until this stays still.
    private var searchMissQuery: String? {
        guard normalizedSearchQuery == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        guard let key = SearchDemand.key(query), isSearching else { return nil }
        let result = searchResult
        guard result.isGuess || result.recipes.isEmpty else { return nil }
        return key
    }
    private var results: [Recipe] { searchResult.recipes }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            searchField.padding(.horizontal, AppSpacing.md)
            if searchFocused || isSearching {
                filterBar
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: AppSpacing.xs) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppTheme.textTertiary)
            TextField("", text: $query)
                .accessibilityLabel("Search recipes")
                .accessibilityHint("Searches recipes, ingredients, and creators")
                .font(AppFont.body(16))
                .foregroundStyle(AppTheme.textPrimary)
                .autocorrectionDisabled()
                .focused($searchFocused)
                .task(id: query) {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                    searchQuery = query
                }
                .submitLabel(.search)
                .onSubmit { recordRecentSearch(query) }
                .overlay(alignment: .leading) {
                    if query.isEmpty {
                        CyclingPlaceholder(prefix: "Search for ", phrases: Self.searchHints)
                            .allowsHitTesting(false)
                    }
                }
                // Done button on the keyboard accessory bar so the user can dismiss the keyboard
                // without having to tap outside the search field (the only prior way to close
                // it was to tap the darkened area behind, which some users miss).
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") {
                            Haptics.tap()
                            if !query.isEmpty { recordRecentSearch(query) }
                            searchFocused = false
                        }
                        .font(AppFont.body(16, weight: .bold))
                        .foregroundStyle(AppTheme.accentInk)
                    }
                }
            if !query.isEmpty {
                Button { query = ""; Haptics.tap() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(AppTheme.textTertiary)
                }.buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            micButton
        }
        .padding(.horizontal, AppSpacing.md)
        .frame(height: 48)
        .background(AppTheme.surface, in: Capsule())
        .overlay(Capsule().stroke(voiceSearch.isRecording ? AppTheme.accent : AppTheme.hairline,
                                  lineWidth: voiceSearch.isRecording ? 1.5 : 1))
        // Live dictation flows straight into the query as the user speaks.
        .onChange(of: voiceSearch.transcript) { _, t in
            if !t.isEmpty { query = t }
        }
    }

    // MARK: Search suggestions — show when the field is focused and empty

    /// Empty focused search follows the Search reference with recent queries, suggestions,
    /// and a compact cuisine grid.
    @ViewBuilder private var searchSuggestions: some View {
        let recents = recentSearches
        let creators = creatorSuggestions
        let trending = trendingSuggestions
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            if !recents.isEmpty {
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    suggestionHeader("Recent") {
                        recentSearchesCSV = ""
                    }
                    recentSearchList(recents)
                }
            }
            if !creators.isEmpty {
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    suggestionHeader("Your creators", clearAction: nil)
                    creatorRow(creators: creators)
                }
            }
            if !trending.isEmpty {
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    suggestionHeader("Trending in your Circle", clearAction: nil)
                    suggestionChipRow(items: trending, onTap: { q in
                        query = q
                        recordRecentSearch(q)
                        searchFocused = false
                    }, onRemove: nil, showsIcon: false)
                }
            }
            searchIdeasSection
            browseCuisineSection
        }
        .padding(.horizontal, AppSpacing.md)
    }

    /// Recipe cards under the suggestions so a focused, empty search is never a blank screen.
    /// Same shuffle as Fresh in your Circle, so it varies between visits.
    @ViewBuilder private var searchIdeasSection: some View {
        let ideas = Array(freshFeedRecipes.prefix(6))
        if !ideas.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                suggestionHeader("Recipes to try", clearAction: nil)
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: AppSpacing.md),
                    GridItem(.flexible(), spacing: AppSpacing.md)
                ], spacing: AppSpacing.md) {
                    ForEach(ideas) { recipe in
                        LibraryCard(recipe: recipe) {
                            searchFocused = false
                            environment.selectRecipe(recipe, in: ideas)
                        }
                        .reportsCardFrame(id: "idea-\(recipe.id)", liked: environment.isLiked(recipeId: recipe.id))
                    }
                }
            }
        }
    }

    private var browseCuisineSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Text("Browse by cuisine")
                .font(AppFont.body(22, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible())],
                spacing: AppSpacing.sm
            ) {
                ForEach(cuisineSuggestions) { cuisine in
                    SearchCuisineCard(cuisine: cuisine) {
                        query = cuisine.searchTerm
                        recordRecentSearch(cuisine.searchTerm)
                        searchFocused = false
                    }
                }
            }
        }
    }

    private func recentSearchList(_ recents: [String]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(recents.enumerated()), id: \.element) { index, term in
                recentRow(
                    term,
                    onTap: {
                        query = term
                        searchFocused = false
                    },
                    onRemove: {
                        recentSearchesCSV = recents.filter { $0 != term }.joined(separator: "\u{1F}")
                    }
                )
                .padding(.leading, 16)
                .padding(.trailing, 4)
                if index < recents.count - 1 {
                    Rectangle()
                        .fill(AppTheme.hairline.opacity(0.55))
                        .frame(height: 1)
                        .padding(.leading, 16)
                }
            }
        }
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
    }

    private func suggestionHeader(_ title: String, clearAction: (() -> Void)? = nil) -> some View {
        HStack {
            Text(title)
                .font(AppFont.body(22, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
            Spacer()
            if let clearAction {
                Button {
                    Haptics.tap()
                    clearAction()
                } label: {
                    HStack(spacing: 4) {
                        Text("Clear").font(AppFont.body(15, weight: .semibold))
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.brand)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func recentRow(
        _ text: String,
        onTap: @escaping () -> Void,
        onRemove: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 0) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    Image(systemName: "clock")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text(text)
                        .font(AppFont.body(17))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                Haptics.tap()
                onRemove()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(text) from recent searches")
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
    }

    private func suggestionChipRow(
        items: [String],
        onTap: @escaping (String) -> Void,
        onRemove: ((String) -> Void)?,
        showsIcon: Bool = true
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items, id: \.self) { item in
                    HStack(spacing: 6) {
                        if showsIcon {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        Text(item)
                            .font(AppFont.body(13, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        if let onRemove {
                            Button {
                                Haptics.tap()
                                onRemove(item)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(AppTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
                    .onTapGesture { Haptics.tap(); onTap(item) }
                }
            }
        }
        .scrollClipDisabled()
        // Trending chips are horizontally scrollable. Mark their whole hit area so MainTabView's
        // global tab-swipe gesture never treats this interaction as a request to open Grocery.
        .background(GeometryReader { geo in
            Color.clear.preference(key: HorizontalScrollFrameKey.self, value: [geo.frame(in: .global)])
        })
    }

    private func creatorRow(creators: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(creators, id: \.self) { handle in
                    Button {
                        Haptics.tap()
                        query = handle
                        searchFocused = false
                    } label: {
                        VStack(spacing: 4) {
                            CreatorAvatarView(handle: handle, size: 44)
                            Text(handle.hasPrefix("@") ? handle : "@\(handle)")
                                .font(AppFont.body(11, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(width: 56)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollClipDisabled()
        // Creator suggestions scroll sideways too, so preserve that gesture for the row.
        .background(GeometryReader { geo in
            Color.clear.preference(key: HorizontalScrollFrameKey.self, value: [geo.frame(in: .global)])
        })
    }

    // MARK: Suggestion data

    private var recentSearches: [String] {
        recentSearchesCSV.split(separator: "\u{1F}").map(String.init)
    }

    /// Up to 3 handles — followed first, then any circle friend who isn't already in the followed list.
    private var creatorSuggestions: [String] {
        let followed = Array(environment.followedCreators.prefix(3))
        if followed.count >= 3 { return followed }
        let friendHandles = environment.circleFriends
            .map { $0.username.replacingOccurrences(of: "@", with: "") }
            .filter { !followed.contains($0) }
        return (followed + friendHandles).prefix(3).map { $0 }
    }

    /// Up to 5 dish names from suggested recipes, filtered to the user's preferred cuisines when set.
    private var trendingSuggestions: [String] {
        let candidates = environment.suggestedRecipes.isEmpty ? environment.recipes : environment.suggestedRecipes
        let pool: [Recipe] = {
            if environment.preferredCuisines.isEmpty { return candidates }
            let cuisines = environment.preferredCuisines.map { $0.lowercased() }
            return candidates.filter { r in
                let hay = (r.title + " " + (r.description ?? "")).lowercased()
                return cuisines.contains { hay.contains($0) }
            }
        }()
        let seed = pool.isEmpty ? candidates : pool
        var seen = Set<String>()
        var out: [String] = []
        for r in seed where out.count < 5 {
            let title = r.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if seen.insert(title.lowercased()).inserted { out.append(title) }
        }
        return out
    }

    private func recordRecentSearch(_ raw: String) {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        var list = recentSearches.filter { $0.lowercased() != q.lowercased() }
        list.insert(q, at: 0)
        if list.count > 5 { list = Array(list.prefix(5)) }
        recentSearchesCSV = list.joined(separator: "\u{1F}")
    }

    /// Tap to search by voice; shows a listening state while recording. Routes to Settings if the
    /// user previously denied mic/speech access.
    private var micButton: some View {
        Button {
            if voiceSearch.permissionDenied {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                return
            }
            voiceSearch.toggle()
        } label: {
            Image(systemName: voiceSearch.isRecording ? "waveform" : "mic.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(voiceSearch.isRecording ? AppTheme.accent : AppTheme.textTertiary)
                .symbolEffect(.variableColor.iterative, isActive: voiceSearch.isRecording)
                .scaleEffect(voiceSearch.isRecording ? 1.12 : 1)
                .animation(AppMotion.snappy, value: voiceSearch.isRecording)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(voiceSearch.isRecording ? "Stop voice search" : "Search by voice")
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                DietToggle(mark: .veg, tint: Self.vegMark, isOn: filters.diet == .veg, label: "Vegetarian") { setDiet(.veg) }
                DietToggle(mark: .nonVeg, tint: Self.nonVegMark, isOn: filters.diet == .nonVeg, label: "Non-vegetarian") { setDiet(.nonVeg) }
                filterDivider
                FilterChip(title: "Under 15m", systemImage: "timer", isOn: filters.time == .under15) { setTime(.under15) }
                FilterChip(title: "15–30m", systemImage: "clock.fill", isOn: filters.time == .mid) { setTime(.mid) }
                FilterChip(title: "30m+", systemImage: "clock", isOn: filters.time == .long) { setTime(.long) }
                filterDivider
                FilterChip(title: "High protein", systemImage: "dumbbell", isOn: filters.highProtein) {
                    Haptics.select()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { filters.highProtein.toggle() }
                }
                if filters.isActive {
                    Button {
                        Haptics.tap()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { filters = RecipeFilters() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                            Text("Clear").font(AppFont.body(13, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                    }
                    .buttonStyle(PressableStyle())
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .padding(.horizontal, AppSpacing.md)
        }
        .scrollClipDisabled()
        // Report this horizontal strip so the tab-switch swipe ignores it (otherwise a sideways
        // swipe on the filter chips flips to the next tab instead of scrolling the chips).
        .background(GeometryReader { geo in
            Color.clear.preference(key: HorizontalScrollFrameKey.self, value: [geo.frame(in: .global)])
        })
    }

    private static let vegMark = Color(light: Color(hex: "1B7F3A"), dark: Color(hex: "3DDC6E"))
    private static let nonVegMark = Color(light: Color(hex: "C7362A"), dark: Color(hex: "FF5A48"))

    private var filterDivider: some View {
        Rectangle()
            .fill(AppTheme.hairline)
            .frame(width: 1, height: 20)
            .padding(.horizontal, 2)
    }

    private func setDiet(_ d: DietFilter) {
        Haptics.select()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            filters.diet = (filters.diet == d) ? .any : d
        }
    }

    private func setTime(_ t: TimeFilter) {
        Haptics.select()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            filters.time = (filters.time == t) ? .any : t
        }
    }

    private var searchResultsSection: some View {
        let result = searchResult
        let recipes = result.recipes
        return VStack(alignment: .leading, spacing: AppSpacing.sm) {
            if recipes.isEmpty {
                noResults
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.isGuess ? "We don't have “\(query.trimmingCharacters(in: .whitespaces))” yet" : "\(recipes.count) \(recipes.count == 1 ? "result" : "results")")
                        .font(AppFont.display(20, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if result.isGuess {
                        Text("These are close. We'll keep an eye on this search.")
                            .font(AppFont.body(13))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .padding(.horizontal, AppSpacing.md)
                LazyVGrid(columns: columns, spacing: AppSpacing.md) {
                    ForEach(recipes) { recipe in
                        LibraryCard(recipe: recipe, reservesTitleLines: recipes.count > 1) {
                            environment.selectRecipe(recipe, in: recipes)
                        }
                        .reportsCardFrame(id: "res-\(recipe.id)", liked: environment.isLiked(recipeId: recipe.id))
                    }
                }
                .padding(.horizontal, AppSpacing.md)
            }
        }
    }

    private var noResults: some View {
        VStack(spacing: AppSpacing.sm) {
            Image(systemName: "magnifyingglass").font(.system(size: 32)).foregroundStyle(AppTheme.textTertiary)
            Text(query.isEmpty ? "No recipes match those filters" : "We don't have “\(query.trimmingCharacters(in: .whitespaces))” yet")
                .font(AppFont.body(16, weight: .semibold)).foregroundStyle(AppTheme.textPrimary)
                .multilineTextAlignment(.center)
            Text(query.isEmpty ? "Try fewer filters." : "Try another name, or take off a filter. We'll keep an eye on this search.")
                .font(AppFont.body(14)).foregroundStyle(AppTheme.textSecondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, AppSpacing.xl).padding(.horizontal, AppSpacing.md)
    }

    // MARK: Feed computation
    // "Fresh in your Circle" = recipes from OTHER people (not yours). Your library grid = yours or
    // saved. Both key off ownership, not `canDelete` (a moderation check that's true for any imported
    // recipe, which leaked other creators' recipes into your library and drained the Circle feed).
    private var freshFeedRecipes: [Recipe] {
        let pool = environment.recipes.filter { !environment.isOwner(of: $0) && !$0.isImportedFromSocial }
        var rng = FeedShuffleRNG(seed: environment.freshFeedSeed)
        return Self.interleaveForDiscovery(pool.shuffled(using: &rng), rng: &rng)
    }

    /// High-diversity carousel ordering: ensures adjacent dishes NEVER share the same category,
    /// so the user experiences an authentic, mouth-watering mix (e.g. curry -> snack -> Italian -> rice -> dessert -> breakfast).
    static func interleaveForDiscovery(_ list: [Recipe], rng: inout FeedShuffleRNG) -> [Recipe] {
        guard list.count > 1 else { return list }

        enum Bucket: Int, CaseIterable {
            case poultryMeat   // Butter chicken, burger, wings, tacos, rogan josh
            case vegetarian    // Dal makhani, palak paneer, shahi paneer, chole
            case streetSnack   // Samosa chaat, pav bhaji, gyoza, falafel
            case riceGrains    // Biryani, risotto, udon, bibimbap
            case breakfastDosa // Masala dosa, pancakes, avocado toast
            case continental   // Pizza, rigatoni, pasta, salmon, summer rolls
            case sweetDessert  // Gulab jamun, tiramisu, lava cake

            static func category(for r: Recipe) -> Bucket {
                let s = "\(r.title) \(r.description ?? "")".lowercased()
                if s.contains("dosa") || s.contains("pancake") || s.contains("toast") || s.contains("waffle") || s.contains("crepe") { return .breakfastDosa }
                if s.contains("jamun") || s.contains("cake") || s.contains("tiramisu") || s.contains("dessert") || s.contains("sweet") { return .sweetDessert }
                if s.contains("biryani") || s.contains("rice") || s.contains("risotto") || s.contains("udon") || s.contains("bibimbap") || s.contains("pulao") { return .riceGrains }
                if s.contains("chaat") || s.contains("samosa") || s.contains("pav bhaji") || s.contains("gyoza") || s.contains("falafel") || s.contains("bhel") { return .streetSnack }
                if s.contains("pizza") || s.contains("rigatoni") || s.contains("pasta") || s.contains("salmon") || s.contains("summer roll") || s.contains("shrimp") || s.contains("soup") { return .continental }
                if s.contains("chicken") || s.contains("burger") || s.contains("wing") || s.contains("taco") || s.contains("beef") || s.contains("meat") || s.contains("rogan") || s.contains("pork") { return .poultryMeat }
                return .vegetarian
            }
        }

        var buckets: [Bucket: [Recipe]] = [:]
        for r in list {
            let cat = Bucket.category(for: r)
            buckets[cat, default: []].append(r)
        }

        var result: [Recipe] = []
        result.reserveCapacity(list.count)

        var remainingBuckets = Bucket.allCases.filter { buckets[$0]?.isEmpty == false }.shuffled(using: &rng)
        var lastBucket: Bucket? = nil

        while !remainingBuckets.isEmpty {
            let candidates = remainingBuckets.filter { $0 != lastBucket }
            guard let next = candidates.first ?? remainingBuckets.first else { break }

            if var items = buckets[next], !items.isEmpty {
                result.append(items.removeFirst())
                if items.isEmpty {
                    buckets.removeValue(forKey: next)
                    remainingBuckets.removeAll(where: { $0 == next })
                } else {
                    buckets[next] = items
                }
                lastBucket = next
            } else {
                remainingBuckets.removeAll(where: { $0 == next })
            }
        }

        return spreadLookalikes(result)
    }

    /// Keep dishes that read as the same plate (dosa, rice, paneer…) from sitting next to each other.
    static func spreadLookalikes(_ list: [Recipe]) -> [Recipe] {
        func family(_ r: Recipe) -> String {
            let s = r.title.lowercased()
            for key in ["dosa", "idli", "rice", "biryani", "pulao", "paneer", "chicken", "pasta", "cake", "dal"] {
                if s.contains(key) { return key }
            }
            return "other-\(r.id)"
        }
        var pool = list
        var out: [Recipe] = []
        out.reserveCapacity(list.count)
        while !pool.isEmpty {
            let last = out.last.map(family)
            if let i = pool.firstIndex(where: { family($0) != last }) {
                out.append(pool.remove(at: i))
            } else {
                out.append(pool.removeFirst())
            }
        }
        return out
    }

    private var libraryGridRecipes: [Recipe] {
        environment.recipes.filter { environment.isOwner(of: $0) || environment.isSaved(recipeId: $0.id) }
    }

    // MARK: Home feed (minimal: one featured dish, then short titled sections)

    /// Suggested order (rules and answers already applied), then fresh, then anything else.
    private var homeFeed: some View {
        let slot = MealSlot.suggested(for: .now)
        let suggested = environment.suggestedForHealth
        // Diet and allergy rules hold in every section, not just Suggested.
        let fresh = Array(freshFeedRecipes.filter(fitsRules).prefix(Self.railLimit))
        let picks = mealPicks(for: slot, suggested: suggested, fallback: fresh)
        let pickIds = Set(picks.map(\.id))
        let suggestedRest = suggested.filter { !pickIds.contains($0.id) }
        let quick = quickRecipes(excluding: picks.first?.id)
        let community = Array(communityRecipes.filter(fitsRules).prefix(4))
        let library = environment.myLibraryRecipes
        return VStack(alignment: .leading, spacing: AppSpacing.xl) {
            // Your own recipes come first, once there are any (imported, saved, liked or written).
            if !library.isEmpty {
                librarySection(library)
            }
            if picks.isEmpty {
                EmptyRecipesState { showingImportSheet = true }
            } else {
                mealPicksCarousel(picks, slot: slot)
            }
            if let thali = thaliSelection, thaliPool.count >= 3 {
                thaliSection(thali, pool: thaliPool)
            }
            if !suggestedRest.isEmpty {
                suggestedList(suggestedRest)
            }
            if !fresh.isEmpty {
                freshRow(fresh)
            }
            if !quick.isEmpty {
                quickList(quick)
            }
            if !community.isEmpty {
                communityGrid(community)
            }
        }
    }

    // MARK: Time of day

    /// The page heading for the meal it is now.
    static func heading(for slot: MealSlot, hour: Int = Calendar.current.component(.hour, from: .now)) -> String {
        switch slot {
        case .breakfast: return "Breakfast ideas"
        case .lunch: return "Lunch today"
        case .dinner: return "Cook tonight"
        case .snack: return hour >= 22 || hour < 5 ? "Late-night bites" : "Evening snacks"
        }
    }

    private static func pickLabel(for slot: MealSlot) -> String {
        switch slot {
        case .breakfast: return "BREAKFAST PICK"
        case .lunch: return "LUNCH PICK"
        case .dinner: return "TONIGHT'S PICK"
        case .snack: return "SNACK PICK"
        }
    }

    /// Up to 5 dishes for this meal (breakfast in the morning, dinner at night), allowed by the
    /// rules, in answer order, Suggested first. Falls back to Suggested if nothing fits the meal.
    private func mealPicks(for slot: MealSlot, suggested: [Recipe], fallback: [Recipe]) -> [Recipe] {
        let suggestedIds = Set(suggested.map(\.id))
        let others = environment.recipes.filter { !suggestedIds.contains($0.id) && !environment.isOwner(of: $0) && fitsRules($0) }
        let ordered = suggested + RecommendationEngine.answerOrdered(
            others, goals: environment.activeGoals, preferredCuisines: environment.preferredCuisines, nutrition: { _ in nil })
        let forMeal = ordered.filter { $0.mealSlots.contains(slot) }
        let chosen = forMeal.isEmpty ? (suggested.isEmpty ? fallback : suggested) : forMeal
        return Array(chosen.prefix(5))
    }

    /// Allowed by the person's diet, allergy and health rules (no hard flag).
    private func fitsRules(_ r: Recipe) -> Bool {
        !environment.healthFlags(for: r).contains(where: \.hard)
    }

    /// Up to 20 minutes, allowed by the diet and allergy rules, in answer order.
    private func quickRecipes(excluding id: String?) -> [Recipe] {
        let pool = environment.recipes.filter { r in
            let m = RecipeSearch.totalMinutes(r)
            return m > 0 && m <= 20 && r.id != id && !environment.healthFlags(for: r).contains(where: \.hard)
        }
        return RecommendationEngine.answerOrdered(pool, goals: environment.activeGoals,
                                                  preferredCuisines: environment.preferredCuisines,
                                                  nutrition: { _ in nil })
    }

    /// "20 min · Serves 2 · Indian"
    private func metaLine(_ r: Recipe) -> String {
        var parts: [String] = []
        if let t = r.totalTimeText { parts.append(t) }
        if let s = r.servings { parts.append("Serves \(s)") }
        // A cuisine, not "Desserts": that bucket matches cream or sugar in savoury dishes too.
        if let id = RecommendationEngine.cuisineIds(for: r).first(where: { $0 != "desserts" }),
           let label = RecommendationEngine.cuisines.first(where: { $0.id == id })?.label {
            parts.append(label)
        }
        return parts.joined(separator: " · ")
    }

    private func sectionHeader(_ title: String, seeAll action: (() -> Void)?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(AppFont.display(22, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let action {
                Button {
                    Haptics.tap(); action()
                } label: {
                    Text("See all")
                        .font(AppFont.body(16))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("See all, \(title)")
            }
        }
        .padding(.horizontal, AppSpacing.md)
    }

    private func openList(_ title: String, _ recipes: [Recipe]) {
        seeAll = RecipeListScreen.List(title: title, ids: recipes.map(\.id))
    }

    // MARK: Meal picks (swipe for the next dish)

    private func mealPicksCarousel(_ picks: [Recipe], slot: MealSlot) -> some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(picks) { recipe in
                        tonightsPick(recipe, context: picks, label: Self.pickLabel(for: slot))
                            .padding(.horizontal, AppSpacing.md)
                            .containerRelativeFrame(.horizontal)
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content
                                    .scaleEffect(reduceMotion || phase.isIdentity ? 1 : 0.97)
                                    .opacity(reduceMotion || phase.isIdentity ? 1 : 0.92)
                            }
                            .id(recipe.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $pickID)
            // Sideways swipes here page the dishes, not the tabs.
            .background(GeometryReader { geo in
                Color.clear.preference(key: HorizontalScrollFrameKey.self, value: [geo.frame(in: .global)])
            })
            if picks.count > 1 {
                HStack(spacing: 6) {
                    ForEach(picks) { recipe in
                        Capsule()
                            .fill((pickID ?? picks.first?.id) == recipe.id ? AppTheme.textPrimary : AppTheme.hairline)
                            .frame(width: (pickID ?? picks.first?.id) == recipe.id ? 18 : 6, height: 6)
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: pickID)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Dish \((picks.firstIndex { $0.id == (pickID ?? picks.first?.id) } ?? 0) + 1) of \(picks.count). Swipe for more.")
            }
        }
    }

    private func tonightsPick(_ recipe: Recipe, context: [Recipe], label: String) -> some View {
        NavigationLink(value: FeaturedPickTarget(recipeID: recipe.id, recipe: recipe, context: context)) {
            ZStack(alignment: .bottomLeading) {
                Color.clear
                    .aspectRatio(0.9, contentMode: .fit)
                    .overlay { RecipeCoverImage(recipe: recipe).scaledToFill() }
                    .clipped()
                VStack(alignment: .leading, spacing: 6) {
                    Text(label)
                        .font(AppFont.label(12, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color(hex: "FFB59E"))
                    Text(recipe.title)
                        .font(AppFont.display(28, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 12) {
                        Text(metaLine(recipe))
                            .font(AppFont.body(15))
                            .foregroundStyle(.white.opacity(0.86))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("Cook")
                            .font(AppFont.body(15, weight: .bold))
                            .foregroundStyle(Color(hex: "1B1A17"))
                            .padding(.horizontal, 18)
                            .frame(height: 36)
                            .background(Color(hex: "F2EFE8"), in: Capsule())
                    }
                    .padding(.top, 6)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
                .padding(.top, 52)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { frostedCardBackdrop }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .matchedTransitionSource(id: "home-pick-\(recipe.id)", in: heroZoomNamespace) { source in
                source
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .background(AppTheme.background)
            }
        }
        .buttonStyle(.plain)
        // Not a perch for the kitchen cat: she would sit on top of the featured photo.
        .accessibilityLabel("\(label.capitalized): \(recipe.title), \(metaLine(recipe))")
        .accessibilityHint("Opens the recipe")
    }

    @ViewBuilder
    private var frostedCardBackdrop: some View {
        if reduceTransparency {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black.opacity(0.68), location: 0.28),
                    .init(color: .black.opacity(0.88), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.28), location: 0.45),
                        .init(color: .black.opacity(0.55), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.55), location: 0.25),
                        .init(color: .black, location: 0.52),
                        .init(color: .black, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
    }

    private struct FeaturedPickTarget: Hashable {
        let recipeID: String
        let recipe: Recipe
        let context: [Recipe]

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.recipeID == rhs.recipeID && lhs.context.map(\.id) == rhs.context.map(\.id)
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(recipeID)
            hasher.combine(context.map(\.id))
        }
    }

    private struct ZoomNavigationTransitionModifier: ViewModifier {
        let sourceID: String
        let namespace: Namespace.ID
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func body(content: Content) -> some View {
            if reduceMotion {
                content
            } else {
                content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
            }
        }
    }

    private var thaliPool: [Recipe] {
        environment.recipes.filter { !environment.isDraft(recipeId: $0.id) && fitsRules($0) }
    }

    private func syncThali(with pool: [Recipe]) {
        guard pool.count >= 3 else {
            thaliSelection = nil
            return
        }
        let validIDs = Set(pool.map(\.id))
        if let current = thaliSelection,
           validIDs.contains(current.starter.id),
           validIDs.contains(current.main.id),
           validIDs.contains(current.dessert.id) {
            return
        }
        thaliSelection = MealCourse.pickThali(from: pool)
    }

    private func randomizeThali(from pool: [Recipe]) {
        let currentIDs = (thaliSelection?.starter.id, thaliSelection?.main.id, thaliSelection?.dessert.id)
        guard let next = MealCourse.pickThali(from: pool, avoiding: currentIDs) else { return }
        Haptics.select()
        thaliShuffleCount += 1
        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84)) {
            thaliSelection = next
        }
    }

    private func swapThaliCourse(_ course: MealCourse, in pool: [Recipe]) {
        guard let current = thaliSelection,
              let replacement = MealCourse.pickReplacement(for: course, in: pool, current: current) else { return }
        Haptics.select()
        let updated: MealCourse.ThaliSelection = switch course {
        case .starter: .init(starter: replacement, main: current.main, dessert: current.dessert)
        case .main:    .init(starter: current.starter, main: replacement, dessert: current.dessert)
        case .dessert: .init(starter: current.starter, main: current.main, dessert: replacement)
        }
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
            thaliSelection = updated
        }
    }

    // MARK: 3-Course Thali Plate

    private func thaliSection(_ thali: MealCourse.ThaliSelection, pool: [Recipe]) -> some View {
        let plateHeight = min(thaliPlateHeight, 320)
        let spacing: CGFloat = 8
        return VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Today's Thali")
                        .font(AppFont.display(22, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text("Starter · Main · Dessert")
                        .font(AppFont.body(13))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer(minLength: 8)
                Button {
                    randomizeThali(from: pool)
                } label: {
                    HStack(spacing: 6) {
                        if reduceMotion {
                            Image(systemName: "shuffle")
                                .font(.system(size: 13, weight: .bold))
                        } else {
                            Image(systemName: "shuffle")
                                .font(.system(size: 13, weight: .bold))
                                .symbolEffect(.bounce, value: thaliShuffleCount)
                        }
                        Text("Randomize")
                            .font(AppFont.body(14, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.accentInk)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(AppTheme.accentSoft, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Randomize 3-course thali")
            }
            .padding(.horizontal, AppSpacing.md)

            GeometryReader { geo in
                let innerWidth = max(0, geo.size.width - spacing)
                let mainWidth = floor(innerWidth * 0.57)
                let sideWidth = max(0, innerWidth - mainWidth)
                let sideHeight = max(0, (plateHeight - spacing) / 2)

                HStack(spacing: spacing) {
                    thaliTile(thali.main, course: .main, isPrimary: true, thali: thali, pool: pool)
                        .frame(width: mainWidth, height: plateHeight)
                    VStack(spacing: spacing) {
                        thaliTile(thali.starter, course: .starter, isPrimary: false, thali: thali, pool: pool)
                            .frame(width: sideWidth, height: sideHeight)
                        thaliTile(thali.dessert, course: .dessert, isPrimary: false, thali: thali, pool: pool)
                            .frame(width: sideWidth, height: sideHeight)
                    }
                }
            }
            .frame(height: plateHeight)
            .padding(8)
            .background { thaliTrayWell }
            .padding(10)
            .background { thaliPlateOuterRim }
            .padding(.horizontal, AppSpacing.md)
        }
    }

    /// Outer raised stoneware/lacquer rim of the 3-compartment thali plate.
    private var thaliPlateOuterRim: some View {
        let dark = colorScheme == .dark
        let rimColors = dark
            ? [Color(hex: "39302B"), Color(hex: "2A231F"), Color(hex: "1E1815")]
            : [Color(hex: "FCF9F2"), Color(hex: "EFE8DA"), Color(hex: "E1D7C4")]
        return RoundedRectangle(cornerRadius: 30, style: .continuous)
            .fill(LinearGradient(colors: rimColors, startPoint: .top, endPoint: .bottom))
            .overlay(
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(dark ? 0.16 : 0.92),
                                Color.black.opacity(dark ? 0.45 : 0.12)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.5
                    )
            )
            .shadow(color: .black.opacity(dark ? 0.42 : 0.10), radius: 14, y: 6)
            .shadow(color: .black.opacity(dark ? 0.25 : 0.05), radius: 3, y: 1)
    }

    /// Recessed bento tray bed and molded dividers that seat the three dish compartments.
    private var thaliTrayWell: some View {
        let dark = colorScheme == .dark
        let wellColor = dark ? Color(hex: "14100E") : Color(hex: "D9CFC0")
        return RoundedRectangle(cornerRadius: 21, style: .continuous)
            .fill(wellColor)
            .overlay(
                RoundedRectangle(cornerRadius: 21, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.black.opacity(dark ? 0.60 : 0.18),
                                Color.white.opacity(dark ? 0.08 : 0.65)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.5
                    )
            )
    }

    private func thaliTile(
        _ recipe: Recipe,
        course: MealCourse,
        isPrimary: Bool,
        thali: MealCourse.ThaliSelection,
        pool: [Recipe]
    ) -> some View {
        let plateList = [thali.starter, thali.main, thali.dessert]
        return Button {
            Haptics.tap()
            environment.selectRecipe(recipe, in: plateList)
        } label: {
            ZStack(alignment: .bottomLeading) {
                Color.clear
                    .overlay { RecipeCoverImage(recipe: recipe).scaledToFill() }
                    .clipped()
                VStack(alignment: .leading, spacing: 3) {
                    Text(course.eyebrow)
                        .font(AppFont.label(isPrimary ? 11 : 10, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color(hex: "FFB59E"))
                    Text(recipe.title)
                        .font(isPrimary ? AppFont.display(18, weight: .bold) : AppFont.body(14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if isPrimary {
                        let meta = metaLine(recipe)
                        if !meta.isEmpty {
                            Text(meta)
                                .font(AppFont.body(12))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                                .padding(.top, 2)
                        }
                    }
                }
                .padding(.horizontal, isPrimary ? 14 : 11)
                .padding(.bottom, isPrimary ? 14 : 10)
                .padding(.top, isPrimary ? 36 : 26)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { frostedCardBackdrop }
            }
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [.black.opacity(0.20), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 18)
                .allowsHitTesting(false)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.black.opacity(0.24), .white.opacity(0.14)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .id("\(course.rawValue)-\(recipe.id)")
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
        }
        .buttonStyle(PressableStyle())
        .contextMenu {
            Button {
                Haptics.tap()
                environment.selectRecipe(recipe, in: plateList)
            } label: {
                Label("Open \(course.title)", systemImage: "fork.knife")
            }
            Button {
                swapThaliCourse(course, in: pool)
            } label: {
                Label("Swap \(course.title)", systemImage: "shuffle")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(course.title): \(recipe.title)")
        .accessibilityHint("Opens recipe. Hold to swap this course.")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Suggested for you (top 3, See all for the rest)

    private func suggestedList(_ recipes: [Recipe]) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            sectionHeader("Suggested for you") { openList("Suggested for you", recipes) }
            VStack(spacing: 0) {
                ForEach(Array(recipes.prefix(3).enumerated()), id: \.element.id) { index, recipe in
                    recipeRow(recipe, rank: nil,
                              detail: environment.suggestionReasons[recipe.id] ?? metaLine(recipe),
                              context: recipes, last: index == min(recipes.count, 3) - 1)
                }
            }
            .padding(.horizontal, AppSpacing.md)
        }
    }

    /// Small photo, title (up to 2 lines), one grey line, and a chevron. `rank` numbers a ranked list.
    private func recipeRow(_ recipe: Recipe, rank: Int?, detail: String, context: [Recipe], last: Bool) -> some View {
        Button {
            Haptics.tap()
            environment.selectRecipe(recipe, in: context)
        } label: {
            HStack(spacing: 12) {
                if let rank {
                    Text("\(rank)")
                        .font(AppFont.body(17, weight: .bold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .monospacedDigit()
                        .frame(width: 18)
                }
                Color.clear
                    .frame(width: 64, height: 64)
                    .overlay { RecipeCoverImage(recipe: recipe).scaledToFill() }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(recipe.title)
                        .font(AppFont.body(16, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(AppFont.body(13))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) {
                if !last {
                    Rectangle().fill(AppTheme.separator).frame(height: 1)
                        .padding(.leading, rank == nil ? 76 : 106)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rank.map { "\($0). \(recipe.title), \(detail)" } ?? "\(recipe.title), \(detail)")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Fresh in your Circle (photo cards)

    private func freshRow(_ recipes: [Recipe]) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            sectionHeader("Fresh in your Circle") { openList("Fresh in your Circle", freshFeedRecipes.filter(fitsRules)) }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: AppSpacing.md) {
                    ForEach(recipes) { recipe in
                        FreshCard(recipe: recipe) { environment.selectRecipe(recipe, in: recipes) }
                            .reportsCardFrame(id: "fresh-\(recipe.id)", liked: environment.isLiked(recipeId: recipe.id))
                    }
                }
                .padding(.horizontal, AppSpacing.md)
            }
            .scrollClipDisabled()
            .background(GeometryReader { geo in
                Color.clear.preference(key: HorizontalScrollFrameKey.self, value: [geo.frame(in: .global)])
            })
        }
    }

    // MARK: Under 20 minutes (ranked)

    private func quickList(_ recipes: [Recipe]) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            sectionHeader("Under 20 minutes") { openList("Under 20 minutes", recipes) }
            VStack(spacing: 0) {
                ForEach(Array(recipes.prefix(3).enumerated()), id: \.element.id) { index, recipe in
                    recipeRow(recipe, rank: index + 1, detail: metaLine(recipe), context: recipes,
                              last: index == min(recipes.count, 3) - 1)
                }
            }
            .padding(.horizontal, AppSpacing.md)
        }
    }

    // MARK: From the community (2 × 2)

    private func communityGrid(_ recipes: [Recipe]) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            sectionHeader("From the community") { showCommunity = true }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: AppSpacing.md, alignment: .top),
                                GridItem(.flexible(), spacing: AppSpacing.md, alignment: .top)], spacing: AppSpacing.md) {
                ForEach(recipes) { recipe in
                    SuggestedGridCard(recipe: recipe) { environment.selectRecipe(recipe, in: recipes) }
                        .reportsCardFrame(id: "comm-\(recipe.id)", liked: environment.isLiked(recipeId: recipe.id))
                }
            }
            .padding(.horizontal, AppSpacing.md)
            Button {
                Haptics.tap(); showCommunity = true
            } label: {
                Text("See all recipes")
                    .font(AppFont.body(15, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .padding(.horizontal, 22)
                    .frame(height: 44)
                    .background(AppTheme.accentSoft, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .frame(maxWidth: .infinity)
            .padding(.top, AppSpacing.xs)
        }
    }

    // MARK: Lists behind the sections

    /// Other people's recipes. Your own (written or imported) live in Your Library.
    private var communityRecipes: [Recipe] {
        environment.recipes.filter {
            !environment.isDraft(recipeId: $0.id) && !environment.isOwner(of: $0) && !$0.isImportedFromSocial
        }
    }

    // MARK: Your Library

    /// "Your Library ›" and your most recent recipes. The arrow opens the full library
    /// (All, Imported, Saved, Liked, Created).
    private func librarySection(_ mine: [Recipe]) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Button {
                Haptics.tap(); libraryFilter = .all
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Your Library")
                        .font(AppFont.display(22, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Your Library, \(mine.count) recipes")
            .accessibilityHint("Opens all your imported, saved, liked and written recipes")
            .padding(.horizontal, AppSpacing.md)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: AppSpacing.md) {
                    ForEach(Array(mine.prefix(Self.railLimit))) { recipe in
                        FreshCard(recipe: recipe) { environment.selectRecipe(recipe, in: mine) }
                            .reportsCardFrame(id: "lib-\(recipe.id)", liked: environment.isLiked(recipeId: recipe.id))
                    }
                }
                .padding(.horizontal, AppSpacing.md)
            }
            .scrollClipDisabled()
            .background(GeometryReader { geo in
                Color.clear.preference(key: HorizontalScrollFrameKey.self, value: [geo.frame(in: .global)])
            })
        }
    }
}

// MARK: - Brand mark (coral chef-hat)

// MARK: - SwiftUI View Component
struct BrandMark: View {
    var body: some View {
        ChefHatLogo(size: 28)
    }
}

// MARK: - Section header with optional "View all"

// MARK: - SwiftUI View Component
struct HomeSectionHeader: View {
    let title: String
    var showViewAll: Bool = false
    var onViewAll: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(AppFont.display(20, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
            if showViewAll {
                Button {
                    Haptics.tap()
                    onViewAll?()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View all")
            }
            Spacer()
        }
    }
}

// MARK: - Creator chip

// MARK: - SwiftUI View Component
struct CreatorChip: View {
    let creator: Creator
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let following = environment.isFollowing(creatorHandle: creator.handle)
        VStack(spacing: 6) {
            Circle()
                .fill(AppTheme.accentSoft)
                .frame(width: 64, height: 64)
                .overlay(
                    Text(creator.initials)
                        .font(AppFont.serif(20, weight: .bold))
                        .foregroundStyle(AppTheme.accentInk)
                )
                .overlay(Circle().stroke(following ? AppTheme.accent : AppTheme.hairline, lineWidth: following ? 2 : 1).padding(-3))
            HStack(spacing: 3) {
                Text(creator.handle)
                    .font(AppFont.body(12, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(AppTheme.accentInk)
            }
        }
        .frame(width: 76)
    }
}

// MARK: - Fresh card (horizontal)

/// Full-cover overlay for a recipe card: a like heart pinned bottom-right (like straight from the
/// grid) PLUS the same Instagram heart-burst the recipe page shows — a big heart that pops and
/// floats up, centred over the card photo, when you like. Applied as `.overlay { … }` on the cover.
struct CardLikeOverlay: View {
    let recipeId: String
    var onSingleTap: (() -> Void)? = nil
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showBurst = false
    @State private var burstScale: CGFloat = 0.2
    @State private var burstOpacity: Double = 0
    @State private var burstY: CGFloat = 0

    var body: some View {
        ZStack {
            Color.white.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    let liked = environment.isLiked(recipeId: recipeId)
                    if !liked {
                        Haptics.select()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) {
                            environment.toggleLikeRecipe(id: recipeId)
                        }
                    }
                    triggerBurst()
                }
                .onTapGesture(count: 1) {
                    if let onSingleTap {
                        Haptics.tap()
                        onSingleTap()
                    }
                }

            if showBurst {
                Image(systemName: "heart.fill")
                    .font(.system(size: 54, weight: .bold))
                    .foregroundStyle(
                        LinearGradient(colors: [Color(hex: "FF2D55"), Color(hex: "FF375F"), Color(hex: "FF7A00")],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                    .scaleEffect(burstScale)
                    .opacity(burstOpacity)
                    .offset(y: burstY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    heartButton
                }
            }
        }
    }

    private var heartButton: some View {
        let liked = environment.isLiked(recipeId: recipeId)
        return Button {
            let wasLiked = liked
            Haptics.select()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) {
                environment.toggleLikeRecipe(id: recipeId)
            }
            if !wasLiked { triggerBurst() }   // burst only when liking (matches the recipe page)
        } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(liked ? Color.red : .white)
                .padding(7)
                .background(.black.opacity(0.32), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                .scaleEffect(liked ? 1.08 : 1)
        }
        .buttonStyle(.plain)
        .padding(8)
        .accessibilityLabel(liked ? "Unlike recipe" : "Like recipe")
    }

    private func triggerBurst() {
        guard !reduceMotion else { return }
        showBurst = true; burstScale = 0.2; burstOpacity = 0.95; burstY = 0
        withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { burstScale = 1.15 }
        withAnimation(.easeInOut(duration: 0.45).delay(0.3)) {
            burstScale = 1.3; burstOpacity = 0; burstY = -22
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { showBurst = false }
    }
}

// MARK: - SwiftUI View Component
struct FreshCard: View {
    let recipe: Recipe
    let onTap: () -> Void
    @Environment(AppEnvironment.self) private var environment
    @ScaledMetric(relativeTo: .body) private var titleSlotHeight: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .frame(maxWidth: .infinity)
                .aspectRatio(1 / 0.78, contentMode: .fit)
                .overlay {
                    RecipeCoverImage(recipe: recipe)
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if recipe.visibility == .followers {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(AppTheme.accentInk)
                            .padding(6)
                            .background(AppTheme.accentSoft.opacity(0.9), in: Circle())
                            .padding(8)
                    }
                }
                .overlay { CardLikeOverlay(recipeId: recipe.id, onSingleTap: onTap) }
                .reportsCardFrame(id: "sugg-\(recipe.id)", liked: environment.isLiked(recipeId: recipe.id))
            Text(recipe.title)
                .font(AppFont.body(15, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: titleSlotHeight, alignment: .topLeading)
            CreatorLine(handle: recipe.ownerUsername)
            MetaLine(recipe: recipe)
        }
        // Derive the rail card width from its actual scroll viewport. Screen bounds are too wide
        // when this view is rotated or shown in an iPad multitasking window.
        .containerRelativeFrame(.horizontal) { width, _ in
            max(112, (width - AppSpacing.md * 3) / 2 - 24)
        }
        .contentShape(Rectangle())
        .onTapGesture { Haptics.tap(); onTap() }
        .contextMenu {
            let saved = environment.isSaved(recipeId: recipe.id)
            Button {
                Haptics.select()
                environment.toggleSaveRecipe(id: recipe.id)
            } label: {
                Label(saved ? "Remove from Saved" : "Save Recipe", systemImage: saved ? "bookmark.fill" : "bookmark")
            }
            Button {
                Haptics.tap()
                environment.selectRecipe(recipe)
            } label: {
                Label("View Details", systemImage: "eye")
            }
            if environment.canDelete(recipe) {
                Button(role: .destructive) {
                    environment.deleteOwnedRecipe(id: recipe.id)
                } label: {
                    Label("Delete from Library", systemImage: "trash")
                }
            }
        }
    }
}

// MARK: - Library card (grid)

// MARK: - SwiftUI View Component
struct LibraryCard: View {
    let recipe: Recipe
    /// Reserve two title lines so cards in a row line up. Off when the card stands alone.
    var reservesTitleLines = true
    let onTap: () -> Void
    @Environment(AppEnvironment.self) private var environment
    @ScaledMetric(relativeTo: .body) private var titleSlotHeight: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Definite 1.1 aspect box so every card's cover is the SAME height (the cover() helper is a
            // GeometryReader with no intrinsic size, so it needs a sized container to fill).
            // One frame for every cover. A reel still and a square studio photo otherwise
            // size the cell differently and the grid stops lining up.
            Color.clear
                .frame(maxWidth: .infinity)
                .aspectRatio(1 / 0.78, contentMode: .fit)
                .overlay {
                    RecipeCoverImage(recipe: recipe)
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    Circle()
                        .fill(AppTheme.accentSoft)
                        .frame(width: 34, height: 34)
                        .overlay(
                            Text(recipe.ownerUsername?.replacingOccurrences(of: "@", with: "").prefix(2).uppercased() ?? "CC")
                                .font(AppFont.serif(12, weight: .bold))
                                .foregroundStyle(AppTheme.accentInk)
                        )
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .padding(10)
                }
                .overlay(alignment: .topTrailing) {
                    if recipe.visibility == .followers {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(AppTheme.accentInk)
                            .padding(6)
                            .background(AppTheme.accentSoft.opacity(0.9), in: Circle())
                            .padding(8)
                    }
                }
                .overlay { CardLikeOverlay(recipeId: recipe.id, onSingleTap: onTap) }
                .reportsCardFrame(id: "sugg-\(recipe.id)", liked: environment.isLiked(recipeId: recipe.id))
            Text(recipe.title)
                .font(AppFont.body(15, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: reservesTitleLines ? titleSlotHeight : nil, alignment: .topLeading)
            CreatorLine(handle: recipe.ownerUsername)
            MetaLine(recipe: recipe)
        }
        .contentShape(Rectangle())
        .onTapGesture { Haptics.tap(); onTap() }
        .contextMenu {
            let saved = environment.isSaved(recipeId: recipe.id)
            Button {
                Haptics.select()
                environment.toggleSaveRecipe(id: recipe.id)
            } label: {
                Label(saved ? "Remove from Saved" : "Save Recipe", systemImage: saved ? "bookmark.fill" : "bookmark")
            }
            Button {
                Haptics.tap()
                environment.selectRecipe(recipe)
            } label: {
                Label("View Recipe", systemImage: "fork.knife")
            }
            if environment.canDelete(recipe) {
                Button(role: .destructive) {
                    environment.deleteOwnedRecipe(id: recipe.id)
                } label: {
                    Label("Delete from Library", systemImage: "trash")
                }
            }
        }
    }
}

// MARK: - Suggested-grid card

/// A cell-filling card for the Suggested for You vertical grid. Mirrors FreshCard's layout —
/// hero, title, creator, meta — but drops the hardcoded `cardWidth` so the card expands to fill
/// its LazyVGrid cell. Reason chip renders underneath when present.
struct SuggestedGridCard: View {
    let recipe: Recipe
    let onTap: () -> Void
    @Environment(AppEnvironment.self) private var environment
    @ScaledMetric(relativeTo: .body) private var titleSlotHeight: CGFloat = 40
    @ScaledMetric(relativeTo: .body) private var reasonSlotHeight: CGFloat = 28

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Fixed aspect box so every card's cover has the SAME height regardless of the
            // source image's intrinsic ratio — stops the top row from looking stunted.
            Color.clear
                .frame(maxWidth: .infinity)
                .aspectRatio(1 / 0.78, contentMode: .fit)
                .overlay {
                    RecipeCoverImage(recipe: recipe)
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if recipe.visibility == .followers {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(AppTheme.accentInk)
                            .padding(6)
                            .background(AppTheme.accentSoft.opacity(0.9), in: Circle())
                            .padding(8)
                    }
                }
                .overlay { CardLikeOverlay(recipeId: recipe.id, onSingleTap: onTap) }
                .reportsCardFrame(id: "sugg-\(recipe.id)", liked: environment.isLiked(recipeId: recipe.id))
            Text(recipe.title)
                .font(AppFont.body(15, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: titleSlotHeight, alignment: .topLeading)
            CreatorLine(handle: recipe.ownerUsername)
            MetaLine(recipe: recipe)
            // Reserve a fixed slot for the reason chip so every card is the SAME height — a card
            // without a chip (user's own uploads, no reason attached) used to collapse upward and
            // misalign the grid row next to a card that had a chip. Empty when no reason.
            Group {
                if let why = environment.suggestionReasons[recipe.id] {
                    SuggestionReasonChip(text: why).lineLimit(2)
                } else {
                    // Fixed height: a bare Color.clear grows to fill the row and shrinks the photo.
                    Color.clear.frame(height: reasonSlotHeight)
                }
            }
            .frame(maxWidth: .infinity, minHeight: reasonSlotHeight, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Keep the card at its own height so a taller neighbour can't stretch or squeeze it.
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .onTapGesture { Haptics.tap(); onTap() }
    }
}

// MARK: - Suggested-rail card (bigger than the grid card)

/// Wider sibling of `SuggestedGridCard` for the "More picks" horizontal rail. Deliberately
/// larger than the grid card (240pt vs ~170pt) so the rail reads as featured content instead
/// of a demotion. Same inner shape — hero, title, creator, meta, optional reason chip.
struct SuggestedRailCard: View {
    let recipe: Recipe
    let onTap: () -> Void
    @Environment(AppEnvironment.self) private var environment
    @ScaledMetric(relativeTo: .body) private var titleSlotHeight: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var reasonSlotHeight: CGFloat = 28

    static let cardWidth: CGFloat = 240

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Color.clear
                .frame(width: Self.cardWidth)
                .aspectRatio(1 / 0.72, contentMode: .fit)
                .overlay {
                    RecipeCoverImage(recipe: recipe)
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if recipe.visibility == .followers {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(AppTheme.accentInk)
                            .padding(6)
                            .background(AppTheme.accentSoft.opacity(0.9), in: Circle())
                            .padding(8)
                    }
                }
                .overlay { CardLikeOverlay(recipeId: recipe.id, onSingleTap: onTap) }
                .reportsCardFrame(id: "sugg-\(recipe.id)", liked: environment.isLiked(recipeId: recipe.id))
            Text(recipe.title)
                .font(AppFont.body(16, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: titleSlotHeight, alignment: .topLeading)
            CreatorLine(handle: recipe.ownerUsername)
            MetaLine(recipe: recipe)
            Group {
                if let why = environment.suggestionReasons[recipe.id] {
                    SuggestionReasonChip(text: why).lineLimit(2)
                } else {
                    // Fixed height: a bare Color.clear grows to fill the row and shrinks the photo.
                    Color.clear.frame(height: reasonSlotHeight)
                }
            }
            .frame(maxWidth: .infinity, minHeight: reasonSlotHeight, alignment: .topLeading)
        }
        .frame(width: Self.cardWidth, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { Haptics.tap(); onTap() }
    }
}

// MARK: - Cover image helper

@ViewBuilder
func cover(_ recipe: Recipe) -> some View {
    GeometryReader { geo in
        RecipeCoverImage(recipe: recipe)
            .scaledToFill()
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
    }
}

// MARK: - SwiftUI View Component
struct CreatorLine: View {
    let handle: String?
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 16

    var body: some View {
        HStack(spacing: 3) {
            Text(handle ?? "@cravecircle")
                .font(AppFont.body(12, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 10))
                .foregroundStyle(AppTheme.accentInk)
        }
        .frame(height: rowHeight, alignment: .leading)
    }
}

// MARK: - SwiftUI View Component
struct MetaLine: View {
    let recipe: Recipe
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 16

    var body: some View {
        let parts = [
            recipe.servings.map { "\($0) servings" },
            recipe.cookTime.map { "\($0) cook" }
        ].compactMap { $0 }
        Text(parts.joined(separator: " · "))
            .font(AppFont.body(11, weight: .medium))
            .foregroundStyle(AppTheme.accentInk)
            .lineLimit(1)
            .frame(height: rowHeight, alignment: .leading)
            .accessibilityHidden(parts.isEmpty)
    }
}

// MARK: - Empty state

// MARK: - SwiftUI View Component
struct EmptyRecipesState: View {
    let onImport: () -> Void
    var body: some View {
        VStack(spacing: AppSpacing.md) {
            Image(systemName: "fork.knife")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(AppTheme.textTertiary)
            Text("No recipes yet")
                .font(AppFont.display(20, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("Paste a reel link and CraveCircle turns it into a recipe you can actually cook.")
                .font(AppFont.body(15))
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
            PillButton(title: "Import a recipe", systemImage: "square.and.arrow.down", kind: .filled, action: onImport)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, AppSpacing.xxl)
        .padding(.horizontal, AppSpacing.md)
    }
}

// MARK: - Sample creators (scaffold until social backend)

struct Creator: Identifiable {
    let id = UUID()
    let handle: String
    let name: String?
    let initials: String

    init(handle: String, name: String? = nil) {
        self.handle = handle
        self.name = name
        let clean = handle.replacingOccurrences(of: "@", with: "")
        self.initials = String(clean.prefix(2)).uppercased()
    }

    static let samples: [Creator] = [
        .init(handle: "@nada_dl", name: "Nada Al-Hassan"),
        .init(handle: "@Aditya.Gupta", name: "Aditya Gupta"),
        .init(handle: "@Kristy.Graver", name: "Kristy Graver"),
        .init(handle: "@Sanjeev.Kapoor", name: "Sanjeev Kapoor"),
        .init(handle: "@zaatarandzeal", name: "Zaatar & Zeal"),
        .init(handle: "@priyacooks", name: "Priya Menon"),
        .init(handle: "@deveats", name: "Dev Sharma"),
        .init(handle: "@aishaskitchen", name: "Aisha Khan"),
        .init(handle: "@chefbot", name: "Chef Bot"),
        .init(handle: "@aicookbook", name: "CraveCircle")
    ]
}

/// Seeded splitmix64, so one seed always yields the same Fresh order.
struct FeedShuffleRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
