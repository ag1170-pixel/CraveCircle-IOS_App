//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: RecipeDetailScreen.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Comprehensive full-screen recipe presentation and interactive cooking guide.
//
// 2. ARCHITECTURAL ROLE:
//    Displays recipe header photo, dynamic serving size scaler, macro nutrition ring, grouped ingredients with grocery sync, and step-by-step cooking directions.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "RecipeDetailScreen is the recipe hub. Users can scale servings on the fly to automatically recalculate ingredient quantities and nutrition macros, add all ingredients to their Grocery list in one tap, or launch hands-free Cook Mode."
//
// ==============================================================================
//

//
//  RecipeDetailScreen.swift
//  CraveCircle (AICookBook)
//
//  The hero screen. Fusion direction: full-bleed food photography leads, editorial
//  oversized title, HIG-native controls underneath. Stretchy parallax header, glass
//  overlay buttons, the house segmented control, and checkable ingredient and direction rows.
//  Full light + dark parity; honors Reduce Motion.
//

import SwiftUI

// MARK: - SwiftUI View Component
struct RecipeDetailScreen: View {
    @State private var recipe: Recipe

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @Binding var tab: Int                            // 0 = Ingredients, 1 = Directions (owned by the pager)
    private let onSwitchRecipe: ((Int) -> Void)?     // +1 next / -1 prev — swipe OUTSIDE the segment region
    @State private var checkedIngredients: Set<String> = []
    @State private var checkedSteps: Set<Int> = []
    @State private var directionTimerStore = RecipeDirectionTimerStore()
    @State private var showDirectionTimers = false
    @State private var descriptionExpanded = false
    @State private var descFullHeight: CGFloat = 0        // natural height of the full description
    @State private var descClampedHeight: CGFloat = 0     // height when clamped to 3 lines
    @State private var servings: Int
    @State private var showCook = false
    @State private var showNutrition = false
    @State private var showEdit = false
    @State private var showShareSheet = false
    @State private var showCreatorSheet = false
    @State private var showMealPlanner = false
    @State private var showWatchReel = false
    @State private var originalPage: IdentifiableURL?
    @State private var showComments = false

    /// "Comments" or "Comments · 3" in the ⋯ menu.
    private var commentsMenuTitle: String {
        let count = environment.comments(for: recipe.id).count
        return count > 0 ? "Comments · \(count)" : "Comments"
    }
    @State private var showDeleteConfirm = false
    @AppStorage(LanguagePrefs.key) private var preferredLang = LanguagePrefs.default.rawValue
    @AppStorage(IndianIngredientNames.key) private var indianNames = false   // redraws when Profile switch changes
    @State private var showGroceryBanner = false
    @State private var showHeartBurst = false
    @State private var heartBurstScale: CGFloat = 0.2
    @State private var heartBurstOpacity: Double = 0.0
    @State private var heartBurstY: CGFloat = 0
    @State private var showOriginalRecipeInfo = false
    @State private var showReportSheet = false
    @State private var community: CommunityRequest?
    @State private var showCustomizationMenu = false
    @State private var showScaleRecipeSheet = false
    @State private var showAddToGrocerySheet = false
    @State private var groceryBannerText = ""
    @State private var bannerUndo: (() -> Void)? = nil   // "Undo" on the banner when set
    @State private var bannerToken = UUID()             // a newer banner keeps its own timer
    @State private var viewStartTime: Date? = nil
    @State private var galleryIndex = 0
    @State private var galleryFrame: CGRect = .zero   // hero gallery's rect (in "detail" space)
    @State private var segmentFrame: CGRect = .zero   // Ingredients/Directions box rect (in "detail" space)
    /// When a finger last dragged 25pt or more. A row under a sideways swipe must not get ticked:
    /// the scroll view only cancels a row's tap on vertical drags.
    @State private var lastDragAt = Date.distantPast
    private var justDragged: Bool { Date().timeIntervalSince(lastDragAt) < 0.3 }
    @State private var topBarGlass = false            // frosted strip only once content is under the buttons

    private let heroHeight: CGFloat = 380

