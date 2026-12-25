//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: RootView.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Root container view that coordinates high-level app state transitions.
//
// 2. ARCHITECTURAL ROLE:
//    Switches between Loading screen, Onboarding flow, LoginView, and MainTabView based on AppEnvironment.appState.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "RootView acts as the app's master router. It observes environment.appState and renders either the loading pot animation, onboarding, login, or the main 4-tab interface. It also hosts global toast banners and the import progress sheet."
//
// ==============================================================================
//

import SwiftUI
import UIKit
import Lottie

private enum LaunchLoader {
    static let animation: LottieAnimation? = {
        guard let data = NSDataAsset(name: "StartupLoader")?.data else { return nil }
        return try? LottieAnimation.from(data: data)
    }()
}

// MARK: - Root

// MARK: - SwiftUI View Component
struct RootView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if environment.appState == .loading {
                VStack(spacing: AppSpacing.sm) {
                    if reduceMotion {
                        Image("CraveCircleLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 100, height: 100)
                    } else if let animation = LaunchLoader.animation {
                        LottieView(animation: animation)
                            .playing(loopMode: .loop)
                            .frame(width: 156, height: 156)
                    } else {
                        ProgressView()
                            .controlSize(.large)
                            .tint(AppTheme.textPrimary)
                    }
                    Text("Getting your kitchen ready")
                        .font(AppFont.body(14, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .transition(.opacity)
            } else if environment.showPreAuthOnboarding {
                // First run on this install: pitch the app BEFORE asking for sign-in.
                // On completion we remember the choice and surface the login screen.
                OnboardingView()
                    .transition(.opacity)
            } else if environment.appState == .signedOut {
                LoginView()
                    .transition(.opacity)
            } else if environment.needsOnboarding {
                OnboardingView()
                    .transition(.opacity)
            } else {
                MainTabView()
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppScreenBackground())
        // One app-level tint so system controls (alerts, pickers, links) match the UI accent.
        .tint(AppTheme.accentInk)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: environment.appState)
        .overlay(alignment: .topTrailing) {
            #if DEBUG
            if PerformanceDiagnostics.isEnabled { PerformanceHUD().zIndex(100) }
            #endif
        }
        // Fill the Swiggy cart in the background whenever the grocery list changes, so it's
        // ready before the user taps Order.
        .onChange(of: environment.groceryItems, initial: true) { _, items in
            guard environment.appState == .signedIn else { return }
            SwiggyCartSync.shared.follow(items, baseServings: environment.groceryBaseServings)
        }
        // Signed in to Swiggy (or out): start filling, or stop. Checked again at launch.
        .onChange(of: SwiggyAccount.shared.isConnected) { _, connected in
            if connected { SwiggyCartSync.shared.follow(environment.groceryItems, baseServings: environment.groceryBaseServings) }
        }
        .task(id: environment.appState == .signedIn) {
            if environment.appState == .signedIn { await SwiggyAccount.shared.refresh() }
        }
        .task {
            if environment.appState == .loading {
                let started = PerformanceDiagnostics.start()
                await environment.bootstrap()
                PerformanceDiagnostics.record("App bootstrap", since: started)
            }
        }
        // A real two-way binding (not `.constant`): when SwiftUI dismisses the alert it writes
        // `false`, which clears the message, so the alert can't get stuck or re-show.
        .alert("Something went wrong", isPresented: Binding(
            get: { environment.errorMessage != nil },
            set: { if !$0 { environment.errorMessage = nil } }
        ), actions: {
            Button("OK") { environment.errorMessage = nil }
        }, message: {
            Text(environment.errorMessage ?? "")
        })
    }
}

// MARK: - Login

// MARK: - SwiftUI View Component
struct LoginView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var loading = false
    @State private var isSignUpMode = false
    @State private var inlineMessage: String?
    @State private var isError = false

    private var canSubmit: Bool {
        !email.isEmpty && !password.isEmpty && (!isSignUpMode || !confirmPassword.isEmpty)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                form
            }
        }
        .background(AppScreenBackground())
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
    }

    // MARK: Hero

    private var hero: some View {
        VStack(spacing: AppSpacing.md) {
            ChefHatLogo(size: 132)
            VStack(spacing: 8) {
                Text("CraveCircle")
                    .font(AppFont.serif(42, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("Your living cookbook.")
                    .font(AppFont.body(17, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 56)
        .padding(.bottom, AppSpacing.lg)
    }

    // MARK: Form

    private var form: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            LimeSegmentedControl(segments: ["Log In", "Sign Up"], selection: Binding(
                get: { isSignUpMode ? 1 : 0 },
                set: { isSignUpMode = ($0 == 1); inlineMessage = nil }
            ))
            .padding(.bottom, AppSpacing.xxs)

            field("Email", text: $email, icon: "envelope", secure: false, keyboard: .emailAddress)
            field("Password", text: $password, icon: "lock", secure: true)
            if isSignUpMode {
                field("Confirm password", text: $confirmPassword, icon: "lock.rotation", secure: true)
            }

            if let inlineMessage {
                Label(inlineMessage, systemImage: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(AppFont.body(13, weight: .medium))
                    .foregroundStyle(isError ? AppTheme.destructive : AppTheme.accentInk)
            }

            submitButton.padding(.top, AppSpacing.xxs)

            appleGuestDemoButton
                .padding(.top, AppSpacing.sm)

            googleButton
                .padding(.top, AppSpacing.xs)

            Button {
                Haptics.tap()
                environment.continueAsGuest()
            } label: {
                Text("Continue as Guest")
                    .font(AppFont.body(15, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.clear, in: Capsule())
                    .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(PressableStyle())
            .padding(.top, AppSpacing.xs)
            .disabled(loading)
        }
        .padding(AppSpacing.lg)
    }

    /// Looks like the real button so the login page can be judged as it will ship, but Apple
    /// sign-in is NOT connected yet: it opens a local guest session. Wire up
    /// ASAuthorizationAppleIDProvider (or remove the button) before release.
    private var appleGuestDemoButton: some View {
        Button {
            Haptics.tap()
            environment.continueAsGuest()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "apple.logo")
                    .font(.system(size: 18, weight: .medium))
                Text("Sign in with Apple")
                    .font(AppFont.body(15, weight: .semibold))
            }
            .foregroundStyle(AppTheme.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(AppTheme.surface, in: Capsule())
            .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
        .disabled(loading)
    }

    private var submitButton: some View {
        Button {
            submit()
        } label: {
            HStack(spacing: 8) {
                if loading { ProgressView().tint(AppTheme.onAccent) }
                Text(loading
                     ? (isSignUpMode ? "Creating account…" : "Signing in…")
                     : (isSignUpMode ? "Create Account" : "Let's Cook"))
                    .font(AppFont.body(16, weight: .bold))
            }
            .foregroundStyle(AppTheme.onAccent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(AppTheme.accent, in: Capsule())
            .opacity(canSubmit && !loading ? 1 : 0.5)
        }
        .buttonStyle(PressableStyle())
        .disabled(!canSubmit || loading)
    }

    private var googleButton: some View {
        Button {
            loading = true
            inlineMessage = nil
            Task {
                await environment.signInWithGoogle()
                loading = false
            }
        } label: {
            HStack(spacing: 10) {
                Text("G")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(width: 22, height: 22)
                    .overlay(Circle().stroke(AppTheme.hairline, lineWidth: 1))
                Text("Continue with Google")
                    .font(AppFont.body(15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(AppTheme.surface, in: Capsule())
            .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
        .disabled(loading)
    }

    // MARK: Field builder

    @ViewBuilder
    private func field(_ placeholder: String, text: Binding<String>, icon: String, secure: Bool, keyboard: UIKeyboardType = .default) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppTheme.textTertiary)
                .frame(width: 20)
            Group {
                if secure {
                    SecureField(placeholder, text: text)
                } else {
                    TextField(placeholder, text: text)
                        .keyboardType(keyboard)
                }
            }
            .font(AppFont.body(16))
            .foregroundStyle(AppTheme.textPrimary)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 15)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .stroke(AppTheme.hairline, lineWidth: 1)
        )
    }

    // MARK: Actions (logic unchanged)

    private func submit() {
        loading = true
        Task {
            if isSignUpMode {
                guard password == confirmPassword else {
                    inlineMessage = "Passwords do not match."
                    isError = true
                    loading = false
                    return
                }
                do {
                    // R2: Don't lie about "please log in" when Supabase has email confirmation on
                    // (the default). The returned outcome tells us whether a session was issued
                    // right away or whether the user has to click a link in their inbox first.
                    let outcome = try await environment.signUp(email: email, password: password)
                    switch outcome {
                    case .ready:
                        inlineMessage = "Account created. You can sign in now."
                    case .awaitingConfirmation:
                        inlineMessage = "Check your email — tap the link to confirm, then sign in."
                    }
                    isError = false
                    isSignUpMode = false
                    confirmPassword = ""
                } catch {
                    inlineMessage = error.localizedDescription
                    isError = true
                }
            } else {
                await environment.signIn(email: email, password: password)
            }
            loading = false
        }
    }
}

// MARK: - Main Tab Bar

// MARK: - SwiftUI View Component
struct MainTabView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showingImportSheet = false
    /// Home's "add a recipe" request. A plain @State binding, which SwiftUI sees as the same on
    /// every redraw; the gated `importSheetBinding` below is rebuilt each time, and handing that
    /// to Home made it rebuild its whole feed on every tab switch (seen on device as lag).
    @State private var homeWantsImport = false
    @State private var showingAddGrocery = false
    @State private var showingProgressDetail = false
    @State private var newRecipe: Recipe?          // write-from-scratch editor (from the home widget)
    @State private var showFeedback = false        // "Write to CEO" app-icon quick action
    @State private var tab: AppTab = .home
    @State private var visitedTabs: Set<AppTab> = [.home]
    // Swipe between tabs from the open parts of a page. Each tab reports the areas that slide
    // sideways on their own (rails, carousel, chips) and whether its cat is being dragged; a
    // swipe that starts in one of those is left alone.
    // A plain object, not view state: rail frames change on every scrolled frame, and storing
    // them as @State redrew this view (and rebuilt Home's whole feed) each time.
    @State private var swipe = TabSwipeStore()
    /// Recipe photos on Home and Discover expand into the recipe page from here (RecipeZoom.swift).
    @Namespace private var recipeZoom

    /// The ONE gate for the Add-a-recipe sheet. Every opener (+ button, Home empty state, import
    /// progress "reopen", onboarding) writes through this binding, so a guest gets the sign-in
    /// wall no matter which door they use. Closing is never blocked.
    private var importSheetBinding: Binding<Bool> {
        Binding(
            get: { showingImportSheet },
            set: { wantsOpen in
                if wantsOpen && environment.isGuest && AppEnvironment.guestRestrictionsEnabled {
                    environment.promptGuestToSignIn(reason: .importRecipe)
                } else {
                    showingImportSheet = wantsOpen
                }
            }
        )
    }

    /// Osta-style floating + button, bottom-right. Context-aware: on the Grocery tab it opens
    /// "Add item to your list"; everywhere else it opens Add-a-recipe.
    private var importFAB: some View {
        Button {
            Haptics.tap()
            if tab == .groceries { showingAddGrocery = true }
            else { importSheetBinding.wrappedValue = true }
        } label: {
            // Brand coral in BOTH light and dark (owner call) — the + FAB is our brand primary, not the
            // charcoal UI accent. White glyph, plain drop shadow, no glow.
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(AppTheme.onBrand)
                .frame(width: 58, height: 58)
                .background(AppTheme.brand, in: Circle())
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)   // plain drop shadow, no coral glow
        }
        .buttonStyle(PressableStyle())
        .padding(.trailing, 18)
        .padding(.bottom, 78)   // nest just above the floating tab bar, clear of card content
        .accessibilityLabel(tab == .groceries ? "Add grocery item" : "Add a recipe")
    }

    /// Copy comes from `environment.guestPaywallMessage`, so the wall names the action that
    /// triggered it ("Sign in to import this recipe", "Sign in to join the conversation", …).
    private var guestWall: some View {
        GuestWallView(title: "Sign in to continue", message: environment.guestPaywallMessage)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
    }

    private func importFeedbackTarget(whileRecipeOpen: Bool) -> Binding<ImportFeedbackTarget?> {
        Binding(
            get: {
                guard (environment.selectedRecipe != nil) == whileRecipeOpen else { return nil }
                return environment.pendingImportFeedbackRecipeId.map(ImportFeedbackTarget.init)
            },
            set: { _ in environment.acknowledgeImportFeedback() }
        )
    }

    private func importFeedbackSheet(_ target: ImportFeedbackTarget) -> some View {
        ImportFeedbackSheet(recipeId: target.id)
            .environment(environment)
            .presentationDetents([.medium])
            .presentationDragIndicator(.hidden)
            .presentationBackground { AppScreenBackground() }
    }

    /// Swipe left → next tab, swipe right → previous tab (Home ⇄ Discover ⇄ Grocery ⇄ Profile).
    /// Only on the tab pages themselves (an opened recipe sits above this view), only for a mostly
    /// sideways drag, and never when the drag began on a rail, the carousel, a chip strip or the cat.
    private var tabSwipe: some Gesture {
        DragGesture(minimumDistance: 30, coordinateSpace: .global)
            .onChanged { value in
                guard swipe.decision == nil else { return }
                let start = value.startLocation
                let onSlider = (swipe.areas[tab] ?? []).contains { $0.contains(start) }
                swipe.decision = !onSlider && !(swipe.locks[tab] ?? false)
            }
            .onEnded { value in
                defer { swipe.decision = nil }
                guard swipe.decision == true, environment.selectedRecipe == nil else { return }
                let h = value.translation.width
                let v = value.translation.height
                guard abs(h) > 60, abs(h) > abs(v) * 1.5 else { return }
                guard let target = h < 0 ? tab.next : tab.previous else { return }
                Haptics.select()
                withAnimation(.easeOut(duration: 0.25)) { tab = target }
            }
    }

    var body: some View {
        // Instagram's iOS 26 bar is the system UITabBar: one floating Liquid Glass
        // platter (the "glass bubble"), five equal icons, selection capsule drawn by UIKit,
        // shrinks on scroll. This is Gowtham's original bar, restored verbatim.
        NavigationStack {
            TabView(selection: $tab) {
                Tab(value: AppTab.home) {
                    Group {
                        // Home is your own cookbook (Library + the recipe importing now).
                        LibraryHomeScreen(showingImportSheet: $homeWantsImport) {
                            withAnimation(.easeOut(duration: 0.25)) { tab = .discover }
                        }
                    }
                    .reportsTabSwipeAreas(for: .home, store: swipe)
                } label: {
                    Image(systemName: AppTab.home.icon)
                        .accessibilityLabel(AppTab.home.title)
                }
                Tab(value: AppTab.discover) {
                    Group {
                        if visitedTabs.contains(.discover) {
                            // Browse: search, Suggested, Circle, every dish. The full-screen reel
                            // opens from its Reels button.
                            HomeScreen(showingImportSheet: $homeWantsImport)
                        } else {
                            Color.clear
                        }
                    }
                    .reportsTabSwipeAreas(for: .discover, store: swipe)
                } label: {
                    Image(systemName: AppTab.discover.icon)
                        .accessibilityLabel(AppTab.discover.title)
                }
                Tab(value: AppTab.groceries) {
                    Group {
                        if visitedTabs.contains(.groceries) {
                            GroceryScreen()
                        } else {
                            Color.clear
                        }
                    }
                    .reportsTabSwipeAreas(for: .groceries, store: swipe)
                } label: {
                    Image(systemName: AppTab.groceries.icon)
                        .accessibilityLabel(AppTab.groceries.title)
                }
                Tab(value: AppTab.profile) {
                    Group {
                        if visitedTabs.contains(.profile) {
                            ProfileScreen()
                        } else {
                            Color.clear
                        }
                    }
                    .reportsTabSwipeAreas(for: .profile, store: swipe)
                } label: {
                    Image(systemName: AppTab.profile.icon)
                        .accessibilityLabel(AppTab.profile.title)
                }
            }
            // On the TabView itself, so pages pushed on top (a recipe, Your Library, See all)
            // keep their own swipes and the system back swipe.
            .simultaneousGesture(tabSwipe)
            .environment(\.recipeZoomNamespace, recipeZoom)
            .navigationTitle(tab == .profile ? "Profile" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar(tab == .profile ? .visible : .hidden, for: .navigationBar)
            .navigationDestination(isPresented: Binding(
                get: { environment.selectedRecipe != nil },
                set: { isPresented in
                    if !isPresented { environment.dismissRecipeDetail() }
                }
            )) {
                RecipeDetailPager(
                    start: environment.selectedRecipe ?? Recipe.placeholderRecipes[0],
                    context: environment.recipeSwipeContext ?? environment.recipes
                )
                .environment(environment)
                .toolbarBackground(.hidden, for: .navigationBar)
                .recipeZoomDestination(from: environment.recipeZoomSourceID, in: recipeZoom)
                .sheet(isPresented: Bindable(environment).showGuestPaywall) { guestWall }
                .sheet(item: importFeedbackTarget(whileRecipeOpen: true)) { importFeedbackSheet($0) }
            }
        }
        // The floating add action on Home (your Library), Discover (browse, as Home used to be)
        // and Grocery. Profile has no profile-specific add action; the full-screen reel hides it
        // (pushed page, `hidesImportFAB`).
        .overlay(alignment: .bottomTrailing) {
            if tab != .profile,
               environment.selectedRecipe == nil,
               !environment.hidesImportFAB {
                importFAB
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .background {
            DiscoverTabTapCatcher(
                onDoubleTap: {
                    // A second tap on Discover puts the cursor in its search box.
                    guard tab == .discover else { return }
                    Haptics.select()
                    environment.pendingSearchFocus = true
                },
                onHomeDoubleTap: {
                    Haptics.select()
                    if tab != .home {
                        withAnimation(.easeOut(duration: 0.25)) { tab = .home }
                    }
                }
            )
        }
        .overlay(alignment: .top) {
            // On Home the glowing card in the Library already shows the import; the banner comes
            // back for "ready" or a problem, and on every other tab.
            if !(tab == .home && environment.importState.isBusy && environment.selectedRecipe == nil) {
                ImportToastBanner(onOpenDetails: { showingProgressDetail = true })
                    .padding(.top, 46)
            }
        }
        .onChange(of: homeWantsImport) { _, wants in
            guard wants else { return }
            homeWantsImport = false
            importSheetBinding.wrappedValue = true   // same guest gate as every other opener
        }
        .sheet(isPresented: $showingImportSheet) {
            AddRecipeSheet(showing: $showingImportSheet)
                .presentationDragIndicator(.visible)
                .presentationBackground { AppScreenBackground() }
        }
        .sheet(isPresented: $showingAddGrocery) {
            AddGroceryItemSheet()
                .presentationDragIndicator(.visible)
                .presentationBackground { AppScreenBackground() }
        }
        .onChange(of: environment.pendingImportRequest) { _, requested in
            // Onboarding asked to import a first reel — open the sheet once, then clear the flag.
            if requested {
                environment.pendingImportRequest = false
                importSheetBinding.wrappedValue = true
            }
        }
        .onChange(of: environment.pendingNewRecipe) { _, requested in
            // "Write from scratch" widget tile → open a blank recipe editor. Guest hits the wall
            // instead; writing a recipe needs an account to save it to.
            if requested {
                environment.pendingNewRecipe = false
                if environment.isGuest && AppEnvironment.guestRestrictionsEnabled {
                    environment.promptGuestToSignIn(reason: .publishRecipe)
                }
                else {
                    // Studio opens over AddRecipeSheet. If this fires from Studio, dismissing
                    // Studio alone leaves the Add-Recipe sheet on top of MainTabView and the
                    // editor's fullScreenCover can't present. Close it, then open the editor
                    // after the sheet dismiss animation completes (~0.3s).
                    if showingImportSheet {
                        showingImportSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            newRecipe = AddRecipeSheet.newBlank()
                        }
                    } else {
                        newRecipe = AddRecipeSheet.newBlank()
                    }
                }
            }
        }
        .onChange(of: environment.pendingFeedback) { _, requested in
            if requested { showFeedback = true; environment.pendingFeedback = false }
        }
        .sheet(isPresented: $showFeedback) {
            CEOMessageScreen()
                .environment(environment)
        }
        // Import feedback, earned on the recipe page (see `offerImportFeedbackIfEarned`).
        // Shown from here only when no recipe cover is up; the cover hosts its own copy.
        .sheet(item: importFeedbackTarget(whileRecipeOpen: false)) { importFeedbackSheet($0) }
        // One-time star rating prompt. Offered after 10 imported recipes or 20 distinct views;
        // a user who skips it can be asked again after 90 days, up to three skips.
        .sheet(isPresented: Binding(
            get: { environment.showNPSPrompt },
            set: { if !$0 { environment.acknowledgeNPSPrompt(dismissed: true) } }
        )) {
            NPSPromptSheet()
                .environment(environment)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.hidden)
        }
        .fullScreenCover(item: $newRecipe) { recipe in
            // Figma-aligned wizard. Fires on `pendingNewRecipe = true` from Studio, the Home
            // widget "Write from scratch" quick action, and the cravecircle://new deep link.
            NewRecipeWizard(draft: recipe) { saved in
                environment.updateRecipe(saved)
                newRecipe = nil
            }
            .environment(environment)
        }
        .sheet(isPresented: $showingProgressDetail) {
            ImportProgressScreen(reopenImport: { importSheetBinding.wrappedValue = true })
                .presentationDetents([.fraction(0.85), .large])
                .presentationDragIndicator(.visible)
                .presentationBackground { AppScreenBackground() }
        }
        .onChange(of: environment.importState) { _, state in
            // When an import is cancelled/cleared (Cancel, Close, or "View Recipe"), the state goes
            // back to .idle — close the progress sheet too. Without this the sheet stays up and,
            // because .idle renders as stage-0, shows a spinner forever ("buffering + Cancel dead").
            if state == .idle { showingProgressDetail = false }
        }
        .sheet(isPresented: Binding(
            get: { environment.showGuestPaywall && environment.selectedRecipe == nil },
            set: { environment.showGuestPaywall = $0 }
        )) { guestWall }

        .task {
            await environment.refreshRecipes()
            await environment.fetchSuggestedFeed(force: true)
            // Blocks made on another phone arrive; blocks made offline are saved to the account.
            await CommunitySafety.shared.syncWithServer(environment)
        }
        .onChange(of: environment.pendingSearchFocus) { _, want in
            guard want else { return }
            showingImportSheet = false
            showingAddGrocery = false
            showingProgressDetail = false
            newRecipe = nil
            showFeedback = false
            environment.dismissRecipeDetail()
        }
        .onChange(of: environment.pendingTabSwitch) { _, requested in
            guard let requested else { return }
            withAnimation(.easeOut(duration: 0.25)) { tab = requested }
            environment.pendingTabSwitch = nil
        }
        .onChange(of: tab) { _, selectedTab in
            visitedTabs.insert(selectedTab)
        }
        .onAppear {
            visitedTabs.insert(tab)
            // A quick action fired before this view mounted (cold launch) sets pendingTabSwitch
            // before onChange is observing it — so consume it here too. Without this, the Grocery
            // quick action lands on Home (the default tab) because its switch was missed.
            if let requested = environment.pendingTabSwitch {
                tab = requested
                environment.pendingTabSwitch = nil
            }
        }
    }
}

/// Hears a double-tap on the Discover tab icon without stealing it from the system tab bar.
/// Only fires when Discover was already selected — switching onto the tab keeps the current card.
private struct DiscoverTabTapCatcher: UIViewControllerRepresentable {
    var onDoubleTap: () -> Void
    var onHomeDoubleTap: () -> Void

    func makeUIViewController(context: Context) -> Catcher {
        let catcher = Catcher()
        catcher.onDoubleTap = onDoubleTap
        catcher.onHomeDoubleTap = onHomeDoubleTap
        return catcher
    }

    func updateUIViewController(_ catcher: Catcher, context: Context) {
        catcher.onDoubleTap = onDoubleTap
        catcher.onHomeDoubleTap = onHomeDoubleTap
    }

    final class Catcher: UIViewController, UIGestureRecognizerDelegate {
        var onDoubleTap: (() -> Void)?
        var onHomeDoubleTap: (() -> Void)?
        /// Latched from the first touch of a double-tap. A tap that switches onto Discover
        /// must not reload — Instagram keeps your place.
        private var alreadyOnDiscover = false
        private var sampledAt = Date.distantPast
        private weak var watched: UITabBar?
        private weak var tabController: UITabBarController?
        private var recognizers: [UIGestureRecognizer] = []
        private var discoverIndex: Int { AppTab.allCases.firstIndex(of: .discover) ?? 1 }
        private var homeIndex: Int { AppTab.allCases.firstIndex(of: .home) ?? 0 }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attach()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            attach()
        }

        deinit { detach() }

        private func attach() {
            guard watched == nil else { return }
            let controller = tabBarController ?? findTab(view.window?.rootViewController)
            guard let controller else { return }
            let bar = controller.tabBar
            let double = UITapGestureRecognizer(target: self, action: #selector(didDouble))
            double.numberOfTapsRequired = 2
            double.cancelsTouchesInView = false
            double.delaysTouchesEnded = false
            double.delegate = self
            bar.addGestureRecognizer(double)
            recognizers = [double]
            watched = bar
            tabController = controller
        }

        private func findTab(_ vc: UIViewController?) -> UITabBarController? {
            guard let vc else { return nil }
            if let tab = vc as? UITabBarController { return tab }
            for child in vc.children {
                if let found = findTab(child) { return found }
            }
            return findTab(vc.presentedViewController)
        }

        private func detach() {
            guard let bar = watched else { return }
            recognizers.forEach { bar.removeGestureRecognizer($0) }
            recognizers.removeAll()
            watched = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let now = Date()
            if now.timeIntervalSince(sampledAt) > 0.45 {
                alreadyOnDiscover = tabController?.selectedIndex == discoverIndex
                sampledAt = now
            }
            return true
        }

        @objc private func didDouble(_ gesture: UITapGestureRecognizer) {
            guard let index = tabIndex(gesture) else { return }
            if index == homeIndex {
                onHomeDoubleTap?()
                return
            }
            guard alreadyOnDiscover, index == discoverIndex, tabController?.selectedIndex == discoverIndex else { return }
            onDoubleTap?()
        }

        private func tabIndex(_ gesture: UIGestureRecognizer) -> Int? {
            guard let bar = gesture.view as? UITabBar else { return nil }
            let count = bar.items?.count ?? 0
            guard count > 0, bar.bounds.width > 0 else { return nil }
            let index = Int(gesture.location(in: bar).x / (bar.bounds.width / CGFloat(count)))
            guard index >= 0, index < count else { return nil }
            return index
        }
    }
}

// MARK: - Floating Live Import Banner (Async / Non-Blocking)

// MARK: - SwiftUI View Component
struct ImportToastBanner: View {
    @Environment(AppEnvironment.self) private var environment
    var onOpenDetails: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far the finger has pushed the message up.
    @State private var dragY: CGFloat = 0
    /// Swiped away while the import was still running: it goes on, and says so when it's done.
    @State private var hiddenWhileRunning = false

    var body: some View {
        ZStack {
            if isShown { banner }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: isShown)
        .onChange(of: environment.importState) { _, state in
            if !state.isBusy { hiddenWhileRunning = false }
        }
        // Good news goes by itself: at once when that recipe is already on screen, else after a while.
        .task(id: Finished(state: environment.importState, isOpen: finishedRecipeIsOpen)) {
            guard isDone else { return }
            if !finishedRecipeIsOpen { try? await Task.sleep(for: .seconds(8)) }
            if !Task.isCancelled, isDone { environment.cancelImport() }
        }
    }

    private struct Finished: Equatable {
        let state: ImportFlowState
        let isOpen: Bool
    }

    private var isShown: Bool {
        environment.importState != .idle && !hiddenWhileRunning && !finishedRecipeIsOpen
    }

    /// "View Recipe" is no use to someone already looking at it.
    private var finishedRecipeIsOpen: Bool {
        if case .done(let id) = environment.importState { return environment.selectedRecipe?.id == id }
        return false
    }

    /// Up, by a clear push or a quick flick.
    static func swipesAway(moved: CGFloat, predicted: CGFloat) -> Bool { moved < -24 || (moved < 0 && predicted < -70) }

    private var swipeUp: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { dragY = min($0.translation.height, 0) }
            .onEnded { value in
                if Self.swipesAway(moved: value.translation.height, predicted: value.predictedEndTranslation.height) { dismiss() }
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) { dragY = 0 }
            }
    }

    private func dismiss() {
        if environment.importState.isBusy { hiddenWhileRunning = true } else { environment.cancelImport() }
    }

    private var banner: some View {
        HStack(spacing: 12) {
            indicatorIcon

            VStack(alignment: .leading, spacing: 2) {
                Text(titleText)
                    .font(AppFont.body(14, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Text(subtitleText)
                    .font(AppFont.body(12))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            actionButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            AppTheme.surface
                .shadow(color: .black.opacity(0.12), radius: 14, x: 0, y: 6)
        )
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(borderStrokeColor, lineWidth: 1.5)
        )
        .padding(.horizontal, AppSpacing.md)
        .offset(y: dragY)
        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
        .onTapGesture {
            handleTap()
        }
        .highPriorityGesture(swipeUp)
        .accessibilityAction(named: "Dismiss") { dismiss() }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: environment.importState)
    }

    private var isDone: Bool {
        if case .done = environment.importState { return true }
        return false
    }

    private var isError: Bool {
        if case .failed = environment.importState { return true }
        return false
    }

    /// Not an error: the reel waits for a server and imports on its own.
    private var savedForLater: Bool { isError && environment.lastImportSavedForLater }

    private var borderStrokeColor: Color {
        if isDone { return AppTheme.accent }
        if savedForLater { return AppTheme.hairline }
        if isError { return AppTheme.destructive }
        return AppTheme.hairline
    }

    private var titleText: String {
        switch environment.importState {
        case .submitting: return "Connecting to Kitchen..."
        case .polling(_, let status):
            switch status {
            case .queued: return "Queued in kitchen"
            case .downloading: return "Getting the reel..."
            case .preparing: return "Getting ready to listen..."
            case .transcribing: return "Listening to the video..."
            case .extracting: return "Writing your recipe..."
            case .done: return "Recipe Plated! ✨"
            case .error: return "Import Failed"
            }
        case .done:
            return environment.lastImportWasDuplicate ? "Already saved" : "Recipe Plated! ✨"
        case .failed(let msg):
            if savedForLater { return "Saved for later" }
            return noContent(msg) ? "No recipe found" : "Import didn't finish"
        case .idle:
            return ""
        }
    }

    /// A calm "couldn't read a recipe" outcome vs. a real error (music/caption-less reels).
    private func noContent(_ m: String) -> Bool {
        let l = m.lowercased()
        return l.contains("couldn't find") || l.contains("no spoken") || l.contains("no recipe")
            || l.contains("readable") || l.contains("on-screen text") || l.contains("narrat")
            || l.contains("list the recipe") || l.contains("cooking video") || l.contains("enough for us to read")
    }

    private var subtitleText: String {
        let queued = environment.pendingImportCount
        let queuedSuffix = queued > 0 ? "  ·  \(queued) more waiting" : ""
        switch environment.importState {
        case .submitting, .polling:
            return "Cooking in background\(queuedSuffix)"
        case .done:
            return "Tap to open\(queuedSuffix)"
        case .failed(let msg):
            // Failed banner auto-dismisses in 15s and the next queued import starts on its own.
            return queued > 0 ? "\(msg)  ·  next up in 15s" : msg
        case .idle:
            return ""
        }
    }

    @ViewBuilder private var indicatorIcon: some View {
        switch environment.importState {
        case .done:
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(AppTheme.accentInk)
        case .failed where savedForLater:
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(AppTheme.textSecondary)
        case .failed(let msg):
            Image(systemName: noContent(msg) ? "text.magnifyingglass" : "exclamationmark.triangle.fill")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(noContent(msg) ? AppTheme.textSecondary : AppTheme.destructive)
        default:
            ProgressView()
                .controlSize(.small)
                .tint(AppTheme.textPrimary)
        }
    }

    @ViewBuilder private var actionButton: some View {
        if isDone {
            Button {
                handleTap()
            } label: {
                HStack(spacing: 5) {
                    Text("View Recipe")
                        .font(AppFont.body(13, weight: .bold))
                    Image(systemName: "arrow.forward")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(AppTheme.onAccent)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(AppTheme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        } else if isError {
            Button {
                environment.cancelImport()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .buttonStyle(.plain)
        } else {
            Button {
                onOpenDetails()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .buttonStyle(.plain)
        }
    }

    private func handleTap() {
        switch environment.importState {
        case .done(let recipeId):
            if let rec = environment.recipes.first(where: { $0.id == recipeId }) {
                environment.selectRecipe(rec)
            } else {
                environment.openRecipe(id: recipeId)   // fetch + open if it isn't in the local list yet
            }
            environment.cancelImport()
        case .failed:
            onOpenDetails()
        default:
            onOpenDetails()
        }
    }
}



// MARK: - Tab swipe areas

/// Where each tab's sideways-sliding areas are and whether its cat is held. Deliberately not
/// observable: writing here never redraws anything; the swipe gesture just reads it.
final class TabSwipeStore {
    var areas: [AppTab: [CGRect]] = [:]
    var locks: [AppTab: Bool] = [:]
    var decision: Bool?          // per drag: nil = undecided, true = may switch
}

private extension View {
    /// Collect one tab's sideways-sliding areas and cat-drag lock, keyed by that tab, so a hidden
    /// tab's rails (still laid out behind the visible one) never block a swipe on another tab.
    func reportsTabSwipeAreas(for tab: AppTab, store: TabSwipeStore) -> some View {
        self
            .onPreferenceChange(HorizontalScrollFrameKey.self) { frames in
                MainActor.assumeIsolated { store.areas[tab] = frames }
            }
            .onPreferenceChange(TabSwipeLockKey.self) { held in
                MainActor.assumeIsolated { store.locks[tab] = held }
            }
    }
}