    init(recipe: Recipe, tab: Binding<Int> = .constant(0), onSwitchRecipe: ((Int) -> Void)? = nil) {
        _recipe = State(initialValue: recipe)
        _tab = tab
        self.onSwitchRecipe = onSwitchRecipe
        _servings = State(initialValue: recipe.servings ?? 2)
    }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if environment.canView(recipe) {
                        content
                    } else {
                        followGate
                    }
                }
            }
            .coordinateSpace(name: "scroll")
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y > 8
            } action: { _, show in
                guard show != topBarGlass else { return }
                if reduceMotion { topBarGlass = show }
                else { withAnimation(.easeOut(duration: 0.2)) { topBarGlass = show } }
            }
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentSize.height > geo.containerSize.height
                    && geo.contentOffset.y + geo.containerSize.height >= geo.contentSize.height - 40
            } action: { _, atBottom in
                if atBottom { environment.offerImportFeedbackIfEarned(recipeId: recipe.id) }
            }

            ZStack(alignment: .top) {
                if topBarGlass {
                    Rectangle()
                        .fill(reduceTransparency ? AnyShapeStyle(AppTheme.surface) : AnyShapeStyle(.ultraThinMaterial))
                        .frame(height: safeTopInset() + 52)
                        .ignoresSafeArea(edges: .top)
                        .allowsHitTesting(false)
                }
            }
        }
        .doodleScreenBackground()   // static wallpaper behind the scroll
        .ignoresSafeArea(edges: .top)
        // Like, Share and More sit in the navigation bar beside Back. Drawn as a floating overlay
        // they were under the transparent bar, which took every tap.
        .toolbar { topControls }
        // One number per dish: on the grocery list, the page shows the list's servings, and a
        // change on either side follows the other.
        .onChange(of: environment.groceryServings(for: recipe), initial: true) { _, onList in
            if let onList, onList != servings { servings = onList }
        }
        .onChange(of: servings) { old, new in
            guard let onList = environment.groceryServings(for: recipe), onList != new else { return }
            environment.setGroceryServings(recipe: recipe, to: new)
            SwiggyCartSync.shared.follow(environment.groceryItems, baseServings: environment.groceryBaseServings)
            let dish = GrocerySort.shortDishName(recipe.title)
            showBanner("Your list now cooks \(dish) for \(new)", undo: {
                environment.setGroceryServings(recipe: recipe, to: onList)
                SwiggyCartSync.shared.follow(environment.groceryItems, baseServings: environment.groceryBaseServings)
                servings = onList
            })
        }
        .task(id: recipe.id) {
            environment.refreshAuthoritativeNutrition(for: recipe)
            await environment.refreshLikeCount(for: recipe.id)
        }
        // `initial`: a recipe opened before (estimate already cached) has its numbers ready before
        // this screen appears, so there is no later change to wait for.
        .onChange(of: environment.selectedRecipe, initial: true) { _, selected in
            takeLatestText(selected)
            guard let selected, selected.id == recipe.id, selected.nutrition != recipe.nutrition else { return }
            // A refresh from the server brings the stored estimate back. Numbers already worked
            // out from the ingredients (they carry a breakdown) are not swapped for it.
            if recipe.nutrition?.breakdown?.isEmpty == false,
               let incoming = selected.nutrition, incoming.estimated, incoming.breakdown?.isEmpty != false { return }
            recipe.nutrition = selected.nutrition
        }
        .coordinateSpace(.named("detail"))
        // Disable iOS 26's content-wide pop recognizer. The native edge-back gesture remains
        // available, while centered swipes are handled by the tab or recipe pager below.
        .background(ContentPopGesture(enabled: false))
        .simultaneousGesture(
            DragGesture(minimumDistance: 25, coordinateSpace: .named("detail"))
                .onChanged { _ in lastDragAt = Date() }
                .onEnded { value in
                    lastDragAt = Date()
                    guard !showCustomizationMenu,
                          value.startLocation.x > 32,
                          abs(value.translation.width) > abs(value.translation.height) * 1.3,
                          abs(value.translation.width) > 50 else { return }

                    if segmentFrame.contains(value.startLocation) {
                        let next = value.translation.width < 0 ? 1 : 0   // left → Directions, right → Ingredients
                        guard next != tab else { return }
                        withAnimation(reduceMotion ? nil : AppMotion.snappy) { tab = next }
                        Haptics.select()
                        return
                    }

                    // The hero has its own photo pager. Let it move between photos first;
                    // when it is already at that end, the same swipe can change recipes.
                    if galleryFrame.contains(value.startLocation) {
                        let images = recipe.galleryImages
                        let canChangePhoto = images.count > 1 && (
                            (value.translation.width < 0 && galleryIndex < images.count - 1)
                                || (value.translation.width > 0 && galleryIndex > 0)
                        )
                        if canChangePhoto { return }
                    }

                    onSwitchRecipe?(value.translation.width < 0 ? 1 : -1) // left → next, right → previous
                }
        )
        .overlay(alignment: .bottom) {
            if showGroceryBanner {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.green)
                    Text(groceryBannerText)
                        .font(AppFont.body(14, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    if let undo = bannerUndo {
                        Button("Undo") {
                            Haptics.tap()
                            bannerUndo = nil
                            withAnimation { showGroceryBanner = false }
                            undo()
                        }
                        .font(AppFont.body(14, weight: .bold))
                        .foregroundStyle(AppTheme.brand)
                    }
                }
                .padding(.horizontal, AppSpacing.md)
                .padding(.vertical, 12)
                .background(AppTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                .padding(.bottom, 88)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if showOriginalRecipeInfo {
                HStack(spacing: 9) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color(hex: "FFB340"))
                        .font(.system(size: 15, weight: .bold))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Chef's Original Recipe")
                            .font(AppFont.body(13, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("Handcrafted & published directly on CraveCircle.")
                            .font(AppFont.body(12))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
                .padding(.horizontal, AppSpacing.md)
                .padding(.bottom, 88)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay {
            if showCustomizationMenu {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .onTapGesture {
                        withAnimation(reduceMotion ? .none : AppMotion.snappy) {
                            showCustomizationMenu = false
                        }
                    }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            customizationFloatingMenu
                .padding(.trailing, 20)
                .padding(.bottom, 24)
        }
        .overlay(alignment: .bottomLeading) {
            activeDirectionTimersButton
                .padding(.leading, 16)
                .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .fullScreenCover(isPresented: $showCook) {
            FlashcardCookScreen(recipe: recipe)
        }
        .onChange(of: showCook) { _, cooking in
            guard !cooking else { return }
            // Wait for the cook cover to finish closing before a sheet can present.
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                environment.offerImportFeedbackIfEarned(recipeId: recipe.id)
            }
        }
        .fullScreenCover(isPresented: $showNutrition) {
            NutritionScreen(recipe: recipe)
        }
        .sheet(isPresented: $showMealPlanner) {
            MealPlanPickerSheet(recipe: recipe)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showDirectionTimers) {
            DirectionTimerListSheet(store: directionTimerStore, recipeID: recipe.id)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $showEdit) {
            RecipeEditScreen(recipe: $recipe, onSave: { environment.updateRecipe($0) })
                .environment(environment)
        }
        .sheet(isPresented: $showComments) {
            NavigationStack {
                ScrollView {
                    RecipeCommentsSection(recipeId: recipe.id)
                        .padding(.horizontal, AppSpacing.md)
                        .padding(.top, AppSpacing.md)
                        .padding(.bottom, AppSpacing.xl)
                }
                .background(AppScreenBackground())
                .navigationTitle("Comments")
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.fraction(0.75), .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $originalPage) { page in
            SafariView(url: page.url)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showWatchReel) {
            SafariView(url: recipe.reelUrl)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showShareSheet) {
            RecipeShareSheet(recipe: recipe)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showCreatorSheet) {
            if let handle = recipe.ownerUsername {
                CreatorProfileSheet(handle: handle, name: nil)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .communityActions($community)
        .sheet(isPresented: $showReportSheet) {
            ReportIssueSheet(recipe: recipe)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showScaleRecipeSheet) {
            ScaleRecipeSheet(recipe: recipe, servings: $servings)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAddToGrocerySheet) {
            AddToGrocerySheet(
                recipe: recipe,
                initialServings: servings,
                onAdded: { count in
                    showBanner("Added \(count) items to Grocery List!")
                },
                onUpdated: { people in
                    showBanner("Updated to \(people) \(people == 1 ? "serving" : "servings") on your list")
                }
            )
            .environment(environment)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .alert("Delete this recipe?", isPresented: $showDeleteConfirm) {
            Button("Delete", role: .destructive) {
                Haptics.success()
                environment.deleteOwnedRecipe(id: recipe.id)
                environment.dismissRecipeDetail()
            }
            Button("Back", role: .cancel) {}
        } message: {
            Text("This removes the recipe you imported from your library. You can't undo this.")
        }
        .onAppear {
            viewStartTime = Date()
        }
        .onDisappear {
            if let start = viewStartTime {
                let duration = Int(Date().timeIntervalSince(start))
                environment.logInteraction(recipeId: recipe.id, eventType: "view", durationSeconds: duration)
            }
        }
    }

    // MARK: Stretchy parallax hero

    private var header: some View {
        GeometryReader { geo in
            let minY = geo.frame(in: .named("scroll")).minY
            let stretch = max(0, minY)
            let height = heroHeight + (reduceMotion ? 0 : stretch)

            ZStack(alignment: .bottom) {
                heroImage
                    .frame(width: geo.size.width, height: height)
                    .clipped()
                    .blur(radius: environment.canView(recipe) ? 0 : 20)
                    .offset(y: reduceMotion ? 0 : -stretch)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        if !environment.isLiked(recipeId: recipe.id) {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                                environment.toggleLikeRecipe(id: recipe.id)
                            }
                        }
                        triggerHeartBurst()
                    }

                // Instagram Double-Tap Heart Burst Animation
                if showHeartBurst {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 92, weight: .bold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color(hex: "FF2D55"), Color(hex: "FF375F"), Color(hex: "FF7A00")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: .black.opacity(0.4), radius: 14, x: 0, y: 6)
                        .scaleEffect(heartBurstScale)
                        .opacity(heartBurstOpacity)
                        .offset(y: heartBurstY)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                AppTheme.heroScrim
                    .frame(height: height * 0.65)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .offset(y: reduceMotion ? 0 : -stretch)
                    .allowsHitTesting(false)

                heroFooter
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.bottom, 14)
                    .offset(y: reduceMotion ? 0 : -stretch)
            }
        }
        .frame(height: heroHeight)
    }

    @ViewBuilder private var heroImage: some View {
        let imgs = recipe.galleryImages
        if imgs.count > 1 {
            ZStack(alignment: .top) {
                TabView(selection: $galleryIndex) {
                    ForEach(imgs.indices, id: \.self) { i in
                        RecipeCoverImage(urlString: imgs[i], recipeId: recipe.id, title: recipe.title)
                            .scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                            .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                // Page dots at the top (clear of the creator footer at the bottom).
                HStack(spacing: 6) {
                    ForEach(imgs.indices, id: \.self) { i in
                        Capsule()
                            .fill(.white.opacity(i == galleryIndex ? 1 : 0.45))
                            .frame(width: i == galleryIndex ? 18 : 6, height: 6)
                            .animation(AppMotion.snappy, value: galleryIndex)
                    }
                }
                .padding(.top, safeTopInset() + 10)
                .shadow(color: .black.opacity(0.3), radius: 3)
            }
            // Report the gallery's rect so the screen-level swipe (Ingredients⇄Directions) ignores
            // swipes that start here — they page the photos instead of switching the tab.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("detail")) } action: { galleryFrame = $0 }
        } else {
            RecipeCoverImage(recipe: recipe)
                .scaledToFill()
        }
    }

    private var heroFooter: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                Haptics.tap()
                showCreatorSheet = true
            } label: {
                HStack(spacing: 8) {
                    CreatorAvatarView(handle: recipe.ownerUsername, size: 36)
                    Text(recipe.ownerUsername ?? "@cravecircle")
                        .font(AppFont.body(15, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 3, x: 0, y: 1)
                        .lineLimit(1)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())

            // Small Follow pill next to the creator handle in the hero. Hidden on your own recipe
            // or when the recipe has no creator. Restored from commit 9de0d4a.
            if let handle = recipe.ownerUsername, !environment.isOwner(of: recipe) {
                let following = environment.isFollowing(creatorHandle: handle)
                Button {
                    Haptics.select()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.65)) {
                        environment.toggleFollow(creatorHandle: handle)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: following ? "checkmark" : "person.badge.plus")
                            .font(.system(size: 11, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(following ? "Following" : "Follow")
                            .font(AppFont.body(12, weight: .bold))
                    }
                    .foregroundStyle(AppTheme.onBrand)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .frame(minHeight: 28)
                    .background(
                        following
                            ? (reduceTransparency ? AnyShapeStyle(AppTheme.surfaceElevated) : AnyShapeStyle(.ultraThinMaterial))
                            : AnyShapeStyle(AppTheme.brand),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().stroke(.white.opacity(following ? 0.35 : 0.25), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.25), radius: 4, x: 0, y: 2)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
            }

            Spacer(minLength: 4)

            if recipe.isImportedFromSocial {
                Button {
                    Haptics.tap()
                    UIApplication.shared.open(recipe.reelUrl)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill").font(.system(size: 12, weight: .bold))
                        Text("Watch").font(AppFont.body(14, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 8)
                    .background(
                        reduceTransparency ? AnyShapeStyle(AppTheme.surfaceElevated) : AnyShapeStyle(.ultraThinMaterial),
                        in: Capsule()
                    )
                    .overlay(Capsule().stroke(.white.opacity(0.25), lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.2), radius: 3, x: 0, y: 1)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .contextMenu {
                    Button {
                        showWatchReel = true
                    } label: {
                        Label("Watch in App", systemImage: "play.circle")
                    }
                    Button {
                        UIApplication.shared.open(recipe.reelUrl)
                    } label: {
                        Label("Open in Instagram App", systemImage: "arrow.up.right.square")
                    }
                    Button {
                        UIPasteboard.general.string = recipe.reelUrl.absoluteString
                        Haptics.tap()
                    } label: {
                        Label("Copy Reel Link", systemImage: "doc.on.doc")
                    }
                }
            } else if Recipe.isWebImportURL(recipe.sourceUrl),
                      let raw = recipe.sourceUrl,
                      let webURL = URL(string: raw) {
                // Imported from a food-blog page — the "Original" badge opens the saved source URL
                // in an in-app browser, so a page that's gone shows over the recipe and Done
                // brings them straight back (it used to throw them out to Safari).
                Button {
                    Haptics.tap()
                    originalPage = IdentifiableURL(url: webURL)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "safari")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color(hex: "FFB340"))
                        Text("Original")
                            .font(AppFont.body(13, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(
                        reduceTransparency ? AnyShapeStyle(AppTheme.surfaceElevated) : AnyShapeStyle(.ultraThinMaterial),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .stroke(
                                LinearGradient(
                                    colors: [Color(hex: "FFB340").opacity(0.6), .white.opacity(0.25)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                    )
                    .shadow(color: .black.opacity(0.2), radius: 3, x: 0, y: 1)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .contextMenu {
                    Button {
                        originalPage = IdentifiableURL(url: webURL)
                    } label: {
                        Label("Open Original Page", systemImage: "safari")
                    }
                    Button {
                        UIPasteboard.general.string = webURL.absoluteString
                        Haptics.tap()
                    } label: {
                        Label("Copy Link", systemImage: "doc.on.doc")
                    }
                }
            } else {
                Button {
                    Haptics.select()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
                        showOriginalRecipeInfo = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                        withAnimation(.easeInOut(duration: 0.4)) {
                            showOriginalRecipeInfo = false
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color(hex: "FFB340"))
                        Text("Original")
                            .font(AppFont.body(13, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(
                        reduceTransparency ? AnyShapeStyle(AppTheme.surfaceElevated) : AnyShapeStyle(.ultraThinMaterial),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .stroke(
                                LinearGradient(
                                    colors: [Color(hex: "FFB340").opacity(0.6), .white.opacity(0.25)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                    )
                    .shadow(color: .black.opacity(0.2), radius: 3, x: 0, y: 1)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
            }
        }
    }

    /// The translation and the cover arrive after the page is open. This screen keeps its own copy
    /// of the recipe, so without this it stayed in English until it was closed and opened again.
    /// Reads the Library's copy, which already has any edit the person made.
    private func takeLatestText(_ selected: Recipe?) {
        guard selected?.id == recipe.id, !showEdit,
              let latest = environment.recipes.first(where: { $0.id == recipe.id }) else { return }
        if RecipeText(latest) != RecipeText(recipe) { recipe = RecipeText(latest).applied(to: recipe) }
        if latest.thumbnailUrl != recipe.thumbnailUrl { recipe.thumbnailUrl = latest.thumbnailUrl }
    }

    private func showBanner(_ text: String, undo: (() -> Void)? = nil) {
        groceryBannerText = text
        bannerUndo = undo
        let token = UUID()
        bannerToken = token
        withAnimation { showGroceryBanner = true }
        // A banner with Undo stays long enough to read it and reach the button (same as the
        // "Always at home" pill on the grocery list).
        DispatchQueue.main.asyncAfter(deadline: .now() + (undo == nil ? 2.5 : 8)) {
            guard bannerToken == token else { return }
            bannerUndo = nil
            withAnimation { showGroceryBanner = false }
        }
    }
    private func triggerHeartBurst() {
        Haptics.success()
        guard !reduceMotion else { return }
        showHeartBurst = true
        heartBurstScale = 0.2
        heartBurstOpacity = 0.95
        heartBurstY = 0
        withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) {
            heartBurstScale = 1.25
        }
        withAnimation(.easeInOut(duration: 0.45).delay(0.35)) {
            heartBurstScale = 1.4
            heartBurstOpacity = 0.0
            heartBurstY = -30
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
            showHeartBurst = false
        }
    }

    // MARK: Top controls (navigation bar)

    @ToolbarContentBuilder
    private var topControls: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
                let isLiked = environment.isLiked(recipeId: recipe.id)
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                        environment.toggleLikeRecipe(id: recipe.id)
                    }
                    if !isLiked { triggerHeartBurst() }
                } label: {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .foregroundStyle(isLiked ? Color(hex: "FF2D55") : .white)
                }
                .accessibilityLabel(isLiked ? "Unlike recipe" : "Like recipe")

                Button {
                    Haptics.tap()
                    showShareSheet = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share recipe")
                Menu {
                    if environment.canDelete(recipe) {
                        Button(role: .destructive) {
                            Haptics.tap()
                            showDeleteConfirm = true
                        } label: {
                            Label("Delete from Library", systemImage: "trash")
                        }
                    }

                    if environment.isOwner(of: recipe) || environment.isAdmin {
                        Button {
                            Haptics.tap()
                            showEdit = true
                        } label: {
                            Label("Edit Recipe", systemImage: "pencil")
                        }
                    }

                    let saved = environment.isSaved(recipeId: recipe.id)
                    Button {
                        Haptics.select()
                        environment.toggleSaveRecipe(id: recipe.id)
                    } label: {
                        Label(saved ? "Remove from Saved" : "Save Recipe", systemImage: saved ? "bookmark.fill" : "bookmark")
                    }

                    // Comments sit at the very bottom of the page; this opens them from the top.
                    Button {
                        Haptics.tap()
                        showComments = true
                    } label: {
                        Label(commentsMenuTitle, systemImage: "bubble.left.and.bubble.right")
                    }

                    Button {
                        Haptics.tap()
                        showMealPlanner = true
                    } label: {
                        Label("Meal Plan", systemImage: "calendar")
                    }

                    Button {
                        Haptics.tap()
                        showReportSheet = true
                    } label: {
                        Label("Report Issue", systemImage: "exclamationmark.triangle")
                    }

                    // Someone else's recipe: report it to the team, or block its author.
                    if !environment.isOwner(of: recipe), !CommunitySafety.key(recipe.ownerUsername).isEmpty {
                        Button {
                            Haptics.tap()
                            community = CommunityRequest(kind: .report, target: .recipe(recipe))
                        } label: {
                            Label("Report recipe", systemImage: "flag")
                        }
                        Button(role: .destructive) {
                            Haptics.tap()
                            community = CommunityRequest(kind: .block, target: .recipe(recipe))
                        } label: {
                            Label("Block \(CommunityTarget.recipe(recipe).shownHandle)", systemImage: "hand.raised")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("More options")
        }
    }

    // MARK: Scrolling content

    private var content: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            Text(recipe.title)
                .font(AppFont.display(30, weight: .heavy))
                .foregroundStyle(AppTheme.textPrimary)
                .lineSpacing(-2)
                .fixedSize(horizontal: false, vertical: true)

            // Where the recipe came from, kept small under the title (not in the Cook / Serves row).
            VStack(alignment: .leading, spacing: 6) {
                originChip
                if let sender = environment.sharedSender(for: recipe.id) {
                    Label("Shared by \(sender)", systemImage: "paperplane.fill")
                        .font(AppFont.body(12, weight: .semibold))
                        .foregroundStyle(AppTheme.accentInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(AppTheme.accentSoft, in: Capsule())
                        .accessibilityLabel("Shared by \(sender)")
                }
            }
            .padding(.top, -AppSpacing.sm)

            if let description = DishBlurb.line(
                title: recipe.title,
                stored: recipe.description,
                items: recipe.ingredients.flatMap(\.items),
                translated: recipe.englishIngredients != nil
            ) {
                descriptionBlock(IndianIngredientNames.shown(description))
            }

            HStack(alignment: .center, spacing: 8) {
                metaLine
                Spacer(minLength: 8)
                let healthFlags = environment.healthFlags(for: recipe)
                if !healthFlags.isEmpty {
                    HealthAlertPill(flags: healthFlags)
                }
            }
            if environment.isOwner(of: recipe), !recipe.wasWrittenHere(by: environment.currentUser?.username) {
                importedNote
            }

            PillButton(title: "Start Cooking", systemImage: "flame.fill", kind: .filled, fullWidth: true) {
                environment.logInteraction(recipeId: recipe.id, eventType: "cook")
                showCook = true
            }

            // This whole region belongs to the Ingredients/Directions swipe, including its picker.
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                LimeSegmentedControl(segments: ["Ingredients", "Directions"], selection: $tab)
                    .padding(.top, 2)

                // Smooth horizontal slide (tracks swipe direction) instead of a crossfade.
                Group {
                    if tab == 0 {
                        ingredientsList
                            .transition(.asymmetric(insertion: .move(edge: .leading),
                                                    removal: .move(edge: .leading)).combined(with: .opacity))
                    } else {
                        directionsList
                            .transition(.asymmetric(insertion: .move(edge: .trailing),
                                                    removal: .move(edge: .trailing)).combined(with: .opacity))
                    }
                }
                .animation(AppMotion.smooth, value: tab)
                .contentShape(Rectangle())
                .clipped()
                // Opaque box so the list sits ON the wallpaper, not inside it.
                .padding(AppSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
                .tint(AppTheme.accentInk)
            }
            // All swipes starting in this box toggle Ingredients⇄Directions, never recipes.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("detail")) } action: { segmentFrame = $0 }

            NutritionSummaryCard(recipe: recipe) {
                Haptics.tap()
                showNutrition = true
            }

            // Community comments live at the bottom of the recipe — the reel rail's bubble icon
            // scrolls here. Sits inside its own card so it matches the ingredients / nutrition panels.
            RecipeCommentsSection(recipeId: recipe.id)
                .padding(AppSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))

            Spacer(minLength: 110)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.top, AppSpacing.lg)
        // Transparent: the FIXED doodle wallpaper (applied at the root) shows behind the text and the
        // gaps between the opaque section boxes, and stays put while the content scrolls over it.
    }

    private var followGate: some View {
        VStack(spacing: AppSpacing.lg) {
            Image(systemName: "lock.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(AppTheme.accentSoft)

            Text("Followers Only")
                .font(AppFont.display(24, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)

            Text("Follow \(recipe.ownerUsername ?? "@creator") to unlock this recipe and see all their latest dishes.")
                .font(AppFont.body(16))
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, AppSpacing.lg)

            Button {
                Haptics.success()
                if let handle = recipe.ownerUsername {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.65)) {
                        environment.toggleFollow(creatorHandle: handle)
                    }
                }
            } label: {
                Text("Follow to Unlock")
                    .font(AppFont.body(16, weight: .bold))
                    .foregroundStyle(AppTheme.onBrand)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .background(AppTheme.brand, in: Capsule())
                    .shadow(color: .black.opacity(0.2), radius: 6, x: 0, y: 3)
            }
            .buttonStyle(PressableStyle())
        }
        .padding(.vertical, 80)
        .frame(maxWidth: .infinity)
        .background(AppTheme.background)
        .clipShape(.rect(topLeadingRadius: AppRadius.sheet, topTrailingRadius: AppRadius.sheet))
        .offset(y: -AppSpacing.lg)
    }

    @ViewBuilder private var originChip: some View {
        let userLang = AppLanguage(rawValue: preferredLang) ?? LanguagePrefs.default
        let isManual = !recipe.isImportedFromSocial

        // Written by them, not saved from a website, a photo or a reel.
        if isManual && !recipe.staysOnThisPhone && environment.isOwner(of: recipe) {
            // The user's OWN published recipe — celebrate it so publishing feels rewarding.
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 12, weight: .bold))
                Text("Your Original Recipe")
                    .font(AppFont.body(13, weight: .bold))
            }
            .foregroundStyle(AppTheme.accentInk)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(AppTheme.accentSoft, in: Capsule())
        } else if isManual {
            // "Handcrafted Recipe" chip removed — the user didn't want it on the detail screen.
            EmptyView()
        } else if let src = AppLanguage.from(code: recipe.sourceLanguage), src != userLang {
            // A quiet one-line note, not a chip.
            Label("From \(src.name)", systemImage: "globe")
                .font(AppFont.body(12, weight: .medium))
                .foregroundStyle(AppTheme.textTertiary)
                .labelStyle(.titleAndIcon)
                .accessibilityLabel("Translated from \(src.name)")
        } else {
            // Social-reel default chip ("Original Audio Reel") removed — owner call.
            EmptyView()
        }
    }

    /// Imported recipes are written by the app from a video, page or photo: say so, and ask for a
    /// quick check of amounts and allergens (App Review asks apps to disclose generated content).
    private var importedNote: some View {
        Label("Written automatically from the original. Check amounts and allergens before you cook.",
              systemImage: "sparkles")
            .font(AppFont.body(13))
            .foregroundStyle(AppTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
    }

    private var metaLine: some View {
        HStack(spacing: 12) {
            if let cook = recipe.totalTimeText {
                metaItem("Cook", cook)
                divider
            }
            metaItem("Serves", "\(servings)")
            // How many people liked it, shared across everyone (loaded from the server).
            if let likes = environment.recipeLikeCounts[recipe.id], likes > 0 {
                divider
                metaItem(likes == 1 ? "Like" : "Likes", "\(likes)")
            }
        }
    }

    private func metaItem(_ label: String, _ value: String) -> some View {
        HStack(spacing: 5) {
            Text(label.uppercased())
                .font(AppFont.label(11, weight: .bold)).tracking(0.8)
                .foregroundStyle(AppTheme.textTertiary)
            Text(value)
                .font(AppFont.body(14, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
        }
    }

    private var divider: some View {
        Rectangle().fill(AppTheme.hairline).frame(width: 1, height: 12)
    }

    private func descriptionBlock(_ description: String) -> some View {
        // Only show the toggle when the text actually overflows 3 lines — compare the clamped
        // height against a hidden full-height copy, so short descriptions never show "Show more".
        let isTruncated = descFullHeight > descClampedHeight + 1
        return VStack(alignment: .leading, spacing: 6) {
            Text(description)
                .font(AppFont.body(16))
                .foregroundStyle(AppTheme.textSecondary)
                .lineSpacing(3)
                .lineLimit(descriptionExpanded ? nil : 3)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { descClampedHeight = $0 }
                .background(
                    Text(description)
                        .font(AppFont.body(16))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { descFullHeight = $0 }
                        .hidden()
                )
            if isTruncated || descriptionExpanded {
                Button(descriptionExpanded ? "Show less" : "Show more") {
                    withAnimation(AppMotion.smooth) { descriptionExpanded.toggle() }
                }
                .font(AppFont.body(14, weight: .semibold))
                .foregroundStyle(AppTheme.accentInk)
                .buttonStyle(.plain)
            }
        }
    }

    /// Live state from the env — true when there's at least one scheduled cook for this recipe.
    private var isPlanned: Bool { !environment.plannedMeals(for: recipe.id).isEmpty }


    /// Reads the current saved state so the Save pill flips immediately on tap.
    private var saved: Bool { environment.isSaved(recipeId: recipe.id) }

    // MARK: Ingredients

    private var ingredientsList: some View {
        let baseServings = recipe.servings ?? 2
        let lines = recipe.ingredients.flatMap(\.items)
        let noAmount = IngredientListFormat.rowsWithoutAmount(lines)
        let nothingToScale = !lines.isEmpty && noAmount == lines.count
        return VStack(alignment: .leading, spacing: AppSpacing.md) {
            // A recipe that never says how much can't be scaled: say so instead of pretending.
            if nothingToScale {
                Label("This recipe gives no amounts, so servings can't change them. Servings still set how many packs go in your Swiggy cart.",
                      systemImage: "info.circle")
                    .font(AppFont.body(12, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if servings != baseServings && !nothingToScale {
                HStack(spacing: 6) {
                    Image(systemName: "person.2.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text(noAmount == 0
                         ? "Scaled to \(servings) servings — amounts and nutrition adjust together."
                         : "Scaled to \(servings) servings. \(noAmount) \(noAmount == 1 ? "item has" : "items have") no amount and \(noAmount == 1 ? "stays" : "stay") as written.")
                        .font(AppFont.body(12, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Reset") {
                        Haptics.tap()
                        withAnimation(AppMotion.snappy) { servings = baseServings }
                    }
                    .font(AppFont.body(12, weight: .bold))
                    .foregroundStyle(AppTheme.accentInk)
                    .buttonStyle(PressableStyle())
                }
                .foregroundStyle(AppTheme.accentInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(AppTheme.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if !lines.contains(where: IngredientListFormat.isDisplayableIngredient) {
                missingPart("The recipe we read didn't list its ingredients.", add: "Add ingredients")
            }
            ForEach(Array(recipe.ingredients.enumerated()), id: \.offset) { groupIndex, group in
                let displayItems = Array(group.items.enumerated()).filter {
                    IngredientListFormat.isDisplayableIngredient($0.element)
                }
                if !displayItems.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        if let name = group.groupName, !name.isEmpty {
                            Text(name).sectionLabelStyle().padding(.bottom, 6)
                        }
                        ForEach(Array(displayItems.enumerated()), id: \.element.offset) { rowPos, entry in
                            let itemIndex = entry.offset
                            let item = entry.element
                            let key = "\(groupIndex):\(itemIndex)"
                            let shown = IngredientListFormat.scaledLine(item, from: baseServings, to: servings)
                            VStack(spacing: 0) {
                                ChecklistRow(title: ingredientLine(shown, size: 17), checkLeading: true, checked: checkedIngredients.contains(key)) {
                                    guard !justDragged else { return }
                                    toggleChecklistItem(&checkedIngredients, key)
                                }
                                if rowPos < displayItems.count - 1 {
                                    Rectangle().fill(AppTheme.separator).frame(height: 1)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Never an empty box: say what is missing, and let the owner fill it in.
    private func missingPart(_ message: String, add: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(message, systemImage: "text.badge.xmark")
                .font(AppFont.body(15))
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if environment.isOwner(of: recipe) {
                Button(add) { Haptics.tap(); showEdit = true }
                    .font(AppFont.body(15, weight: .semibold))
                    .foregroundStyle(AppTheme.accentInk)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Directions

    /// One card per step, in the recipe's own sentences, so a web recipe's 27 steps read as 27,
    /// not 86 scraps. Cook mode still walks them one short line at a time.
    private var directionsList: some View {
        let steps = recipe.directions.sorted { $0.stepIndex < $1.stepIndex }.filter { RecipeFinish.isRealStep($0.text) }
        return VStack(alignment: .leading, spacing: 12) {
            if steps.isEmpty { missingPart("The recipe we read didn't give the steps.", add: "Add steps") }
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                VStack(alignment: .leading, spacing: 8) {
                    if let section = step.section, !section.isEmpty,
                       i == 0 || steps[i - 1].section != section {
                        Text(section).sectionLabelStyle()
                            .padding(.top, i == 0 ? 0 : AppSpacing.sm)
                    }
                    ChecklistRow(
                        title: boldQuantities(IndianIngredientNames.shown(IngredientListFormat.tidyText(
                            DirectionStepParser.pageText(step.text))), size: 17),
                        subtitle: nil,
                        stepNumber: i + 1,
                        chips: [],
                        checked: checkedSteps.contains(i)
                    ) {
                        guard !justDragged else { return }
                        toggleChecklistItem(&checkedSteps, i)
                    }
                    // Step timers live in the cook-mode flashcards only (owner call), not in this list.
                }
            }
        }
    }

    private func directionTimerAction(for line: RecipeDirectionLine, durationSeconds: Int) -> some View {
        let timer = directionTimerStore.entries[line.id]
        return HStack(spacing: 8) {
            Image(systemName: timer?.status == .completed ? "checkmark.circle.fill" : "timer")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(timer?.status == .completed ? AppTheme.accentInk : AppTheme.textSecondary)
                .accessibilityHidden(true)

            Text(timerDurationLabel(durationSeconds))
                .font(AppFont.body(13, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)

            if let timer {
                Text(timerStatusText(timer))
                    .font(AppFont.body(13, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .accessibilityLabel(timerAccessibilityValue(timer))
                Spacer(minLength: 4)
                Button {
                    switch timer.status {
                    case .running: directionTimerStore.pause(timer.id)
                    case .paused: directionTimerStore.resume(timer.id)
                    case .completed: directionTimerStore.restart(timer.id)
                    }
                } label: {
                    Label(timerInlineActionTitle(timer), systemImage: timerInlineActionSymbol(timer))
                        .font(AppFont.body(13, weight: .bold))
                        .foregroundStyle(AppTheme.accentInk)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .background(AppTheme.accentSoft, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .overlay(Capsule().stroke(AppTheme.brand.opacity(0.32), lineWidth: 1.6))
                .shadow(color: AppTheme.brand.opacity(0.13), radius: 5, y: 2)
                .accessibilityLabel(timerInlineActionTitle(timer) + " timer for step \(line.stepNumber)")
                .accessibilityValue(timerAccessibilityValue(timer))
            } else {
                Spacer(minLength: 4)
                Button {
                    _ = directionTimerStore.start(for: line)
                } label: {
                    Label("Start", systemImage: "play.fill")
                        .font(AppFont.body(13, weight: .bold))
                        .foregroundStyle(AppTheme.onAccent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(AppTheme.accent, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                .accessibilityLabel("Start \(timerDurationLabel(durationSeconds)) timer for step \(line.stepNumber)")
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background {
            RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous)
                .fill(reduceTransparency ? AnyShapeStyle(AppTheme.surfaceElevated) : AnyShapeStyle(.regularMaterial))
                .overlay {
                    RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous)
                        .fill(AppTheme.brand.opacity(0.05))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous)
                .stroke(AppTheme.brand.opacity(0.32), lineWidth: 1.7)
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous).stroke(
                        LinearGradient(
                            colors: [.white.opacity(reduceTransparency ? 0.18 : 0.5), .white.opacity(0.03)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
                }
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.055), radius: 7, y: 3)
        .accessibilityElement(children: .contain)
    }

    private var activeDirectionTimersButton: some View {
        let entries = directionTimerStore.orderedEntries.filter { $0.id.recipeID == recipe.id }
        return Group {
            if !entries.isEmpty {
                Button {
                    Haptics.tap()
                    showDirectionTimers = true
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "timer")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(AppTheme.brand)
                        Text(entries.count == 1 ? "1 Timer" : "\(entries.count) Timers")
                            .font(AppFont.body(14, weight: .bold))
                        if let running = entries.first(where: { $0.status == .running }) {
                            Text(running.clockText)
                                .font(AppFont.mono(14, weight: .bold))
                                .monospacedDigit()
                                .contentTransition(reduceMotion ? .identity : .numericText())
                        }
                        Image(systemName: "chevron.up")
                            .font(.system(size: 11, weight: .bold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(AppTheme.textPrimary)
                    .padding(.horizontal, 15)
                    .frame(minHeight: 50)
                }
                .buttonStyle(PressableStyle())
                .modifier(DirectionsTimerCapsuleSurface(reduceTransparency: reduceTransparency))
                .accessibilityLabel("Show \(entries.count) cooking timers")
                .accessibilityHint("Opens the list of timers for this recipe")
                .accessibilityValue(entries.map { "Step \($0.stepNumber), \(timerAccessibilityValue($0))" }.joined(separator: ". "))
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : AppMotion.snappy, value: entries.count)
    }

    private func timerDurationLabel(_ seconds: Int) -> String {
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let remainingSeconds = seconds % 60
        if hours > 0 {
            return minutes == 0 ? "\(hours) hr" : "\(hours) hr \(minutes) min"
        }
        if minutes > 0 {
            return remainingSeconds == 0 ? "\(minutes) min" : "\(minutes) min \(remainingSeconds) sec"
        }
        return "\(remainingSeconds) sec"
    }

    private func timerStatusText(_ timer: RecipeDirectionTimerEntry) -> String {
        switch timer.status {
        case .running: return timer.clockText
        case .paused: return "Paused · \(timer.clockText)"
        case .completed: return "Timer complete"
        }
    }

    private func timerAccessibilityValue(_ timer: RecipeDirectionTimerEntry) -> String {
        switch timer.status {
        case .running: return "Running, \(timer.clockText) remaining"
        case .paused: return "Paused, \(timer.clockText) remaining"
        case .completed: return "Completed"
        }
    }

    private func timerInlineActionTitle(_ timer: RecipeDirectionTimerEntry) -> String {
        switch timer.status {
        case .running: return "Pause"
        case .paused: return "Resume"
        case .completed: return "Restart"
        }
    }

    private func timerInlineActionSymbol(_ timer: RecipeDirectionTimerEntry) -> String {
        switch timer.status {
        case .running: return "pause.fill"
        case .paused: return "play.fill"
        case .completed: return "arrow.clockwise"
        }
    }

    // MARK: - Customization Floating Pop-out Menu

    private var customizationFloatingMenu: some View {
        VStack(alignment: .trailing, spacing: 12) {
            if showCustomizationMenu {
                // Option 1: Meal Planner
                Button {
                    withAnimation(reduceMotion ? .none : AppMotion.snappy) {
                        showCustomizationMenu = false
                    }
                    Haptics.tap()
                    showMealPlanner = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isPlanned ? "calendar.badge.checkmark" : "calendar.badge.plus")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(isPlanned ? Color.green : AppTheme.brand)
                        Text(isPlanned ? "Planned" : "Plan Recipe")
                            .font(AppFont.body(15, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(AppTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                }
                .buttonStyle(PressableStyle())
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity).combined(with: .move(edge: .bottom)),
                    removal: .scale(scale: 0.8, anchor: .bottomTrailing).combined(with: .opacity)
                ))

                // Option 2: Scale Recipe
                Button {
                    withAnimation(reduceMotion ? .none : AppMotion.snappy) {
                        showCustomizationMenu = false
                    }
                    Haptics.tap()
                    showScaleRecipeSheet = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "slider.horizontal.2.square")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(AppTheme.brand)
                        Text("Scale Recipe")
                            .font(AppFont.body(15, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(AppTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                }
                .buttonStyle(PressableStyle())
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity).combined(with: .move(edge: .bottom)),
                    removal: .scale(scale: 0.8, anchor: .bottomTrailing).combined(with: .opacity)
                ))

                // Option 3: Add to Grocery
                Button {
                    withAnimation(reduceMotion ? .none : AppMotion.snappy) {
                        showCustomizationMenu = false
                    }
                    Haptics.tap()
                    showAddToGrocerySheet = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "basket.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(AppTheme.brand)
                        Text("Add to Grocery")
                            .font(AppFont.body(15, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(AppTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                }
                .buttonStyle(PressableStyle())
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity).combined(with: .move(edge: .bottom)),
                    removal: .scale(scale: 0.8, anchor: .bottomTrailing).combined(with: .opacity)
                ))
            }

            // Main Customization Button (brand orange, clean drop shadow, no glow)
            Button {
                Haptics.tap()
                withAnimation(reduceMotion ? .none : .spring(response: 0.35, dampingFraction: 0.7)) {
                    showCustomizationMenu.toggle()
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(AppTheme.brand)
                        .frame(width: 56, height: 56)
                        .shadow(color: .black.opacity(0.14), radius: 6, x: 0, y: 3)

                    Image(systemName: showCustomizationMenu ? "xmark" : "slider.horizontal.3")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(AppTheme.onBrand)
                        .rotationEffect(.degrees(showCustomizationMenu ? 90 : 0))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel(showCustomizationMenu ? "Close customization menu" : "Recipe customizations")
        }
    }

    private func safeTopInset() -> CGFloat {
        if let windowScene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
           let window = windowScene.windows.first(where: { $0.isKeyWindow }) {
            let top = window.safeAreaInsets.top
            return top > 0 ? top + 4 : 54
        }
        return 56
    }
}

private struct DirectionsTimerCapsuleSurface: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        Group {
            if reduceTransparency {
                content.background(AppTheme.surfaceElevated, in: Capsule(style: .continuous))
            } else {
                content.glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
            }
        }
        .overlay {
            Capsule(style: .continuous).stroke(AppTheme.brand.opacity(0.42), lineWidth: 1.8)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            Capsule(style: .continuous).stroke(
                LinearGradient(
                    colors: [.white.opacity(reduceTransparency ? 0.2 : 0.7), .white.opacity(0.04)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.8
            )
            .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.17), radius: 12, y: 5)
    }
}

private struct DirectionTimerListSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let store: RecipeDirectionTimerStore
    let recipeID: String

    private var entries: [RecipeDirectionTimerEntry] {
        store.orderedEntries.filter { $0.id.recipeID == recipeID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView {
                        Label("No timers", systemImage: "timer")
                    } description: {
                        Text("Start a timer from a timed direction and it’ll appear here.")
                    } actions: {
                        Button("Done") { dismiss() }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.accent)
                            .foregroundStyle(AppTheme.onAccent)
                            .frame(minHeight: 44)
                    }
                } else {
                    List {
                        ForEach(entries) { entry in
                            timerRow(entry)
                                .listRowBackground(Color.clear)
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(AppTheme.background)
            .navigationTitle("Cooking Timers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(AppFont.body(15, weight: .semibold))
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .tint(AppTheme.accentInk)
    }

    private func timerRow(_ entry: RecipeDirectionTimerEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("STEP \(entry.stepNumber)")
                    .font(AppFont.label(11, weight: .bold))
                    .tracking(0.7)
                    .foregroundStyle(AppTheme.textTertiary)
                Text(IndianIngredientNames.shown(entry.instruction))
                    .font(AppFont.body(15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ProgressView(value: min(max(entry.progress, 0), 1))
                .tint(entry.status == .completed ? AppTheme.brand : AppTheme.accentInk)
                .accessibilityLabel("Timer progress for step \(entry.stepNumber)")
                .accessibilityValue(entry.status == .completed ? "Complete" : "\(Int(entry.progress * 100)) percent")

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.clockText)
                        .font(AppFont.mono(22, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textPrimary)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                    Text(entry.status == .completed ? "Timer complete" : timerAccessibilityValue(entry))
                        .font(AppFont.body(13, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer(minLength: 12)
                timerActions(entry)
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .fill(reduceTransparency ? AnyShapeStyle(AppTheme.surfaceElevated) : AnyShapeStyle(.regularMaterial))
                .overlay {
                    RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                        .fill(AppTheme.brand.opacity(0.04))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .stroke(AppTheme.brand.opacity(0.30), lineWidth: 1.6)
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(
                        LinearGradient(
                            colors: [.white.opacity(reduceTransparency ? 0.16 : 0.48), .white.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
                }
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.045), radius: 6, y: 2)
    }

    @ViewBuilder private func timerActions(_ entry: RecipeDirectionTimerEntry) -> some View {
        switch entry.status {
        case .running:
            HStack(spacing: 8) {
                actionButton("Pause", symbol: "pause.fill", id: entry.id) { store.pause(entry.id) }
                actionButton("Stop", symbol: "stop.fill", id: entry.id, isDestructive: true) { store.stop(entry.id) }
            }
        case .paused:
            HStack(spacing: 8) {
                actionButton("Resume", symbol: "play.fill", id: entry.id) { store.resume(entry.id) }
                actionButton("Stop", symbol: "stop.fill", id: entry.id, isDestructive: true) { store.stop(entry.id) }
            }
        case .completed:
            HStack(spacing: 8) {
                actionButton("Restart", symbol: "arrow.clockwise", id: entry.id) { store.restart(entry.id) }
                actionButton("Dismiss", symbol: "xmark", id: entry.id, isDestructive: true) {
                    store.dismissCompleted(entry.id)
                }
            }
        }
    }

    private func actionButton(
        _ title: String,
        symbol: String,
        id: RecipeDirectionLineID,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(AppFont.body(13, weight: .bold))
                .foregroundStyle(isDestructive ? AppTheme.destructive : AppTheme.accentInk)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(AppTheme.accentSoft, in: Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(title) timer for step \(entries.first(where: { $0.id == id })?.stepNumber ?? 0)")
        .accessibilityValue(entries.first(where: { $0.id == id }).map(timerAccessibilityValue) ?? "")
    }

    private func timerAccessibilityValue(_ entry: RecipeDirectionTimerEntry) -> String {
        switch entry.status {
        case .running: return "Running, \(entry.clockText) remaining"
        case .paused: return "Paused, \(entry.clockText) remaining"
        case .completed: return "Completed"
        }
    }
}

// MARK: - Swipeable recipe pager (region-scoped)
//
// Region-based swiping: a swipe INSIDE the Ingredients/Directions section toggles those two; a
// swipe ANYWHERE ELSE on the page moves to the previous/next recipe. RecipeDetailScreen owns the
// gesture (it knows the section's frame) and calls back here to change the recipe.
/// Turns the navigation controller's swipe-back-from-anywhere gesture on or off for this screen.
/// The left-edge swipe-back is a separate recognizer and is never touched.
private struct ContentPopGesture: UIViewControllerRepresentable {
    let enabled: Bool

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.enabled = enabled
        controller.apply()
    }

    final class Controller: UIViewController {
        var enabled = true

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            navigationController?.interactiveContentPopGestureRecognizer?.isEnabled = true
        }

        func apply() {
            navigationController?.interactiveContentPopGestureRecognizer?.isEnabled = enabled
        }
    }
}

struct RecipeDetailPager: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index: Int
    @State private var segment = 0            // 0 = Ingredients, 1 = Directions
    /// The swipe list as it was when the pager opened. Reading the live list made a different
    /// recipe flash up while closing (closing clears the swipe context mid-animation).
    @State private var list: [Recipe]

    init(start: Recipe, context: [Recipe]) {
        var recipes = context
        let found = recipes.firstIndex { $0.id == start.id }
        if found == nil { recipes.insert(start, at: 0) }   // opened from a feed outside the list
        _list = State(initialValue: recipes)
        _index = State(initialValue: found ?? 0)
    }

    private var swipeAnim: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.85)
    }

    /// Latest copy of a recipe (edits, nutrition) by id; falls back to the opened snapshot.
    private func current(_ r: Recipe) -> Recipe {
        environment.recipes.first { $0.id == r.id } ?? r
    }

    var body: some View {
        let safe = min(max(index, 0), max(list.count - 1, 0))
        Group {
            if list.indices.contains(safe) {
                RecipeDetailScreen(recipe: current(list[safe]), tab: $segment, onSwitchRecipe: { dir in
                    // Swipe OUTSIDE the Ingredients/Directions region → previous / next recipe.
                    if (dir > 0 && index < list.count - 1) || (dir < 0 && index > 0) {
                        guard environment.canViewRecipe() else {
                            environment.dismissRecipeDetail()
                            return
                        }
                    }
                    withAnimation(swipeAnim) {
                        if dir > 0, index < list.count - 1 { index += 1; segment = 0 }
                        else if dir < 0, index > 0 { index -= 1; segment = 0 }
                        else { return }
                    }
                    Haptics.select()
                })
                .id(list[safe].id)     // fresh per-recipe state; segment persists via binding
            }
        }
        .background(AppScreenBackground())
        .onChange(of: index) { _, next in
            // Keep `selectedRecipe` pointing at the page on screen (nutrition, share, guest budget).
            guard list.indices.contains(next), environment.selectedRecipe != nil else { return }
            environment.selectRecipe(current(list[next]), in: environment.recipeSwipeContext)
        }
    }
}

#Preview {
    RecipeDetailScreen(recipe: Recipe.placeholderRecipes[0])
        .environment(AppEnvironment())
}
