//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: AppEnvironment.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Central @Observable model managing all shared state, business logic, and background workflows for the app.
//
// 2. ARCHITECTURAL ROLE:
//    Single source of truth: manages authentication state, recipes catalog, active import jobs, Live Activities, grocery items, meal plans, collections, and notifications.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "AppEnvironment is our central state manager. It's an @Observable class on @MainActor for UI thread safety. Every screen reads it with @Environment(AppEnvironment.self), and only redraws when a property it actually reads changes. It coordinates reel importing, Supabase syncing, local caching, and Live Activities in the Dynamic Island."
//
// ==============================================================================
//

import SwiftUI
import Foundation
import UserNotifications
#if !targetEnvironment(macCatalyst)
import ActivityKit
#endif

private struct CachedRecipeNutrition: Codable {
    let signature: String
    let nutrition: RecipeNutrition
    let cachedAt: Date
}

@MainActor
// MARK: - Observable State Manager (Single source of truth for UI observers)
@Observable
final class AppEnvironment {
    /// Reads a UserDefaults value with a fallback. These used to be `@AppStorage` properties, but
    /// `@Observable` can't host property wrappers — and `@AppStorage` inside a model class never
    /// told SwiftUI it changed anyway. Plain stored properties + a `didSet` write are both
    /// persisted AND tracked, so screens that depend on them (e.g. onboarding) redraw reliably.
    private static func storedDefault<T>(_ key: String, _ fallback: T) -> T {
        UserDefaults.standard.object(forKey: key) as? T ?? fallback
    }

    enum AppState: Equatable {
        case loading
        case signedOut
        case signedIn
    }

    private(set) var appState: AppState = .loading
    private(set) var currentUser: UserProfile? {
        didSet { LaunchProfile.remember(currentUser, signedInId: supabase.currentUserId()) }
    }

    /// APNs device token (hex), captured by the AppDelegate. Held until we have a signed-in user,
    /// then uploaded so the server can push "your recipe is ready" for background share-imports.
    private var apnsDeviceTokenHex: String?
    private var apnsEnvironment: String = "sandbox"
    /// The user's chosen profile photo, stored on-device (persisted). Shown as their avatar.
    private(set) var avatarImageData: Data? { didSet { persist(avatarImageData, "avatar.json") } }
    private var guestUserId: String = AppEnvironment.storedDefault("guest_user_id", "") { didSet { UserDefaults.standard.set(guestUserId, forKey: "guest_user_id") } }
    private var onboardedUserIdsRaw: String = AppEnvironment.storedDefault("onboarded_user_ids", "") { didSet { UserDefaults.standard.set(onboardedUserIdsRaw, forKey: "onboarded_user_ids") } }
    /// Set when the first-run onboarding is completed BEFORE the user signs in. On successful
    /// sign-in we attribute it to their account so they don't go through it again. Cleared then.
    private var preAuthOnboardingDone: Bool = AppEnvironment.storedDefault("pre_auth_onboarding_done", false) { didSet { UserDefaults.standard.set(preAuthOnboardingDone, forKey: "pre_auth_onboarding_done") } }
    /// Device-wide flag so guests also see the first-run flow once. Flipped by `markOnboarded()`.
    private var deviceOnboarded: Bool = AppEnvironment.storedDefault("device_onboarded", false) { didSet { UserDefaults.standard.set(deviceOnboarded, forKey: "device_onboarded") } }
    // Onboarding picks the app uses: goals order the feed, sources pick the how-to (OnboardingAnswers).
    private var onboardingGoalsRaw: String = AppEnvironment.storedDefault("onboarding.goals", "") { didSet { UserDefaults.standard.set(onboardingGoalsRaw, forKey: "onboarding.goals") } }
    private var onboardingSourcesRaw: String = AppEnvironment.storedDefault("onboarding.sources", "") { didSet { UserDefaults.standard.set(onboardingSourcesRaw, forKey: "onboarding.sources") } }
    /// Per signed-in user. Not @AppStorage — that key was one list for the whole phone.
    private var deletedRecipeIdsRaw: String = ""
    var recipes: [Recipe] = [] {
        didSet {
            // A server or catalog refresh can put a saved recipe's original text back: keep it in
            // the chosen recipe language (local, no network). The flag stops a second pass.
            if !overlayingLibraryLanguage, let kept = LibraryLanguage.overlay(recipes, libraryLanguage) {
                overlayingLibraryLanguage = true
                recipes = kept
                overlayingLibraryLanguage = false
            }
            persist(recipes, "recipes.json")
            RecipeMemo.prewarm(recipes)   // meal and cuisine answers ready before Home asks
            prewarmHealthFlags()          // diet and allergy checks too
        }
    }
    private(set) var selectedRecipe: Recipe?
    /// Library recipes in the chosen recipe language, with their original text (this phone only).
    private(set) var libraryLanguage: [String: LibraryTranslation] = [:] {
        didSet { persist(libraryLanguage, "library_language.json") }
    }
    /// While the Library is being put into a new language: how far it got. Nil when idle.
    private(set) var libraryLanguageProgress: (done: Int, total: Int)?
    /// Library recipes still in another language because the server didn't answer. Retried on its own.
    private(set) var libraryLanguageWaiting = 0
    /// Links shared while no CraveCircle server answered. Imported on their own once one is back.
    private(set) var offlineImports: [String] = [] {
        didSet {
            guard hydrated, let id = currentUser?.id, !id.isEmpty else { return }
            UserDefaults.standard.set(offlineImports, forKey: AccountScope.defaultsKey(userId: id, key: "offline_import_queue"))
        }
    }
    @ObservationIgnored private var offlineRetryTask: Task<Void, Never>?
    @ObservationIgnored private var recipeRefresh: (run: Task<Void, Never>, account: String?)?
    /// True while recipes are being read from the server (Home shows skeleton cards if it has none yet).
    private(set) var isLoadingRecipes = false
    /// The last shared link was already in the Library: the banner says so instead of "Plated".
    private(set) var lastImportWasDuplicate = false
    /// The last shared link couldn't reach any server and waits to import: the banner says "Saved for later".
    private(set) var lastImportSavedForLater = false
    @ObservationIgnored private var libraryLanguageTask: Task<Void, Never>?
    @ObservationIgnored private var overlayingLibraryLanguage = false
    @ObservationIgnored private var shareSyncTask: Task<Void, Never>?
    private(set) var importState: ImportFlowState = .idle {
        didSet {
            if !importState.isBusy || importState == .submitting { ImportPreview.shared.clear() }
            reflectImportInLiveActivity()
            pumpImportQueueIfIdle(after: oldValue)
            maybeOfferImportFeedback(after: oldValue)
        }
    }

    private static let importFeedbackWindow: TimeInterval = 3 * 24 * 60 * 60
    private static let importFeedbackMaxPerWindow = 2
    private static let recentImportsKey = "recent_import_times"
    private static let importFeedbackAsksKey = "import_feedback_ask_times"

    /// Remember when a recipe finished importing. Nothing is asked here: the prompt has to be
    /// earned by actually reading or cooking the recipe (`offerImportFeedbackIfEarned`).
    private func maybeOfferImportFeedback(after oldValue: ImportFlowState) {
        guard case .done(let recipeId) = importState else { return }
        if case .done = oldValue { return }
        var recent = recentImportTimes()
        recent[recipeId] = Date().timeIntervalSinceReferenceDate
        UserDefaults.standard.set(recent, forKey: Self.recentImportsKey)
        maybeOfferNPS()
    }

    /// Recipe id → import time, limited to imports from the last 3 days.
    private func recentImportTimes() -> [String: Double] {
        let cutoff = Date().timeIntervalSinceReferenceDate - Self.importFeedbackWindow
        let stored = UserDefaults.standard.dictionary(forKey: Self.recentImportsKey) as? [String: Double] ?? [:]
        return stored.filter { $0.value >= cutoff }
    }

    /// Called by the recipe page when the reader reaches the bottom, or comes back from
    /// Start Cooking. Asks only for a recipe imported in the last 3 days, once per recipe,
    /// and at most twice in any 3 days.
    func offerImportFeedbackIfEarned(recipeId: String) {
        guard pendingImportFeedbackRecipeId == nil, !isGuest else { return }
        var recent = recentImportTimes()
        let now = Date().timeIntervalSinceReferenceDate
        var asks = (UserDefaults.standard.array(forKey: Self.importFeedbackAsksKey) as? [Double] ?? [])
            .filter { $0 >= now - Self.importFeedbackWindow }
        guard ImportFeedbackRule.mayAsk(recipesOpened: recipesOpenedCount, importedRecently: recent[recipeId] != nil,
                                        asksInWindow: asks.count, maxPerWindow: Self.importFeedbackMaxPerWindow)
        else { return }
        asks.append(now)
        recent[recipeId] = nil
        UserDefaults.standard.set(asks, forKey: Self.importFeedbackAsksKey)
        UserDefaults.standard.set(recent, forKey: Self.recentImportsKey)
        pendingImportFeedbackRecipeId = recipeId
    }

    /// Different recipes this account has opened (the feedback sheet waits for 5).
    private static let recipesOpenedKey = "recipes_opened_ids"
    private var recipesOpenedDefaultsKey: String {
        AccountScope.defaultsKey(userId: currentUser?.id ?? "guest", key: Self.recipesOpenedKey)
    }
    var recipesOpenedCount: Int {
        (UserDefaults.standard.stringArray(forKey: recipesOpenedDefaultsKey) ?? []).count
    }
    private func noteRecipeOpened(_ id: String) {
        var ids = UserDefaults.standard.stringArray(forKey: recipesOpenedDefaultsKey) ?? []
        guard ids.count < 50, !ids.contains(id) else { return }   // only "how many", up to 50
        ids.append(id)
        UserDefaults.standard.set(ids, forKey: recipesOpenedDefaultsKey)
    }

    /// Called by the sheet when the user submits or dismisses.
    func acknowledgeImportFeedback() {
        pendingImportFeedbackRecipeId = nil
    }

    /// Offer the one-time account survey after 10 imported recipes or 20 distinct recipe views.
    func maybeOfferNPS() {
        guard appState == .signedIn, !isGuest,
              let userId = supabase.currentUserId(), !userId.isEmpty else { return }
        let viewedRecipeCount = Set(interactionHistory.filter { $0.eventType == "view" }.map(\.recipeId)).count
        let importedRecipeCount = recipes.filter { $0.ownerId == userId && $0.sourceUrl != nil }.count
        guard importedRecipeCount >= 10 || viewedRecipeCount >= 20 else { return }
        // A skip delays another ask, while a completed rating is permanently account-gated below.
        let last = Date(timeIntervalSinceReferenceDate: lastNPSPromptAtRaw)
        if Date().timeIntervalSince(last) < 90 * 24 * 60 * 60 { return }
        guard npsDismissCount < 3 else { return }
        guard !npsCheckInProgress else { return }
        npsCheckInProgress = true
        Task { @MainActor in
            defer { npsCheckInProgress = false }
            let key = AccountScope.defaultsKey(userId: userId, key: "nps_submitted")
            guard !UserDefaults.standard.bool(forKey: key) else { return }
            guard let submitted = await supabase.hasSubmittedNPS() else { return }
            if submitted {
                UserDefaults.standard.set(true, forKey: key)
                return
            }
            showNPSPrompt = true
        }
    }

    /// Submit a one-to-five star rating for CraveCircle.
    func submitNPS(rating: Int, text: String?) async -> Bool {
        let r = max(1, min(5, rating))
        let ok = await supabase.submitUserFeedback(
            kind: "nps", rating: r, text: text,
            context: [
                "imported_recipe_count": "\(recipes.filter { $0.ownerId == (supabase.currentUserId() ?? "") && $0.sourceUrl != nil }.count)",
                "viewed_recipe_count": "\(Set(interactionHistory.filter { $0.eventType == "view" }.map(\.recipeId)).count)"
            ]
        )
        if ok {
            if let userId = supabase.currentUserId() {
                UserDefaults.standard.set(true, forKey: AccountScope.defaultsKey(userId: userId, key: "nps_submitted"))
            }
            acknowledgeNPSPrompt(dismissed: false)
        }
        return ok
    }

    /// Called from the sheet on submit OR skip. Stamps the timestamp either way so we don't
    /// re-prompt tomorrow; increments the dismiss counter only on skip.
    func acknowledgeNPSPrompt(dismissed: Bool) {
        lastNPSPromptAtRaw = Date().timeIntervalSinceReferenceDate
        if dismissed { npsDismissCount += 1 }
        showNPSPrompt = false
    }

    /// FIFO of URLs the user shared while another import was running. Each new share lands here
    /// instead of being dropped; the pump auto-starts the next one as soon as the current import
    /// finishes, fails (after a 15s grace so the user sees why), or is cancelled.
    /// Kept per account (owner call 2026-12-25: share as many reels as you like, close the app,
    /// and every one still imports, each with its own card on Home).
    private(set) var importQueue: [String] = [] {
        didSet {
            guard hydrated, let id = currentUser?.id, !id.isEmpty else { return }
            UserDefaults.standard.set(importQueue, forKey: AccountScope.defaultsKey(userId: id, key: "import_queue"))
        }
    }

    /// Take a reel out of the waiting line (long-press its card on Home).
    func removeQueuedImport(_ link: String) {
        importQueue = ImportQueueRules.without(link, in: importQueue)
        offlineImports = ImportQueueRules.without(link, in: offlineImports)
    }

    /// Set while a 15s "failed, auto-dismiss" timer is in flight so we don't stack cancellations.
    private var queuePumpTask: Task<Void, Never>?
    /// The running "recipe cooking" Live Activity (Dynamic Island + Lock Screen), if any.
    #if !targetEnvironment(macCatalyst)
    @ObservationIgnored private var liveActivityTask: Task<Void, Never>?
    #endif
    private(set) var groceryItems: [GroceryItem] = [] { didSet { persist(groceryItems, "grocery.json") } }
    var groceryError: String?
    var errorMessage: String?

    // Infinite scroll (paged from the backend as the user scrolls; harmless offline/local-only).
    private(set) var isLoadingMore = false
    private(set) var hasMoreRecipes = true
    private var recipePage = 0
    private let recipePageSize = 20

    // Social & Follows
    private(set) var followedCreators: Set<String> = [] { didSet { persist(Array(followedCreators), "followed_creators.json") } }
    private(set) var savedRecipeIds: Set<String> = []

    // Friends & Circle
    private(set) var circleFriends: [FriendItem] = [] { didSet { persist(circleFriends, "circle_friends.json") } }
    private(set) var incomingRequests: [FriendRequestItem] = [] { didSet { persist(incomingRequests, "friend_requests_in.json") } }
    private(set) var outgoingRequests: [FriendRequestItem] = [] { didSet { persist(outgoingRequests, "friend_requests_out.json") } }

    // Collections
    // New installs start with zero collections. The sample "Weeknight Dinners · 8" collections
    // used to seed here but they looked like real content the user had created — a lie on first
    // launch. Collections now appear only after the user actually makes one.
    private(set) var ownedCollections: [CollectionItem] = [] { didSet { persist(ownedCollections, "owned_collections.json") } }
    private(set) var sharedCollections: [CollectionItem] = [] { didSet { persist(sharedCollections, "shared_collections.json") } }

    // Studio Drafts & Published
    // No preseeded drafts. A new creator sees "0 Drafts" in Studio until they actually write one.
    private(set) var studioDraftIds: Set<String> = [] { didSet { persist(Array(studioDraftIds), "studio_drafts.json") } }
    /// Scheduled cooks. Sorted by `when` ascending for display convenience.
    private(set) var plannedMeals: [PlannedMeal] = [] { didSet { persist(plannedMeals, "meal_plan.json") } }

    // Notifications & Activity
    private(set) var circleNotifications: [CircleNotificationItem] = [] { didSet { persist(circleNotifications, "notifications.json") } }

    // Recipe Comments
    // Comments start empty. Server-synced comments populate per recipe on first open. The sample
    // comments shipped as a default made every recipe look busier than it was.
    private(set) var recipeComments: [String: [RecipeComment]] = [:] { didSet { persist(recipeComments, "comments.json") } }
    /// Comments just submitted and not yet confirmed back from the server; cleared once seen in `remote`.
    private var pendingCommentIds: Set<UUID> = []
    /// Comments currently being deleted so an older in-flight poll cannot restore them mid-request.
    private var deletingCommentIds: Set<UUID> = []

    let config: AppConfig
    private let tokenStore: TokenStore
    private let authClient: SupabaseAuthClient
    private let apiClient: APIClient
    private var importTask: Task<Void, Never>?
    private var nutritionCache: [String: CachedRecipeNutrition] = [:]
    private let nutritionCacheLimit = 64

    /// Guards on-disk autosave: property `didSet`s only persist AFTER `hydrateLocal()` has loaded
    /// the saved state, so loading doesn't immediately overwrite the files. Writes go to the
    /// signed-in user's file, never the shared unscoped name.
    private var hydrated = false
    private func persist<T: Encodable>(_ value: T, _ file: String) {
        guard hydrated, let id = currentUser?.id, !id.isEmpty else { return }
        LocalStore.save(value, to: AccountScope.fileName(userId: id, file: file))
    }

    private func loadScoped<T: Decodable>(_ type: T.Type, _ file: String, userId: String) -> T? {
        LocalStore.load(type, from: AccountScope.fileName(userId: userId, file: file))
    }

    private func storeRecipeIdSet(_ ids: Set<String>, key: String) {
        guard hydrated, let id = currentUser?.id, !id.isEmpty else { return }
        UserDefaults.standard.set(Array(ids), forKey: AccountScope.defaultsKey(userId: id, key: key))
    }

    init(
        config: AppConfig = .current,
        tokenStore: TokenStore = TokenStore()
    ) {
        self.config = config
        self.tokenStore = tokenStore
        self.authClient = SupabaseAuthClient(config: config, tokenStore: tokenStore)
        self.apiClient = APIClient(config: config, tokenStore: tokenStore)
        self.supabase = SupabaseData(config: config, tokenStore: tokenStore)
        AppEnvironment.shared = self
    }

    /// Weak handle so the UIApplicationDelegate (APNs token / push tap) can reach the live
    /// environment without threading it through the view tree.
    static weak var shared: AppEnvironment?

    private let supabase: SupabaseData

    /// Copy the old unscoped files onto this user once, then never again.
    /// The owner id is recorded before the copy so a second account cannot claim the same files.
    private func claimLegacyFilesIfNeeded(userId: String) {
        let defaults = UserDefaults.standard
        let recorded = defaults.string(forKey: AccountScope.ownerKey)
        guard AccountScope.mayReadLegacy(userId: userId, recordedOwner: recorded) else { return }
        if recorded == nil {
            defaults.set(userId, forKey: AccountScope.ownerKey)
        }
        let fm = FileManager.default
        for file in AccountScope.personalFiles {
            let scopedURL = LocalStore.url(AccountScope.fileName(userId: userId, file: file))
            let legacyURL = LocalStore.url(file)
            if !fm.fileExists(atPath: scopedURL.path), fm.fileExists(atPath: legacyURL.path) {
                try? fm.copyItem(at: legacyURL, to: scopedURL)
            }
        }
        for key in AccountScope.personalDefaultsKeys {
            let scoped = AccountScope.defaultsKey(userId: userId, key: key)
            if defaults.object(forKey: scoped) == nil, let legacy = defaults.object(forKey: key) {
                defaults.set(legacy, forKey: scoped)
            }
        }
    }

    /// Load this user's library, photo, grocery, and the rest of their on-device setup.
    /// Sample recipes are still merged in so Discover works offline; they are not owned.
    /// Reads the saved recipes once in the background, so `hydrateLocal` finds every ingredient
    /// list already cleaned (IngredientListFormat keeps them) and the first screen isn't held up.
    /// Runs once; everything that needs recipes at launch waits for the same run.
    private static let warmedRecipes = Task.detached(priority: .userInitiated) {
        _ = Recipe.placeholderRecipes
        for name in LocalStore.names(endingWith: "recipes.json") { _ = LocalStore.load([Recipe].self, from: name) }
    }

    private func hydrateLocal() {
        let performanceStart = PerformanceDiagnostics.start()
        defer { PerformanceDiagnostics.record("Local hydration", since: performanceStart) }
        guard let userId = currentUser?.id, !userId.isEmpty else { return }
        hydrated = false
        claimLegacyFilesIfNeeded(userId: userId)
        let defaults = UserDefaults.standard
        deletedRecipeIdsRaw = defaults.string(forKey: AccountScope.defaultsKey(userId: userId, key: "deleted_recipe_ids")) ?? ""
        let localDeleted = deletedRecipeIds

        let saved = loadScoped([Recipe].self, "recipes.json", userId: userId) ?? []
        libraryLanguage = loadScoped([String: LibraryTranslation].self, "library_language.json", userId: userId) ?? [:]
        nutritionCache = loadScoped([String: CachedRecipeNutrition].self, "nutrition_cache.json", userId: userId) ?? [:]
        healthProfile = loadScoped(HealthProfile.self, "health_profile.json", userId: userId) ?? HealthProfile()
        var merged = saved.filter { !localDeleted.contains($0.id) }
        for i in merged.indices {
            if merged[i].id.hasPrefix("web-") { merged[i].title = WebRecipeParser.dishTitle(merged[i].title) }
            if let t = merged[i].thumbnailUrl, t.hasPrefix("file://"), let name = URL(string: t)?.lastPathComponent {
                merged[i].thumbnailUrl = name
            }
        }
        // Catalog dishes keep their creator ids. Never stamp them as this account's — a new user
        // should not own the starter set, and Library / Suggested must not treat them as personal.
        var restoredCatalog = false
        for (i, r) in merged.enumerated() {
            if let fresh = Recipe.placeholderRecipes.first(where: { $0.id == r.id }) {
                if merged[i].ownerId != fresh.ownerId { restoredCatalog = true }
                merged[i] = fresh
            }
        }
        let savedIds = Set(merged.map(\.id))
        for sample in Recipe.placeholderRecipes where !savedIds.contains(sample.id) { merged.append(sample) }
        recipes = merged.map { RecipeFinish.clean(NutritionEstimator.replacingCalorieHeadline($0)) }

        ownedCollections = loadScoped([CollectionItem].self, "owned_collections.json", userId: userId) ?? []
        sharedCollections = loadScoped([CollectionItem].self, "shared_collections.json", userId: userId) ?? []
        groceryItems = Self.sanitizedGroceryItems(
            Self.mergingHandAddedDuplicates(
                loadScoped([GroceryItem].self, "grocery.json", userId: userId) ?? []))
        studioDraftIds = Set(loadScoped([String].self, "studio_drafts.json", userId: userId) ?? [])
        plannedMeals = loadScoped([PlannedMeal].self, "meal_plan.json", userId: userId) ?? []
        followedCreators = Set(loadScoped([String].self, "followed_creators.json", userId: userId) ?? [])
        sharedLog = ActivityFeed.dedupedShares(
            loadScoped([SharedRecipeRecord].self, "shared_log.json", userId: userId) ?? []
        )
        unsyncedRecipeIds = Set(loadScoped([String].self, "unsynced_recipes.json", userId: userId) ?? [])
        preferredCuisines = Set(loadScoped([String].self, "preferred_cuisines.json", userId: userId) ?? [])
        avatarImageData = loadScoped(Data.self, "avatar.json", userId: userId)
        pendingInteractions = loadScoped([InteractionEvent].self, "pending_interactions.json", userId: userId) ?? []
        interactionHistory = loadScoped([InteractionEvent].self, "interaction_history.json", userId: userId) ?? []
        if let saved = loadScoped(SuggestionSnapshot.self, "suggested_feed.json", userId: userId) {
            suggestionSnapshot = saved
            setSuggestions(saved.recipes)
        }
        recipeComments = loadScoped([String: [RecipeComment]].self, "comments.json", userId: userId) ?? [:]
        circleNotifications = CircleNotificationItem.withoutSamples(
            loadScoped([CircleNotificationItem].self, "notifications.json", userId: userId) ?? []
        )
        circleFriends = loadScoped([FriendItem].self, "circle_friends.json", userId: userId) ?? []
        incomingRequests = loadScoped([FriendRequestItem].self, "friend_requests_in.json", userId: userId) ?? []
        outgoingRequests = loadScoped([FriendRequestItem].self, "friend_requests_out.json", userId: userId) ?? []

        savedRecipeIds = Set(defaults.array(forKey: AccountScope.defaultsKey(userId: userId, key: "saved_recipe_ids")) as? [String] ?? [])
        offlineImports = defaults.stringArray(forKey: AccountScope.defaultsKey(userId: userId, key: "offline_import_queue")) ?? []
        importQueue = defaults.stringArray(forKey: AccountScope.defaultsKey(userId: userId, key: "import_queue")) ?? []
        if !importQueue.isEmpty {
            // Reels still waiting from last time carry on by themselves once the app has settled.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard let self, !self.importState.isBusy else { return }
                self.startNextQueuedImport()
            }
        }
        CommunitySafety.shared.load(for: userId)   // this account's blocks and hidden comments
        likedRecipeIds = Set(defaults.array(forKey: AccountScope.defaultsKey(userId: userId, key: "liked_recipe_ids")) as? [String] ?? [])

        suggestionReasons = [:]
        suggestionSnapshot = nil
        suggestedRecipes = []
        selectedRecipe = nil
        myCreatorRequestStatus = nil
        pendingCreatorRequests = []
        searchDemands = []
        nutritionAttempted = []
        didThumbnailBackfill = false

        hydrated = true
        if restoredCatalog { persist(recipes, "recipes.json") }
        ensureLibraryLanguage()
        scheduleOfflineImportRetry()
    }

    /// Drop the previous account's in-memory setup without writing empty files over their store.
    private func clearPersonalState() {
        libraryLanguageTask?.cancel()
        libraryLanguageProgress = nil
        libraryLanguageWaiting = 0
        libraryLanguage = [:]
        offlineRetryTask?.cancel()
        offlineRetryTask = nil
        recipes = []
        healthProfile = HealthProfile()
        savedRecipeIds = []
        likedRecipeIds = []
        groceryItems = []
        ownedCollections = []
        sharedCollections = []
        studioDraftIds = []
        followedCreators = []
        unsyncedRecipeIds = []
        sharedLog = []
        pendingInteractions = []
        interactionHistory = []
        preferredCuisines = []
        avatarImageData = nil
        recipeComments = [:]
        pendingCommentIds = []
        deletingCommentIds = []
        circleNotifications = []
        circleFriends = []
        incomingRequests = []
        outgoingRequests = []
        suggestionReasons = [:]
        suggestionSnapshot = nil
        suggestedRecipes = []
        selectedRecipe = nil
        deletedRecipeIdsRaw = ""
        myCreatorRequestStatus = nil
        pendingCreatorRequests = []
        searchDemands = []
        nutritionAttempted = []
        nutritionCache = [:]
        recipeSwipeContext = nil
    }

    func bootstrap() async {
        let performanceStart = PerformanceDiagnostics.start()
        defer { PerformanceDiagnostics.record("Bootstrap flow", since: performanceStart) }
        #if DEBUG
        _ = CraveCircleInvariantChecks._runChecks
        #endif
        await Self.warmedRecipes.value
        guard tokenStore.readAccessToken() != nil else {
            if !guestUserId.isEmpty {
                continueAsGuest()
                Task { await refreshRecipes() }
                return
            }
            #if DEBUG
            continueAsGuest()
            Task { await refreshRecipes() }
            return
            #else
            appState = .signedOut
            return
            #endif
        }

        // Open straight to Home from what this phone already has; the server check runs after
        // (owner report 2026-12-26: the app hung on open while it waited for the network).
        if let saved = LaunchProfile.saved(for: supabase.currentUserId()) {
            currentUser = saved
            appState = .signedIn
            showGuestPaywall = false
            hydrateLocal()
            hydrateOnboardingAnswersFromProfile()
            Task { await confirmAccountAfterLaunch() }
            return
        }

        // Prefer the real Supabase profile (id = auth uid, correct role) so admin/creator persists
        // across launches; fall back to the homelab profile, then a generic user.
        if let profile = await supabase.fetchMyProfile() {
            currentUser = profile
            elevateFounderIfMatches(email: profile.username)
            appState = .signedIn
            showGuestPaywall = false
            hydrateLocal()
            hydrateOnboardingAnswersFromProfile()
            await loadAccountData()
            return
        }
        do {
            currentUser = try await apiClient.fetchProfile()
            appState = .signedIn
            hydrateLocal()
            await refreshRecipes()
            await fetchSuggestedFeed(force: true)
            await uploadDeviceTokenIfPossible()
            syncSharedUserId()
        } catch {
            if case APIError.unauthorized = error {
                tokenStore.clearSession()
                currentUser = nil
                appState = .signedOut
                return
            }
            currentUser = fallbackUser()
            appState = .signedIn
            hydrateLocal()
            await refreshRecipes()
            await fetchSuggestedFeed(force: true)
        }
    }

    /// After an instant open: read the profile again, and sign out only if the server says the
    /// sign-in is no longer valid (same rule as a normal launch). Offline keeps the saved one.
    private func confirmAccountAfterLaunch() async {
        if let profile = await supabase.fetchMyProfile() {
            if profile.id == currentUser?.id { currentUser = profile }
            elevateFounderIfMatches(email: profile.username)
        } else {
            do {
                _ = try await apiClient.fetchProfile()
            } catch {
                if case APIError.unauthorized = error {
                    LaunchProfile.forget()
                    signOut()
                    return
                }
            }
        }
        await loadAccountData()
    }

    /// Everything a signed-in launch reads from the server. Independent reads run together;
    /// refreshRecipes also re-reads likes and saves, so they are not asked for twice.
    private func loadAccountData() async {
        async let recipesRead: Void = refreshRecipes()
        async let feedRead: Void = fetchSuggestedFeed(force: true)
        async let mealPlanRead: Void = hydrateMealPlanFromServer()
        _ = await (recipesRead, feedRead, mealPlanRead)
        startLiveSync()
        await uploadDeviceTokenIfPossible()
        syncSharedUserId()
    }

    func signIn(email: String, password: String) async {
        do {
            _ = try await authClient.signIn(email: email, password: password)
            await finishAuthenticatedSession(email: email)
        } catch {
            appState = .signedOut
            errorMessage = error.localizedDescription
        }
    }

    /// Founder gets admin automatically — needed to approve creator requests from day one.
    /// Keyed to the exact email so a random account can't elevate itself. We check three sources
    /// so the Google sign-in path (which never carries a typed email) still works:
    ///   1. the email the caller typed into the sign-in form,
    ///   2. the authenticated JWT's `email` claim (Supabase populates this for OAuth too),
    ///   3. the profile's username, as a last-resort fallback.
    /// On a match we also PATCH the role on Supabase so RLS-gated writes line up with the local
    /// `role = .admin`; without that server-side truth every publish would still be rejected.
    private func elevateFounderIfMatches(email: String?) {
        let founderEmail = "adityagupta2646@gmail.com"
        guard let cur = currentUser else { return }
        let typed = email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let authEmail = (supabase.currentUserEmail() ?? "").lowercased()
        let handle = (cur.username ?? "").lowercased()
        guard typed == founderEmail || authEmail == founderEmail || handle == founderEmail else { return }
        if cur.role == .admin { return }
        currentUser = UserProfile(
            id: cur.id, username: cur.username, fullName: cur.fullName, avatarUrl: cur.avatarUrl,
            role: .admin, bio: cur.bio,
            instagramUrl: cur.instagramUrl, tiktokUrl: cur.tiktokUrl,
            youtubeUrl: cur.youtubeUrl, facebookUrl: cur.facebookUrl
        )
        // Mirror the role to Supabase. Fire-and-forget: if it fails, the local admin role still
        // works for client UI, but server writes may be rejected until the next launch retries.
        Task { _ = await supabase.updateMyRole(.admin) }
    }

    func signInWithGoogle() async {
        do {
            _ = try await authClient.signInWithGoogle()
            await finishAuthenticatedSession(email: nil)
        } catch GoogleAuthError.canceled {
            appState = .signedOut
        } catch {
            appState = .signedOut
            errorMessage = error.localizedDescription
        }
    }

    private func finishAuthenticatedSession(email: String?) async {
        let guestId = guestUserId
        let carried: [Recipe] = guestId.isEmpty ? [] : recipes.filter { $0.ownerId == guestId }
        hydrated = false
        // Must land on a profile backed by a real auth.uid. If both servers refuse (network dead
        // mid-signin, Supabase up but RLS blocks us) we DO NOT invent a stand-in — a fake id
        // like "local-chef" means every subsequent write silently fails RLS. Sign the user back
        // out with an error so they know to retry instead of using a half-broken app.
        if let profile = await supabase.fetchMyProfile() {
            currentUser = profile
        } else if let profile = try? await apiClient.fetchProfile() {
            currentUser = profile
        } else {
            tokenStore.clearSession()
            currentUser = nil
            appState = .signedOut
            errorMessage = "Signed in, but couldn't load your profile. Check your connection and try again."
            return
        }
        elevateFounderIfMatches(email: email)
        // Fresh sign-in → clear the guest free-view counter so the previous session's taps don't
        // follow them in. The user's own likes/follows/saves are user-id-scoped elsewhere, so they
        // naturally start empty for a brand-new account.
        resetGuestViewCounter()
        // Move everything the guest did on this device over to the signed-in account BEFORE we
        // hydrate — likes, saves, follows, comments, notifications, drafts, grocery list, picked
        // cuisines, interaction history. Nothing of theirs should get stranded on the guest id.
        var guestFollows: [String] = []
        if let userId = currentUser?.id, !guestId.isEmpty, userId != guestId {
            guestFollows = loadScoped([String].self, "followed_creators.json", userId: guestId) ?? []
            migrateGuestDataIfNeeded(fromGuestId: guestId, toUserId: userId)
        }
        hydrateLocal()
        if let userId = currentUser?.id, !carried.isEmpty {
            for var recipe in carried {
                recipe.ownerId = userId
                if let index = recipes.firstIndex(where: { $0.id == recipe.id }) {
                    recipes[index] = recipe
                } else {
                    recipes.insert(recipe, at: 0)
                }
            }
        }
        if !guestId.isEmpty { guestUserId = "" }
        // Answers given before signing in go up to a profile that has none, so the next phone
        // (or a reinstall) starts with them instead of asking again.
        if let local = OnboardingAnswers.load(), let p = currentUser,
           local.shouldUpload(profileCuisines: p.preferredCuisines, profileGoals: p.goals, profileSources: p.recipeSources) {
            let cuisines = local.cuisines.sorted(), goals = local.goals.map(\.rawValue).sorted()
            let habits = local.habits.map(\.rawValue).sorted()
            currentUser?.preferredCuisines = cuisines
            currentUser?.goals = goals
            currentUser?.recipeSources = habits
            Task { _ = await supabase.saveOnboardingAnswers(cuisines: cuisines, goals: goals, sources: habits, hearAbout: nil) }
        }
        hydrateOnboardingAnswersFromProfile()   // carry recommender state over from the profile
        // Follows made as a guest only lived on this phone: send them to the account.
        for handle in guestFollows where !handle.isEmpty {
            Task {
                guard let id = await supabase.resolveProfileId(username: handle) else { return }
                _ = await supabase.setFollow(creatorId: id, following: true)
            }
        }
        appState = .signedIn
        // The user is now a real signed-in account — if any guest-era paywall was still raised
        // the sheet would re-present on MainTabView. Drop it unconditionally.
        showGuestPaywall = false
        // If the user went through onboarding before signing in, attribute it to this id so they
        // don't see it a second time (locally + server-side).
        if preAuthOnboardingDone, currentUser?.onboardedAt == nil, !isGuest {
            markOnboarded()
            preAuthOnboardingDone = false
        }
        // R5: did the user, back when they were a guest, try to share a reel in and get told
        // "sign in first"? Kick that URL back into the import queue now. One-shot: consumed and
        // cleared. No-op if there's nothing stashed.
        if let deferred = UserDefaults.standard.string(forKey: Self.deferredImportKey),
           !deferred.isEmpty, !importState.isBusy {
            UserDefaults.standard.removeObject(forKey: Self.deferredImportKey)
            Task { await self.startImport(from: deferred) }
        }
        await refreshRecipes()
        await hydrateLikesAndSavesFromServer()
        startLiveSync()
        await hydrateMealPlanFromServer()
        await uploadDeviceTokenIfPossible()   // token may have arrived before login
        syncSharedUserId()
    }

    /// Pull the signed-in user's likes + saves from the server: the server decides, except for a
    /// tap still on its way (ToggleSetMerge). Runs at sign-in, on pull to refresh and whenever
    /// the app comes back, so a like or unlike made on another device shows here.
    /// Instant updates of this account's likes and saves from its other devices (LiveSync.swift).
    func startLiveSync() {
        guard hasRealSession, let uid = supabase.currentUserId(), !uid.isEmpty else { return }
        let db = supabase
        Task {
            await LiveSync.shared.start(
                userId: uid, supabaseURL: config.supabaseURL, anonKey: config.supabaseAnonKey,
                token: { await db.currentPass() },
                onChange: { [weak self] what in
                    // A like or save re-reads likes and saves; a new, edited or deleted recipe
                    // (an import on another phone) re-reads recipes too.
                    if what == "recipes" { await self?.refreshRecipes() } else { await self?.hydrateLikesAndSavesFromServer() }
                })
        }
    }

    func hydrateLikesAndSavesFromServer() async {
        guard hasRealSession else { return }
        guard let (serverLikes, serverSaves) = await supabase.fetchMyLikesAndSaves() else { return }

        // A tap still waiting to be sent keeps its phone value: the refresh must not flip a heart
        // the user just changed (ToggleSetMerge, tested in LogicTests).
        let likes = ToggleSetMerge.merge(local: likedRecipeIds, server: serverLikes, pending: likeWrites.pendingKeys)
        let saves = ToggleSetMerge.merge(local: savedRecipeIds, server: serverSaves, pending: saveWrites.pendingKeys)

        let mergedLikes = likes.merged
        let mergedSaves = saves.merged
        await MainActor.run {
            likedRecipeIds = mergedLikes
            savedRecipeIds = mergedSaves
        }
        storeRecipeIdSet(mergedLikes, key: "liked_recipe_ids")
        storeRecipeIdSet(mergedSaves, key: "saved_recipe_ids")
    }

    /// Carry the guest's on-device state into the signed-in account, then wipe the guest's
    /// scoped files + defaults so nothing is left behind. Union-merge where the new account
    /// already has data from a previous sign-in on this device; wholesale-move otherwise.
    private func migrateGuestDataIfNeeded(fromGuestId guestId: String, toUserId userId: String) {
        let defaults = UserDefaults.standard
        // 1. UserDefaults sets (likes / saves / deleted ids) — union.
        for key in AccountScope.personalDefaultsKeys {
            let gKey = AccountScope.defaultsKey(userId: guestId, key: key)
            let uKey = AccountScope.defaultsKey(userId: userId, key: key)
            let guestVals = Set(defaults.array(forKey: gKey) as? [String] ?? [])
            if guestVals.isEmpty { continue }
            let existing = Set(defaults.array(forKey: uKey) as? [String] ?? [])
            let merged = existing.union(guestVals)
            defaults.set(Array(merged), forKey: uKey)
            defaults.removeObject(forKey: gKey)
        }
        // 2. Scoped files — if target doesn't exist, move the guest file over; otherwise leave
        //    the target in place (the new account's own data wins for anything decoded here).
        //    This keeps the merge simple: guests rarely have overlapping state on first sign-in.
        for file in AccountScope.personalFiles {
            let gName = AccountScope.fileName(userId: guestId, file: file)
            let uName = AccountScope.fileName(userId: userId, file: file)
            LocalStore.moveIfTargetMissing(from: gName, to: uName)
            LocalStore.remove(gName)
        }
        // 3. Deleted-recipe-ids key is a scoped String, not an array — carry it too.
        let gDel = AccountScope.defaultsKey(userId: guestId, key: "deleted_recipe_ids")
        if let s = defaults.string(forKey: gDel), !s.isEmpty {
            let uDel = AccountScope.defaultsKey(userId: userId, key: "deleted_recipe_ids")
            let existing = defaults.string(forKey: uDel) ?? ""
            let union = Set(existing.split(separator: ",").map(String.init))
                .union(Set(s.split(separator: ",").map(String.init)))
                .filter { !$0.isEmpty }
            defaults.set(union.sorted().joined(separator: ","), forKey: uDel)
            defaults.removeObject(forKey: gDel)
        }
    }

    func signUp(email: String, password: String) async throws -> SupabaseAuthClient.SignUpOutcome {
        try await authClient.signUp(email: email, password: password)
    }

    /// Set the user's profile photo (stored on-device). Downscaled JPEG keeps it small.
    func setAvatar(_ data: Data) {
        avatarImageData = data
    }

    /// Edit display name / username. Updates locally right away and pushes to the profile row so it
    /// persists and is visible to others. Empty fields are ignored.
    enum ProfileSaveOutcome { case ok, usernameTaken, failed(String?) }

    /// Patch any editable profile field. Username changes are protected server-side by a UNIQUE
    /// constraint; .usernameTaken is bubbled up so the UI can show "that handle's taken".
    func updateProfile(fullName: String? = nil,
                       username: String? = nil,
                       bio: String? = nil,
                       instagram: String? = nil,
                       tiktok: String? = nil,
                       youtube: String? = nil,
                       facebook: String? = nil,
                       pinterest: String? = nil) async -> ProfileSaveOutcome {
        func trim(_ v: String?) -> String? { v?.trimmingCharacters(in: .whitespacesAndNewlines) }
        let name = trim(fullName)
        var handle = trim(username); if let h = handle, h.hasPrefix("@") { handle = String(h.dropFirst()) }
        let b = trim(bio), ig = trim(instagram), tt = trim(tiktok), yt = trim(youtube), fb = trim(facebook), pin = trim(pinterest)

        // A guest has no server profile; keep the edit on this phone.
        let result = guestHasFullAccess ? .ok : await supabase.updateMyProfile(
            fullName:     name,
            username:     (handle?.isEmpty == false) ? handle : nil,
            avatarUrl:    nil,
            bio:          b,
            instagramUrl: ig,
            tiktokUrl:    tt,
            youtubeUrl:   yt,
            facebookUrl:  fb,
            pinterestUrl: pin
        )
        switch result {
        case .ok: break
        case .usernameTaken: return .usernameTaken
        case .failed(let reason): return .failed(reason)
        }
        // Mirror the write locally so the UI doesn't need a round-trip to reflect the change.
        if var cur = currentUser {
            if let n = name, !n.isEmpty { cur.fullName = n }
            if let h = handle, !h.isEmpty { cur.username = h }
            if let b { cur.bio = b.isEmpty ? nil : b }
            if let ig { cur.instagramUrl = ig.isEmpty ? nil : ig }
            if let tt { cur.tiktokUrl    = tt.isEmpty ? nil : tt }
            if let yt { cur.youtubeUrl   = yt.isEmpty ? nil : yt }
            if let fb { cur.facebookUrl  = fb.isEmpty ? nil : fb }
            if let pin { cur.pinterestUrl = pin.isEmpty ? nil : pin }
            currentUser = cur
        }
        return .ok
    }

    /// Admin-only: toggle another user's blue tick. The admin-requests screen calls this when
    /// approving a creator the admin wants to verify at the same time.
    func setUserVerified(userId: String, verified: Bool) async -> Bool {
        guard isAdmin else { return false }
        return await supabase.setUserVerified(userId: userId, verified: verified)
    }

    /// Admin-only pull of the Signals aggregates (most liked / saved / viewed). Returns nil
    /// if the caller isn't an admin or the server rejected the RPC.
    func loadAdminSignals(topN: Int = 10) async -> AdminSignals? {
        guard isAdmin else { return nil }
        return await supabase.adminSignals(topN: topN)
    }

    /// Admin-only: deactivate (or re-activate) another account. Flips `profiles.disabled`. The
     /// disabled user is signed out of this device the next time bootstrap runs; the server trigger
     /// `enforce_disabled_admin_only` protects the column against anyone who isn't admin.
    func setUserDisabled(userId: String, disabled: Bool) async -> Bool {
        guard isAdmin else { return false }
        return await supabase.setUserDisabled(userId: userId, disabled: disabled)
    }

    /// Any signed-in user can file a report against a recipe, a comment, or another user.
    /// Guests go through the sign-in wall first — reporting needs an identity.
    func submitReport(targetType: ReportTargetType, targetId: String, reason: String, note: String? = nil) async -> Bool {
        if isGuest, Self.guestRestrictionsEnabled {
            promptGuestToSignIn(reason: .generic)
            return false
        }
        return await supabase.submitReport(targetType: targetType.rawValue, targetId: targetId, reason: reason, note: note)
    }

    enum ReportTargetType: String { case recipe, comment, user }

    // Admin: the community reports queue (Profile > Admin tools > Community reports).
    func openCommunityReports() async -> [SupabaseData.CommunityReportRow]? {
        guard isAdmin else { return nil }
        return await supabase.openReports()
    }
    func closeCommunityReport(id: UUID) async -> Bool { isAdmin ? await supabase.closeReport(id: id) : false }
    func reportedCommentText(id: String) async -> String? { await supabase.commentText(id: id) }
    func adminDeleteComment(id: String) async -> Bool {
        guard isAdmin, let uuid = UUID(uuidString: id) else { return false }
        return await supabase.deleteComment(id: uuid)
    }

    // Blocks are kept by CommunitySafety (on this phone) and mirrored to the server here.
    func blockedUserIdsOnServer() async -> [String]? { await supabase.blockedUserIds() }
    func saveBlockOnServer(userId: String) async -> Bool { await supabase.block(userId: userId) }
    func removeBlockOnServer(userId: String) async -> Bool { await supabase.unblock(userId: userId) }

    /// Public profile fetch for CreatorProfileSheet — gets bio, socials, verified for any user.
    func fetchPublicProfile(username: String) async -> UserProfile? {
        await supabase.fetchProfile(username: username)
    }

    /// Same as above but by user id — used by the admin creator-request review to show the
    /// applicant's profile card without the viewer having to search the directory.
    func fetchPublicProfileById(_ userId: String) async -> UserProfile? {
        await supabase.fetchProfile(id: userId)
    }

    func signOut() {
        LaunchProfile.forget()
        Task { await LiveSync.shared.stop() }
        hydrated = false          // don't let clearing state overwrite the previous user's files
        importTask?.cancel()
        tokenStore.clearSession()
        Task { await SwiggyAccount.shared.forgetDevice() }   // the next person connects their own Swiggy
        clearPersonalState()
        currentUser = nil
        importState = .idle
        appState = .signedOut
        syncSharedUserId()   // clear the shared user id so shares aren't attributed to a signed-out user
    }

    // MARK: - Push notifications (background share-import "recipe ready")

    /// Called by the AppDelegate when APNs hands us a device token. Store it and upload if we already
    /// have a signed-in user (covers "token arrives after login"). DORMANT until APNs is configured
    /// on a paid Apple team — before that, registration fails and this is simply never called.
    func registerAPNSToken(_ tokenData: Data, environment: String) {
        apnsDeviceTokenHex = tokenData.map { String(format: "%02x", $0) }.joined()
        apnsEnvironment = environment
        Task { await uploadDeviceTokenIfPossible() }
    }

    /// Upload the APNs token to the server, tied to the current (non-guest) user. Safe to call
    /// repeatedly; no-ops until we have both a token and a real signed-in user. Called on login and
    /// whenever a token arrives, so either ordering works.
    func uploadDeviceTokenIfPossible() async {
        guard let token = apnsDeviceTokenHex, !token.isEmpty,
              let user = currentUser, !isGuest, !user.id.isEmpty else { return }
        try? await apiClient.registerDevice(apnsToken: token, environment: apnsEnvironment)
    }

    /// Publish the signed-in user id to the Share Extension (via App Group) so a background
    /// share-import is attributed to this user and the "recipe ready" push targets only their
    /// devices. Cleared on sign-out / guest so we never push to the wrong person.
    func syncSharedUserId() {
        guard let d = UserDefaults(suiteName: Self.appGroupID) else { return }
        if let id = currentUser?.id, !isGuest, !id.isEmpty {
            d.set(id, forKey: "shared_user_id")
        } else {
            d.removeObject(forKey: "shared_user_id")
        }
        // Share Extension runs in a separate process and can't read the app's @AppStorage, so mirror
        // the chosen Recipe Language into the App Group — otherwise shared reels import in English.
        d.set(AppLanguage.preferred.rawValue, forKey: "shared_recipe_language")
    }

    /// A "recipe ready" push was tapped → open the finished recipe (already synced to the library),
    /// and refresh so it's present even if the sync hadn't landed yet.
    func handlePushOpen(_ userInfo: [AnyHashable: Any]) {
        // Open it first: a slow connection must not hold a recipe that is already here.
        if let id = userInfo["recipe_id"] as? String, !id.isEmpty { openRecipe(id: id) }
        Task { await refreshRecipes() }
    }



    /// True when this recipe belongs to the user's personal on-device library (imported reels or user-created recipes).
    /// These are protected from being overwritten or clobbered by remote public feed syncs.
    func isUserLibraryRecipe(_ recipe: Recipe) -> Bool {
        isOwner(of: recipe) || unsyncedRecipeIds.contains(recipe.id)
    }

    /// Opening the app from a share asks for this several times at once: they share one run.
    func refreshRecipes() async {
        // Pull to refresh and coming back to the app also re-read likes and saves, so a change
        // made on another device shows here (2026-12-26).
        Task { await hydrateLikesAndSavesFromServer() }
        let account = currentUser?.id
        if let running = recipeRefresh {
            await running.run.value
            if running.account == account { return }   // someone just signed in: read it again as them
        }
        let run = Task { await loadLatestRecipes() }
        recipeRefresh = (run, account)
        isLoadingRecipes = true
        await run.value
        if recipeRefresh?.run == run {
            recipeRefresh = nil
            isLoadingRecipes = false
        }
    }

    private func loadLatestRecipes() async {
        await Self.warmedRecipes.value
        let performanceStart = PerformanceDiagnostics.start()
        defer { PerformanceDiagnostics.record("Recipe refresh + sync", since: performanceStart) }
        // Instant day-0 fallback: seed with static samples if local store is empty
        if recipes.isEmpty {
            recipes = Recipe.placeholderRecipes
        }

        // Fast cloud sync from Supabase (sub-250ms via Cloudflare edge)
        if let remote = await supabase.fetchRecipes(offset: 0) {
            let localDeleted = deletedRecipeIds
            let remoteIds = Set(remote.map(\.id))
            let sampleIds = Set(Recipe.placeholderRecipes.map(\.id))
            // Prune deleted remote recipes while strictly protecting user library & static samples
            var merged = recipes.filter { isUserLibraryRecipe($0) || remoteIds.contains($0.id) || sampleIds.contains($0.id) }
            var changed = (merged.count != recipes.count)
            for r in remote where !unsyncedRecipeIds.contains(r.id) && !localDeleted.contains(r.id) {
                if let i = merged.firstIndex(where: { $0.id == r.id }) {
                    // PROTECT: Do not overwrite user-imported or personal recipes with remote rows
                    if isUserLibraryRecipe(merged[i]) {
                        continue
                    }
                    if merged[i] != r { merged[i] = r; changed = true }
                } else {
                    merged.append(r)
                    changed = true
                }
            }
            if changed {
                recipes = merged
                await fetchSuggestedFeed(force: true)
            }
            recipePage = 1
            hasMoreRecipes = remote.count >= 50
        }

        // Layer newly published cloud recipes on top + push any local edits.
        await syncRecipes()
    }

    /// Infinite scroll: append the next page of recipes from Supabase cloud as the user nears the end.
    /// Pages from Supabase; on error/empty it simply stops gracefully without UI freezes.
    func loadMoreRecipes() async {
        let performanceStart = PerformanceDiagnostics.start()
        defer { PerformanceDiagnostics.record("Load more recipes", since: performanceStart) }
        guard !isLoadingMore, hasMoreRecipes else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let next = await supabase.fetchRecipes(limit: recipePageSize, offset: recipePage * recipePageSize) {
            if next.count < recipePageSize { hasMoreRecipes = false }
            let existing = Set(recipes.map(\.id))
            let localDeleted = deletedRecipeIds
            let fresh = next.filter { !existing.contains($0.id) && !localDeleted.contains($0.id) }
            if !fresh.isEmpty { recipes.append(contentsOf: fresh) }
            recipePage += 1
        } else {
            hasMoreRecipes = false
        }
    }

    func addPreviewRecipe() {
        let next = Recipe(
            id: UUID().uuidString,
            ownerId: currentUser?.id ?? "",
            title: "New Recipe Draft",
            description: "A local preview recipe while backend content is loading.",
            prepTime: "10 min",
            cookTime: "15 min",
            ingredients: [IngredientGroup(groupName: "Main", items: ["1 cup flour", "2 eggs"])],
            directions: [DirectionStep(stepIndex: 1, text: "Mix ingredients"), DirectionStep(stepIndex: 2, text: "Cook and serve")],
            thumbnailUrl: nil,
            ownerUsername: currentUser?.username ?? "@previewchef"
        )
        recipes.insert(next, at: 0)
    }

    /// The recipe list the detail pager should swipe through. Set alongside `selectedRecipe`
    /// whenever the caller has a narrower context (e.g. Library's Liked/Saved/Created tabs) so a
    /// left/right swipe stays inside what's actually on screen, not the full unfiltered library.

    /// Owner call (2026-10-28): a guest gets 10 free recipe opens, then a sign-in wall. We count
     /// UNIQUE recipe ids so re-tapping the same card doesn't burn through the budget.
    static let guestViewLimit = 10
    /// Off for now (owner call): guests can open any number of recipes. Set to true to bring back
    /// the `guestViewLimit` wall. Likes, saves, comments and imports still need an account.
    static let guestViewLimitEnabled = false
    /// Off for now (owner call): a guest can do everything a signed-in user can — import, like,
    /// save, follow, comment, plan, open Studio. Set to true to bring the sign-in walls back.
    /// Without an account nothing reaches the server, so guest activity stays on this phone.
    static let guestRestrictionsEnabled = false
    /// True when guest sign-in walls are switched off and this user is a guest.
    /// True when this person may start another import (a guest has GuestImportAllowance.limit).
    var canStartImport: Bool {
        (!isGuest && hasRealSession) || GuestImportAllowance.canImport(used: GuestImportAllowance.used)
    }
    var guestHasFullAccess: Bool { !Self.guestRestrictionsEnabled && (isGuest || !hasRealSession) }
    private var guestViewedIdsRaw: String = AppEnvironment.storedDefault("guest_viewed_ids", "") { didSet { UserDefaults.standard.set(guestViewedIdsRaw, forKey: "guest_viewed_ids") } }
    /// Timestamp of the most recent app-active transition. Used by the daily-nudge scheduler to
    /// avoid pinging an actively-engaged user. Stored as reference-date seconds for @AppStorage.
    private var lastAppActiveAtRaw: Double = AppEnvironment.storedDefault("last_app_active_at", 0) { didSet { UserDefaults.standard.set(lastAppActiveAtRaw, forKey: "last_app_active_at") } }
    /// Transient: the imported recipe the "how did that go?" sheet is asking about.
    var pendingImportFeedbackRecipeId: String?

    /// NPS prompt timing and skip count; successful ratings are permanently account-gated.
    private var lastNPSPromptAtRaw: Double = AppEnvironment.storedDefault("last_nps_prompt_at", 0) { didSet { UserDefaults.standard.set(lastNPSPromptAtRaw, forKey: "last_nps_prompt_at") } }
    private var npsDismissCount: Int = AppEnvironment.storedDefault("nps_dismiss_count", 0) { didSet { UserDefaults.standard.set(npsDismissCount, forKey: "nps_dismiss_count") } }
    var showNPSPrompt: Bool = false
    private var npsCheckInProgress = false
    private var lastAppActiveAt: Date? {
        lastAppActiveAtRaw > 0 ? Date(timeIntervalSinceReferenceDate: lastAppActiveAtRaw) : nil
    }
    var showGuestPaywall = false

    private var guestViewedIds: Set<String> {
        get { Set(guestViewedIdsRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }) }
        set { guestViewedIdsRaw = newValue.sorted().joined(separator: ",") }
    }

    /// Signed-in users: always true. Guests: true until they've opened `guestViewLimit` distinct
    /// recipes, then false (and the paywall is raised). Called from `selectRecipe`.
    func canViewRecipe(_ recipeId: String? = nil) -> Bool {
        if !isGuest || !Self.guestViewLimitEnabled { return true }
        var seen = guestViewedIds
        if let id = recipeId { seen.insert(id); guestViewedIds = seen }
        if seen.count > Self.guestViewLimit {
            promptGuestToSignIn(reason: .generic)
            return false
        }
        return true
    }

    /// Clears the per-id counter on sign-in / sign-up so the next guest session starts fresh.
    func resetGuestViewCounter() {
        guestViewedIdsRaw = ""
    }

    /// How many free recipe views the guest has left. UI hint — a small chip under the search bar.
    var guestViewsRemaining: Int {
        guard isGuest, Self.guestViewLimitEnabled else { return Int.max }
        return max(0, Self.guestViewLimit - guestViewedIds.count)
    }

    /// Guest tried to import, publish, share, or do anything that writes to our catalog. Raises
    /// the paywall with a message that invites them in rather than scolding them.
    func promptGuestToSignIn(reason: GuestPromptReason) {
        guestPaywallMessage = reason.copy
        showGuestPaywall = true
        Haptics.warning()
    }

    /// Copy for the paywall sheet. Changes based on what the guest tried to do.
    var guestPaywallMessage: String = GuestPromptReason.generic.copy

    enum GuestPromptReason {
        case generic, importRecipe, importLimit, publishRecipe, follow, like, save, comment, share, report, feedback, shareImport

        /// Owner call (2026-12-19): a like or a comment is something other people see, so a guest
        /// is always asked to sign in for these, even while the other guest walls are off.
        /// A report needs to know who sent it (2026-12-25).
        var alwaysNeedsAccount: Bool {
            self == .like || self == .comment || self == .report || self == .feedback || self == .shareImport
        }

        var copy: String {
            switch self {
            case .generic:
                return "You're exploring as a guest — sign in to use the full app."
            case .importRecipe:
                return "You're a guest. Sign in to import this recipe into your library."
            case .importLimit:
                return "You've used your \(GuestImportAllowance.limit) free imports as a guest. Sign in to keep importing recipes."
            case .publishRecipe:
                return "You're a guest. Sign in to publish a recipe on CraveCircle."
            case .follow:
                return "You're a guest. Sign in to follow creators and build your feed."
            case .like:
                return "You're a guest. Sign in to like recipes."
            case .save:
                return "You're a guest. Sign in to save recipes you love."
            case .comment:
                return "You're a guest. Sign in to join the conversation."
            case .share:
                return "You shared a recipe with us — we'd love you to keep it. Sign in to add it to your library."
            case .report:
                return "You're a guest. Sign in to send a report, so we can follow up with you."
            case .feedback:
                return "You're a guest. Sign in to write to us, so we can reply to you."
            case .shareImport:
                return "You're a guest. Sign in to share recipes you imported, so your friends can open them."
            }
        }
    }

    private(set) var recipeSwipeContext: [Recipe]?

    /// The photo the open recipe page expanded from, so going back shrinks into it. Observed:
    /// the recipe page reads it when it is pushed; it changes together with `selectedRecipe`.
    private(set) var recipeZoomSourceID: String?
    @ObservationIgnored private var pendingZoomSource: String?

    /// Call right before `selectRecipe` from a tap on a photo marked `.recipeZoomSource(id)`.
    func zoomNext(from id: String?) {
        pendingZoomSource = id
    }

    func selectRecipe(_ recipe: Recipe, in context: [Recipe]? = nil) {
        noteRecipeOpened(recipe.id)
        // The card the tap came from (RecipeZoom.swift), used once. Only a fresh open takes it;
        // swiping between recipes inside the page keeps the card the page opened from.
        let zoom = pendingZoomSource
        pendingZoomSource = nil
        // For guests this records the recipe id in the view budget. Returns false (and raises
        // the paywall) once they've opened `guestViewLimit` distinct recipes.
        guard canViewRecipe(recipe.id) else { return }
        if selectedRecipe == nil { recipeZoomSourceID = zoom }
        recipeSwipeContext = context
        var openedRecipe = recipe
        if let cached = nutritionCache[recipe.id],
           cached.signature == NutritionEstimator.cacheSignature(for: recipe) {
            openedRecipe.nutrition = Self.preferredNutrition(stored: recipe.nutrition, computed: cached.nutrition)
        }
        selectedRecipe = openedRecipe
        refreshAuthoritativeNutrition(for: openedRecipe)
    }

    private var nutritionAttempted = Set<String>()

    /// Which numbers to show. A stored value that is itself only an estimate (seed rows carry
    /// one with no ingredient working behind it) loses to the estimate worked out from this
    /// recipe's own ingredients. Stated or server-verified values always win.
    /// The numbers a screen should show for `recipe`, read straight from the estimate cache so a
    /// later refresh of the recipe from the server cannot put the stored estimate back.
    func shownNutrition(for recipe: Recipe) -> RecipeNutrition? {
        guard let cached = nutritionCache[recipe.id],
              cached.signature == NutritionEstimator.cacheSignature(for: recipe) else { return recipe.nutrition }
        return Self.preferredNutrition(stored: recipe.nutrition, computed: cached.nutrition)
    }

    static func preferredNutrition(stored: RecipeNutrition?, computed: RecipeNutrition) -> RecipeNutrition {
        guard let stored else { return computed }
        return stored.estimated && computed.calories > 0 ? computed : stored
    }

    /// Estimate missing nutrition off-main with the bundled offline food database. Persist only
    /// this bounded per-account cache, including the ingredient breakdown. Server nutrition wins.
    func refreshAuthoritativeNutrition(for recipe: Recipe) {
        guard recipe.needsEnglishIngredients else { return computeNutrition(for: recipe) }
        // Saved in Hindi, Tamil... with no English copy: get one first, then count.
        Task { [weak self] in
            let ready = await self?.withEnglishIngredients(recipe) ?? recipe
            self?.computeNutrition(for: ready)
        }
    }

    /// `recipe` with its ingredients in English too, stored for next time. From its original text
    /// when that was English, else from the server or the phone's translator. Unchanged when
    /// neither can: the next open tries again.
    private func withEnglishIngredients(_ recipe: Recipe) async -> Recipe {
        let shown = recipe.ingredients.map(\.items), lines = shown.flatMap { $0 }
        func usable(_ english: [String]?) -> [String]? {
            guard let english, english.count == lines.count, !Recipe.isMostlyNonLatin(english) else { return nil }
            return english
        }
        let original = libraryLanguage[recipe.id]?.original
        var english = usable(original.map { ($0.englishIngredients ?? $0.ingredients).flatMap(\.items) })
        if english == nil { english = usable(try? await apiClient.translateTexts(lines, target: AppLanguage.english.rawValue)) }
        if english == nil { english = usable(await OnDeviceTranslator.translate(lines, to: .english)) }
        guard var rest = english?[...] else { return recipe }
        var out = recipe
        out.englishIngredients = recipe.ingredients.map { group in
            var copy = group
            copy.items = Array(rest.prefix(group.items.count))
            rest = rest.dropFirst(group.items.count)
            return copy
        }
        // Only onto the recipe as it was read; an edit made meanwhile wins.
        if let i = recipes.firstIndex(where: { $0.id == recipe.id }), recipes[i].ingredients == recipe.ingredients {
            if var entry = libraryLanguage[recipe.id], RecipeText(recipes[i]) == entry.translated {
                entry.translated.englishIngredients = out.englishIngredients
                libraryLanguage[recipe.id] = entry
            }
            recipes[i].englishIngredients = out.englishIngredients
        }
        if selectedRecipe?.id == recipe.id, selectedRecipe?.ingredients == recipe.ingredients {
            selectedRecipe?.englishIngredients = out.englishIngredients
        }
        return out
    }

    private func computeNutrition(for recipe: Recipe) {
        let estimated = recipe.nutrition?.estimated == true
        guard recipe.nutrition == nil || estimated else { return }
        let signature = NutritionEstimator.cacheSignature(for: recipe)
        let attemptKey = "\(recipe.id):\(signature)"
        guard !nutritionAttempted.contains(attemptKey) else { return }
        if let cached = nutritionCache[recipe.id] {
            if cached.signature == signature {
                nutritionAttempted.insert(attemptKey)
                if selectedRecipe?.id == recipe.id {
                    selectedRecipe?.nutrition = Self.preferredNutrition(stored: recipe.nutrition, computed: cached.nutrition)
                }
                return
            }
            nutritionCache.removeValue(forKey: recipe.id)
            persist(nutritionCache, "nutrition_cache.json")
        }
        nutritionAttempted.insert(attemptKey)
        let accountId = currentUser?.id
        Task.detached { [weak self] in
            let computed = NutritionEstimator.estimate(for: recipe)   // offline USDA-backed
            guard let self else { return }
            await self.storeNutritionEstimate(computed, for: recipe, signature: signature, accountId: accountId)
        }
    }

    private func storeNutritionEstimate(
        _ computed: RecipeNutrition,
        for recipe: Recipe,
        signature: String,
        accountId: String?
    ) {
        guard currentUser?.id == accountId,
              nutritionCache[recipe.id]?.signature != signature else { return }
        nutritionCache[recipe.id] = CachedRecipeNutrition(signature: signature, nutrition: computed, cachedAt: Date())
        if nutritionCache.count > nutritionCacheLimit {
            let oldestIds = nutritionCache
                .sorted { $0.value.cachedAt < $1.value.cachedAt }
                .prefix(nutritionCache.count - nutritionCacheLimit)
                .map(\.key)
            for id in oldestIds { nutritionCache.removeValue(forKey: id) }
        }
        persist(nutritionCache, "nutrition_cache.json")

        let keep = computed.calories > 0
        guard let selected = selectedRecipe,
              selected.id == recipe.id,
              NutritionEstimator.cacheSignature(for: selected) == signature,
              selected.nutrition == nil || (selected.nutrition?.estimated == true && keep) else { return }
        selectedRecipe?.nutrition = computed
    }

    /// Open a recipe by id — the target of a `cravecircle://recipe/<id>` deep link (Copy link / Share).
    /// Uses the local copy if present; otherwise pulls it from the cloud (RLS applies, so a
    /// followers-only recipe the viewer can't see simply won't open).
    func openRecipe(id: String) {
        if let local = recipes.first(where: { $0.id == id }) { selectRecipe(local); return }
        Task {
            // A recipe shared by link isn't in any feed: the link itself opens it.
            var found = await supabase.fetchRecipe(id: id)
            if found == nil { found = await supabase.recipeByLink(id: id) }
            guard let remote = found else {
                errorMessage = "This recipe isn't available any more. Ask whoever sent it to share it again."
                return
            }
            if !recipes.contains(where: { $0.id == id }) { recipes.insert(remote, at: 0) }
            selectRecipe(remote)
        }
    }

    /// Set by a pushed screen (e.g. Library, once it's cycled past its own last filter tab) to ask
    /// the root tab bar to switch main tabs. MainTabView observes this and clears it after acting.
    var pendingTabSwitch: AppTab?
    /// Screens with their own bottom bar (Meal Plan) hide the floating + while they're up.
    var hidesImportFAB = false
    /// Order of "Fresh in your Circle". New on every launch and every return from the
    /// background; fixed within a visit so cards don't jump while the user scrolls.
    private(set) var freshFeedSeed = UInt64.random(in: 1...UInt64.max)
    func reshuffleFreshFeed() { freshFeedSeed = UInt64.random(in: 1...UInt64.max) }

    /// Set by the "Search" Home-screen quick action: switch to Home AND focus the search field so the
    /// user lands straight on the keyboard-ready search box. HomeScreen observes and clears it.
    var pendingSearchFocus = false
    /// Set by Home's "Search all CraveCircle recipes": Discover opens with these words already
    /// searched (owner call 2026-12-26). HomeScreen (Discover) reads and clears it.
    var pendingDiscoverQuery: String?

    func requestTabSwitch(_ tab: AppTab) {
        pendingTabSwitch = tab
    }


    func dismissRecipeDetail() {
        selectedRecipe = nil
        recipeSwipeContext = nil
    }

    /// Save edits to a recipe the user owns (updates the list + open detail).
    func updateRecipe(_ updated: Recipe) {
        // Upsert: edits update in place; a brand-new recipe (e.g. Studio "New") is inserted.
        if let i = recipes.firstIndex(where: { $0.id == updated.id }) { recipes[i] = updated }
        else { recipes.insert(updated, at: 0) }
        if selectedRecipe?.id == updated.id { selectedRecipe = updated }
        // An imported recipe is deliberately private, including after a local edit. Its source
        // provenance blocks Studio/public sync; only original Studio recipes enter the queue.
        guard !updated.staysOnThisPhone else {
            unsyncedRecipeIds.remove(updated.id)
            return
        }
        markRecipeDirty(updated.id)
        Task { await syncRecipes() }
    }

    // MARK: - Recipe cloud sync (offline-first)
    // Client-side "sync_status": ids of the user's own recipes changed locally but not yet pushed.
    // Persisted so an edit made offline still syncs after a restart. (Pattern from the DB study.)
    private(set) var unsyncedRecipeIds: Set<String> = [] { didSet { persist(Array(unsyncedRecipeIds), "unsynced_recipes.json") } }

    func markRecipeDirty(_ id: String) { unsyncedRecipeIds.insert(id) }

    /// One-shot guard so the thumbnail backfill scan runs once per launch, not on every sync.
    private var didThumbnailBackfill = false

    /// Two-way sync with Supabase. PULL is additive — it brings in newly published recipes
    /// (creator/developer content) so the library shows updates, without clobbering local unsynced
    /// edits or removing local-only recipes. PUSH sends the user's own dirty recipes up (needs auth).
    func syncRecipes() async {
        // PULL — merge remote recipes in (add new, refresh existing that aren't locally dirty).
        if let remote = await supabase.fetchRecipes() {
            let localDeleted = deletedRecipeIds
            let remoteIds = Set(remote.map(\.id))
            let sampleIds = Set(Recipe.placeholderRecipes.map(\.id))
            // Prune deleted remote recipes while strictly protecting user personal library recipes
            var merged = recipes.filter { isUserLibraryRecipe($0) || remoteIds.contains($0.id) || sampleIds.contains($0.id) }
            var changed = (merged.count != recipes.count)
            var added = 0
            for r in remote where !unsyncedRecipeIds.contains(r.id) && !localDeleted.contains(r.id) {
                if let i = merged.firstIndex(where: { $0.id == r.id }) {
                    if isUserLibraryRecipe(merged[i]) {
                        continue
                    }
                    if merged[i] != r { merged[i] = r; changed = true }
                } else {
                    merged.append(r); added += 1; changed = true
                }
            }
            if changed {
                recipes = merged
                await fetchSuggestedFeed(force: true)
            }          // single assignment → one persist
            if added > 0 { hasMoreRecipes = true }   // new content available to scroll
        }
        // Imports edited on this phone, taken before the publish step below drops their markers.
        let editedImports = unsyncedRecipeIds.filter { id in
            recipes.first(where: { $0.id == id })?.staysOnThisPhone == true
        }
        // PUSH — send only a creator's or admin's original Studio work. Imported material is
        // library-only by policy, regardless of who imported it.
        if canPublish, supabase.hasSession, let uid = currentUser?.id {
            // Clear stale dirty markers from older builds that queued an import before the
            // private-library policy was enforced. Nothing is uploaded for these records.
            let privateImportIDs = unsyncedRecipeIds.filter { id in
                recipes.first(where: { $0.id == id })?.staysOnThisPhone == true
            }
            unsyncedRecipeIds.subtract(privateImportIDs)
            // Backfill (once per session): recipes published before Storage upload still carry a
            // device-local cover in the cloud (unreachable to others → placeholder). Re-flag my own
            // local-cover recipes whose image file still exists so the upload path fixes them.
            if !didThumbnailBackfill {
                didThumbnailBackfill = true
                for r in recipes where r.ownerId == uid && !unsyncedRecipeIds.contains(r.id) {
                    guard let t = r.thumbnailUrl, !t.isEmpty, !t.hasPrefix("http") else { continue }
                    let fileURL = t.hasPrefix("file://") ? URL(string: t) : LocalStore.url(t)
                    if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
                        unsyncedRecipeIds.insert(r.id)
                    }
                }
            }
            // Personal use / legal: NEVER push a social-imported recipe to the shared cloud — those
            // stay private on the importer's device. Only an admin's own original recipes sync up
            // (see publishDraft).
            var dirty = recipes.filter {
                unsyncedRecipeIds.contains($0.id) && $0.ownerId == uid && !$0.staysOnThisPhone
            }.map { LibraryLanguage.uploadCopy($0, entry: libraryLanguage[$0.id]) }
            if !dirty.isEmpty {
                // Make each cover shareable (device-local file -> public Storage URL) BEFORE it hits the
                // cloud, and mirror the rewritten URL locally so every surface uses the http cover.
                for i in dirty.indices {
                    if let publicURL = await uploadedThumbnailURL(for: dirty[i]) {
                        dirty[i].thumbnailUrl = publicURL
                        if let idx = recipes.firstIndex(where: { $0.id == dirty[i].id }) {
                            recipes[idx].thumbnailUrl = publicURL
                        }
                    }
                }
                // R3 + R4: classify the push result instead of swallowing failures.
                // .ok           → clear dirty, published recipe lands on the server
                // .unauthorized → token expired; refresh once and retry so we don't LOSE the write
                // .importPublishBlocked → server trigger refused an imported recipe. Keep it in
                //                 the private library; never create a Studio draft from it.
                // .failed       → keep dirty, we'll retry on the next sync. No data loss.
                let dirtyIds = dirty.map { $0.id }
                switch await supabase.upsertRecipes(dirty, ownerId: uid) {
                case .ok:
                    unsyncedRecipeIds.subtract(dirtyIds)
                case .unauthorized:
                    if await authClient.refreshSessionIfPossible(),
                       case .ok = await supabase.upsertRecipes(dirty, ownerId: uid) {
                        unsyncedRecipeIds.subtract(dirtyIds)
                    } else {
                        errorMessage = "Your session expired. Sign in again to publish this recipe."
                    }
                case .importPublishBlocked:
                    // This is a defence-in-depth path for old local data. Imported recipes belong
                    // in the library, not in Studio or the public catalog.
                    unsyncedRecipeIds.subtract(dirtyIds)
                    errorMessage = "Imported recipes stay private in your library. Create an original recipe in Studio to publish."
                case .failed(let msg):
                    #if DEBUG
                    print("recipe push failed, keeping dirty: \(msg)")
                    #endif
                }
            }
        }
        await syncPrivateImports(edited: editedImports)
        // Pull shares (Sent + Received) so the "Shared with you" inbox stays current.
        await syncShares()
    }

    /// Imported recipes on all of your own devices, privately (owner call 2026-12-26). Never
    /// public: they go up as visibility .private (only you) or stay .link if you shared them.
    ///  1. An import this account had on the server and no longer has was deleted on another
    ///     device: it goes here too.
    ///  2. Imports the server doesn't have yet, and imports edited here, go up (cover included).
    ///  3. The download in syncRecipes brings the other devices' imports here.
    private func syncPrivateImports(edited: Set<String>) async {
        guard !isGuest, hasRealSession, let uid = currentUser?.id, !uid.isEmpty,
              let onServer = await supabase.myRecipeIds() else { return }
        let key = AccountScope.defaultsKey(userId: uid, key: "private_imports_on_server")
        var known = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let mine = recipes.filter { $0.ownerId == uid && $0.staysOnThisPhone }

        let gone = PrivateImportSync.deletedElsewhere(local: mine.map(\.id), knownOnServer: known, onServer: onServer)
        if !gone.isEmpty {
            recipes.removeAll { gone.contains($0.id) }
            known.subtract(gone)
        }
        known.formUnion(Set(mine.map(\.id)).intersection(onServer))

        let send = PrivateImportSync.toUpload(local: mine.map(\.id), onServer: onServer, edited: edited)
        var batch: [Recipe] = []
        for id in send {
            guard let local = recipes.first(where: { $0.id == id }) else { continue }
            var copy = LibraryLanguage.uploadCopy(local, entry: libraryLanguage[id])
            copy.visibility = local.visibility == .link ? .link : .private
            if let url = await uploadedThumbnailURL(for: copy) {
                copy.thumbnailUrl = url
                if let i = recipes.firstIndex(where: { $0.id == id }) { recipes[i].thumbnailUrl = url }
            }
            batch.append(copy)
        }
        if !batch.isEmpty, case .ok = await supabase.upsertRecipes(batch, ownerId: uid) {
            known.formUnion(batch.map(\.id))
            unsyncedRecipeIds.subtract(batch.map(\.id))
        }
        UserDefaults.standard.set(Array(known), forKey: key)
    }

    /// Upload a device-local cover (not http/https) to public Storage and return the public URL,
    /// or nil if there's nothing to upload. The heavy work — disk read + JPEG downscale — runs OFF
    /// the main actor (`Task.detached`) so a multi-recipe sync never blocks/hangs the UI.
    private func uploadedThumbnailURL(for recipe: Recipe) async -> String? {
        guard let s = recipe.thumbnailUrl, !s.isEmpty,
              !s.hasPrefix("http://"), !s.hasPrefix("https://") else { return nil }
        let fileURL = s.hasPrefix("file://") ? URL(string: s) : LocalStore.url(s)
        guard let fileURL else { return nil }
        let recipeId = recipe.id
        let payload: Data? = await Task.detached(priority: .utility) {
            guard let raw = try? Data(contentsOf: fileURL) else { return nil }
            // Shrink to a feed-sized JPEG so covers load fast for everyone (full frames are ~1–2 MB).
            return ImageDownscale.jpeg(from: raw, maxPixel: 720, quality: 0.6) ?? raw
        }.value
        guard let payload else { return nil }
        return await supabase.uploadThumbnail(data: payload, path: "\(recipeId).jpg", contentType: "image/jpeg")
    }

    /// True only when this recipe was imported or created by the signed-in account.
    /// A social import is theirs because its owner id was stored at import time, not because it has a source URL.
    /// Bundled catalog recipes are never owned, even if an older build stamped this account's id on them.
    func isOwner(of recipe: Recipe) -> Bool {
        guard let id = currentUser?.id, !id.isEmpty else { return false }
        if Recipe.isSampleCatalog(recipe.id) { return false }
        return recipe.ownerId == id
    }

    /// "Delete from Library" is only for a recipe you imported yourself (a reel from Instagram,
    /// TikTok, YouTube or Facebook, a food-blog page, or another on-phone import). Published,
    /// community and CraveCircle recipes can't be deleted from the app, not even by an admin:
    /// you can only unsave or unlike them.
    func canDelete(_ recipe: Recipe) -> Bool {
        isOwner(of: recipe) && recipe.staysOnThisPhone
    }

    /// Admin OR creator can publish. Prior build hard-coded this to admin only, so friends who
     /// got approved as creators still saw Publish disabled — defer to the role's own capability.
    /// Studio and publishing: only an account the CraveCircle team approved (creator) or an admin.
    /// Never a guest, even while the other guest walls are off: the approval of a creator's
    /// social ID is the gate (owner call, 2026-12-19).
    var canPublish: Bool { !isGuest && currentUser?.canPublish == true }

    /// Pull the latest profile row (role, bio, links, onboarded_at). Called on foreground so a
    /// creator-request approval made while the app was backgrounded unlocks Studio / Publish on
    /// its own, no reinstall. Also drops the pending-request chip if the request landed.
    func refreshMyProfile() async {
        guard appState == .signedIn, !isGuest else { return }
        guard let fresh = await supabase.fetchMyProfile() else { return }
        await MainActor.run {
            let previousRole = currentUser?.role
            currentUser = fresh
            if fresh.canPublish { myCreatorRequestStatus = nil }
            // An approval seen here gets its "You're a creator!" note too (not only via Profile).
            notifyIfRoleBumped(from: previousRole, to: fresh.role)
        }
    }

    // MARK: - Community MVP Logic Stubs

    var sharedLog: [SharedRecipeRecord] = [] { didSet { persist(sharedLog, "shared_log.json") } }

    var communityFeed: [Recipe] {
        recipes.filter { isFollowing(creatorHandle: $0.ownerUsername ?? "") }
    }

    func canView(_ recipe: Recipe) -> Bool {
        if recipe.visibility == .everyone { return true }
        if isOwner(of: recipe) { return true }
        if let username = recipe.ownerUsername, isFollowing(creatorHandle: username) { return true }
        return false
    }

    /// Share a recipe with any CraveCircle user by their @username — no creator role required.
    /// Delivers to their cloud "Shared with you" inbox. Returns false if the username can't be found.
    func shareRecipeToUsername(recipeId: String, username: String) async -> Bool {
        // Imported recipes are private reference material. Do not upload, deep-link, or deliver
        // them to another account; the original source remains available through Watch instead.
        guard let recipe = recipes.first(where: { $0.id == recipeId }), !recipe.staysOnThisPhone else {
            return false
        }
        let handle = AppConfig.shareHandle(username)
        guard !handle.isEmpty, let toId = await supabase.resolveProfileId(username: handle) else { return false }
        if let uid = currentUser?.id, isOwner(of: recipe) {
            _ = await supabase.upsertRecipes([LibraryLanguage.uploadCopy(recipe, entry: libraryLanguage[recipe.id])], ownerId: uid)
        }
        let shareId = UUID().uuidString.lowercased()
        let ok = await supabase.recordShare(id: shareId, recipeId: recipeId, toUserId: toId, channel: "in-app",
                                            title: recipe.title, thumbnail: recipe.thumbnailUrl)
        if ok {
            let friendMatch = circleFriends.first {
                $0.username.replacingOccurrences(of: "@", with: "").caseInsensitiveCompare(handle) == .orderedSame
            }
            sharedLog = ActivityFeed.dedupedShares([SharedRecipeRecord(
                id: shareId, recipeId: recipeId,
                fromUserId: currentUser?.id ?? "me", toUserId: toId,
                createdAt: Date(), channel: "in-app",
                recipeTitle: recipe.title, recipeThumbnail: recipe.thumbnailUrl,
                fromName: currentUser?.fullName, fromUsername: currentUser?.username,
                toName: friendMatch?.name, toUsername: "@\(handle)")] + sharedLog)
        }
        return ok
    }

    /// Likes made close together share one row; unliking takes the dish back out (ActivityFeed, tested).
    private func bundleLikeNotification(for recipe: Recipe) {
        circleNotifications = ActivityFeed.liking(recipe.id, title: recipe.title, in: circleNotifications)
    }

    private func unbundleLikeNotification(recipeId: String) {
        let titles = Dictionary(recipes.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        circleNotifications = ActivityFeed.unliking(recipeId, in: circleNotifications) { titles[$0] }
    }

    func deleteNotification(_ id: UUID) {
        circleNotifications.removeAll { $0.id == id }
    }

    func clearNotifications() {
        circleNotifications = []
    }

    /// Opening the bell is proof the person has seen the activity — clear every unread flag so
    /// the little dot on the home-screen icon goes away. Called when the sheet is presented.
    func markAllNotificationsRead() {
        var changed = false
        for i in circleNotifications.indices where !circleNotifications[i].isRead {
            circleNotifications[i].isRead = true
            changed = true
        }
        if changed { persist(circleNotifications, "notifications.json") }
    }

    func markNotificationRead(_ id: UUID) {
        if let i = circleNotifications.firstIndex(where: { $0.id == id }), !circleNotifications[i].isRead {
            circleNotifications[i].isRead = true
        }
    }

    /// Pull shares involving me (RLS-scoped) into the log and notify for anything newly received,
    /// coalescing concurrent callers so multiple views appearing together never double-notify.
    func syncShares() async {
        if let running = shareSyncTask {
            await running.value
            return
        }
        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }
            await self._syncShares()
        }
        shareSyncTask = task
        await task.value
        shareSyncTask = nil
    }

    private func _syncShares() async {
        guard let remote = await supabase.fetchShares() else { return }
        let existingIds = Set(sharedLog.map { $0.id.lowercased() })
        let myId = currentUser?.id
        let newlyReceivedIds = Set(
            remote
                .filter { !existingIds.contains($0.id.lowercased()) && ($0.toUserId == myId || $0.toUserId == "me") }
                .map(\.id)
        )

        var merged = ActivityFeed.dedupedShares(sharedLog + remote)
        let idsToResolve = merged.flatMap { rec -> [String] in
            var ids: [String] = []
            if rec.fromUsername == nil { ids.append(rec.fromUserId) }
            if rec.toUsername == nil { ids.append(rec.toUserId) }
            return ids
        }
        let resolved = await supabase.profileNames(ids: idsToResolve)
        for i in merged.indices {
            if merged[i].fromUsername == nil, let info = resolved[merged[i].fromUserId] {
                merged[i].fromName = info.name
                merged[i].fromUsername = info.username
            }
            if merged[i].toUsername == nil, let info = resolved[merged[i].toUserId] {
                merged[i].toName = info.name
                merged[i].toUsername = info.username
            }
        }
        sharedLog = ActivityFeed.dedupedShares(merged)

        let titles = Dictionary(recipes.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        circleNotifications = ActivityFeed.reconcilingShareNotifications(
            shares: sharedLog,
            newlyReceivedIds: newlyReceivedIds,
            in: circleNotifications,
            recipientId: myId,
            titleForRecipe: { titles[$0] }
        )
    }

    /// Sender attribution for a recipe received via in-app share (used on RecipeDetailScreen).
    func sharedSender(for recipeId: String) -> String? {
        let myId = currentUser?.id
        return sharedLog.first(where: { rec in
            rec.recipeId == recipeId
                && (rec.toUserId == myId || rec.toUserId == "me")
                && rec.fromUserId != myId
                && rec.senderDisplay != nil
        })?.senderDisplay
    }

    func enrollInStudio() {
        guard var user = currentUser, user.role == .user else { return }
        user.role = .creator
        currentUser = user
    }

    // MARK: - Creator enrollment (request → admin approval)

    /// nil = never requested; else "pending" / "approved" / "rejected".
    private(set) var myCreatorRequestStatus: String?
    /// The admin approval queue.
    private(set) var pendingCreatorRequests: [CreatorRequest] = []
    /// Missing dishes enough people have searched for. Only filled for the admin account.
    private(set) var searchDemands: [SearchDemandAlert] = []

    var isAdmin: Bool { currentUser?.role == .admin }
    var isGuest: Bool { currentUser?.id.hasPrefix("guest_") == true || currentUser == nil }

    /// Shown once per device on first launch (guest and signed-in). After someone signs in and
    /// finishes it, their user id is also recorded so switching accounts doesn't re-trigger it.
    /// First-run on this install: no user yet AND the device-wide onboarding flag isn't set.
    /// RootView uses this to run the onboarding BEFORE the login screen.
    var showPreAuthOnboarding: Bool {
        appState == .signedOut && !deviceOnboarded
    }

    var needsOnboarding: Bool {
        guard appState == .signedIn else { return false }
        // Signed-in (non-guest): server flag wins (survives reinstalls / new devices), with
        // the local per-user record as an offline-safe fallback.
        if let user = currentUser, !isGuest {
            if user.onboardedAt != nil { return false }
            return !onboardedUserIds.contains(user.id)
        }
        // Guest / anonymous: fall back to the device-wide flag so the first-run flow still
        // runs once per install, but never a second time.
        return !deviceOnboarded
    }

    private var onboardedUserIds: Set<String> {
        Set(onboardedUserIdsRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }

    private var deletedRecipeIds: Set<String> {
        get { Set(deletedRecipeIdsRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }) }
        set { deletedRecipeIdsRaw = newValue.joined(separator: ",") }
    }

    func markOnboarded() {
        // Device-wide flag so the first-run flow never re-shows on this install (guest or not).
        deviceOnboarded = true
        // If no user is signed in (onboarding runs before login), park a flag that
        // finishAuthenticatedSession will consume to credit the first signed-in id.
        guard let id = currentUser?.id, !isGuest else {
            preAuthOnboardingDone = true
            return
        }
        var ids = onboardedUserIds
        ids.insert(id)
        onboardedUserIdsRaw = ids.sorted().joined(separator: ",")
        // Server-side flag — authoritative across devices and reinstalls.
        currentUser?.onboardedAt = Date()
        Task { _ = await supabase.markProfileOnboarded() }
    }
    var hasPendingCreatorRequest: Bool { myCreatorRequestStatus == "pending" }
    /// True when a real Supabase session exists (so the request flow can run); false under the
    /// DEBUG dev-bypass, where we fall back to instant enroll for local testing.
    var hasRealSession: Bool { supabase.hasSession }

    /// Submit a creator request with the user's social handle (verified by an admin before enrollment).
    func submitCreatorRequest(platform: String, handle: String, url: String?, note: String?) async -> Bool {
        let ok = await supabase.submitCreatorRequest(platform: platform, handle: handle, url: url, note: note)
        if ok { myCreatorRequestStatus = "pending" }
        return ok
    }

    /// Refresh whether the signed-in user has a pending/decided request (drives the Studio state).
    func loadMyCreatorRequestStatus() async {
        guard let reqs = await supabase.fetchMyCreatorRequests() else { return }
        let mine = reqs.filter { $0.userId == currentUser?.id }
        myCreatorRequestStatus = (mine.first { $0.status == "pending" } ?? mine.first)?.status
        // If approved, make sure our role reflects it.
        if mine.contains(where: { $0.status == "approved" }) { await refreshMyRole() }
    }

    /// Admin: load the pending queue.
    func loadPendingCreatorRequests() async {
        guard isAdmin, let reqs = await supabase.fetchPendingCreatorRequests() else { return }
        pendingCreatorRequests = reqs
    }

    /// Record one person's search for a dish we do not have. The server counts people and tells the admin at 10.
    func noteSearchMiss(_ query: String) async {
        guard SearchDemand.key(query) != nil else { return }
        await supabase.noteSearchMiss(query)
    }

    /// Admin bell + list. One ping per dish, even if more people search it later.
    func loadSearchDemands() async {
        guard isAdmin, let rows = await supabase.fetchSearchDemands() else { return }
        searchDemands = rows
        for row in rows where !circleNotifications.contains(where: { $0.message.localizedCaseInsensitiveContains(row.queryKey) }) {
            circleNotifications.insert(
                CircleNotificationItem(
                    title: "Recipe people are asking for",
                    message: row.message,
                    timeAgo: "Just now",
                    symbol: "magnifyingglass",
                    isRead: false,
                    createdAt: Date()
                ),
                at: 0
            )
        }
    }

    /// Admin: approve/reject a request; approval promotes the requester to creator server-side.
    // MARK: - Meal Plan

    /// Add a planned cook. Optimistic locally; mirrors to Supabase if signed in. Also schedules
    /// a local notification 30 minutes before `when` so the kitchen reminder actually fires.
    func planMeal(recipeId: String, when: Date, slot: MealSlot, servings: Int? = nil) async -> PlannedMeal? {
        guard requireRealSessionOrPrompt(reason: .save) else { return nil }
        var meal = PlannedMeal(recipeId: recipeId, when: when, slot: slot, servings: servings)
        // Schedule the local notification BEFORE recording so we can stash its identifier.
        let title = recipes.first(where: { $0.id == recipeId })?.title ?? "a recipe"
        meal.reminderIdentifier = await scheduleCookReminder(for: meal, title: title)
        await MainActor.run {
            plannedMeals.append(meal)
            plannedMeals.sort { $0.when < $1.when }
        }
        _ = await supabase.insertPlannedMeal(meal)
        return meal
    }

    /// Remove a planned cook. Cancels the local reminder too.
    func unplanMeal(id: UUID) async {
        guard let idx = plannedMeals.firstIndex(where: { $0.id == id }) else { return }
        let meal = plannedMeals[idx]
        if let rid = meal.reminderIdentifier {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [rid])
        }
        plannedMeals.remove(at: idx)
        _ = await supabase.deletePlannedMeal(id: meal.id)
    }

    func plannedMeals(for recipeId: String) -> [PlannedMeal] {
        plannedMeals.filter { $0.recipeId == recipeId }
    }

    /// Pull planned meals from Supabase and reconcile with local. Server wins for ids the
    /// server has; local-only rows stay (same union pattern as likes/saves).
    func hydrateMealPlanFromServer() async {
        guard hasRealSession else { return }
        guard let remote = await supabase.fetchMyMealPlan() else { return }
        var byId = Dictionary(uniqueKeysWithValues: plannedMeals.map { ($0.id, $0) })
        for var row in remote {
            row.servings = byId[row.id]?.servings   // servings live on this phone only
            byId[row.id] = row
        }
        let merged = Array(byId.values).sorted { $0.when < $1.when }
        await MainActor.run { plannedMeals = merged }
    }

    /// Schedule a UNNotificationRequest 30 min before `when`. If the user hasn't granted alerts
    /// yet, we ask once; if they decline we silently skip (plan still saves). Returns the
    /// request identifier so the caller can cancel it later.
    private func scheduleCookReminder(for meal: PlannedMeal, title recipeTitle: String) async -> String? {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        let fresh = await center.notificationSettings()
        guard fresh.authorizationStatus == .authorized || fresh.authorizationStatus == .provisional else { return nil }

        let fireAt = meal.when.addingTimeInterval(-30 * 60)
        guard fireAt > Date() else { return nil }   // already too late; don't schedule in the past

        let content = UNMutableNotificationContent()
        content.title = "Time to cook: \(recipeTitle)"
        content.body  = "Your \(meal.slot.displayName.lowercased()) is in 30 minutes."
        content.sound = .default
        content.userInfo = ["recipeId": meal.recipeId]

        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireAt)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let identifier = "cook-\(meal.id.uuidString)"
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        do { try await center.add(request); return identifier } catch { return nil }
    }

    // MARK: - Self-service data controls (users deleting their own data without closing their account)

    /// Erase every like this user has made, server + device. Guarded on real session so a guest
    /// can't accidentally invoke it (there's nothing on the server to erase anyway).
    func deleteAllMyLikes() async -> Bool {
        guard await supabase.deleteAllMine(from: "recipe_likes") else { return false }
        await MainActor.run { likedRecipeIds = [] }
        storeRecipeIdSet([], key: "liked_recipe_ids")
        return true
    }

    /// Erase every save. Same shape as likes.
    func deleteAllMySaves() async -> Bool {
        guard await supabase.deleteAllMine(from: "recipe_saves") else { return false }
        await MainActor.run { savedRecipeIds = [] }
        storeRecipeIdSet([], key: "saved_recipe_ids")
        return true
    }

    /// Erase every comment the user has posted across the app. Local comment cache is cleared
    /// too; it'll re-hydrate from the server on next recipe open and show nothing authored by
    /// this user because the server just emptied them out.
    func deleteAllMyComments() async -> Bool {
        guard await supabase.deleteAllMine(from: "comments") else { return false }
        await MainActor.run {
            recipeComments = [:]
            pendingCommentIds = []
            deletingCommentIds = []
        }
        return true
    }

    /// Permanent, real account deletion. Required by App Store Guideline 5.1.1(v) — the old
    /// "wait 1s + sign out" would have been a rejection. Wipes the server (delete_me RPC),
    /// then clears every local scope on this device so no cached state survives.
    func deleteAccountEverywhere() async -> Bool {
        guard await supabase.deleteMyAccount() else { return false }
        // Clear every per-user file + defaults on this device for the account that just died.
        if let id = currentUser?.id { eraseAllLocalState(forUserId: id) }
        return true
    }

    private func eraseAllLocalState(forUserId id: String) {
        let defaults = UserDefaults.standard
        for key in AccountScope.personalDefaultsKeys {
            defaults.removeObject(forKey: AccountScope.defaultsKey(userId: id, key: key))
        }
        defaults.removeObject(forKey: AccountScope.defaultsKey(userId: id, key: "deleted_recipe_ids"))
        for file in AccountScope.personalFiles {
            LocalStore.remove(AccountScope.fileName(userId: id, file: file))
        }
    }

    func decideCreatorRequest(_ request: CreatorRequest, approve: Bool) async {
        if await supabase.decideCreatorRequest(id: request.id, approve: approve) {
            pendingCreatorRequests.removeAll { $0.id == request.id }
        }
    }

    /// Re-fetch the signed-in user's Supabase profile (e.g. after an approval flips role →
    /// creator). If the role actually went up (user → creator, or creator → admin) we also push
    /// a congratulatory notification into the bell so the user has an in-app signal that their
    /// request got approved. A true APNS push would need a server-side send; this covers the
    /// in-app half, which is what the user sees when they next open the app.
    func refreshMyRole() async {
        let previousRole = currentUser?.role
        guard let profile = await supabase.fetchMyProfile() else { return }
        currentUser = profile
        notifyIfRoleBumped(from: previousRole, to: profile.role)
    }

    /// Fire a one-time "You're a creator!" bell notification the first time we observe the
    /// elevated role. Idempotent via a per-user `@AppStorage` flag so a re-fetch doesn't ding
    /// the user over and over.
    private func notifyIfRoleBumped(from previous: AccountRole?, to current: AccountRole) {
        // Only celebrate .user → .creator for now; admin elevation is silent (founder-only).
        guard previous == .user, current == .creator else { return }
        let defaults = UserDefaults.standard
        let key = AccountScope.defaultsKey(userId: currentUser?.id ?? "", key: "creator_welcome_shown")
        if defaults.bool(forKey: key) { return }
        defaults.set(true, forKey: key)
        let notif = CircleNotificationItem(
            title: "You're a creator!",
            message: "Your creator request was approved. Open Studio from the + sheet to publish your first recipe.",
            timeAgo: "Just now",
            symbol: "sparkles",
            isRead: false,
            recipeId: nil,
            createdAt: Date()
        )
        circleNotifications.insert(notif, at: 0)
        Haptics.success()
    }

    func continueAsGuest() {
        if guestUserId.isEmpty {
            guestUserId = "guest_\(Int.random(in: 1000...9999))"
        }
        currentUser = UserProfile(id: guestUserId, username: "Guest", fullName: "Guest User", avatarUrl: nil, role: .user)
        hydrateLocal()
        appState = .signedIn
        Task {
            await refreshRecipes()
            await fetchSuggestedFeed(force: true)
        }
    }

    func deleteOwnedRecipe(id: String) {
        guard let recipe = recipes.first(where: { $0.id == id }), canDelete(recipe) else { return }
        recipes.removeAll { $0.id == id }
        savedRecipeIds.remove(id)
        likedRecipeIds.remove(id)
        studioDraftIds.remove(id)

        var deletedSet = deletedRecipeIds
        deletedSet.insert(id)
        deletedRecipeIds = deletedSet

        if selectedRecipe?.id == id { selectedRecipe = nil }

        let ownerId = currentUser?.id ?? "me"
        Task {
            // Tell the real Supabase backend to delete it
            _ = await supabase.deleteRecipe(id: id, ownerId: ownerId)
            // Also notify the local python server if we're in dev mode
            try? await apiClient.deleteRecipe(id: id)
        }
    }

    // MARK: - Owner-aware recipe collections (single source of truth for "your" recipes)
    /// Recipes the signed-in user created or imported.
    var ownedRecipes: [Recipe] { recipes.filter { isOwner(of: $0) } }
    /// Recipes this account wrote. Imports stay in All.
    var createdRecipes: [Recipe] { ownedRecipes.filter { $0.wasWrittenHere(by: currentUser?.username) } }
    /// Recipes this account brought in from a reel, a web page or a photo (owned, not written here).
    var importedRecipes: [Recipe] { ownedRecipes.filter { !$0.wasWrittenHere(by: currentUser?.username) } }
    /// Studio only ever lists recipes this account WROTE. Imports from a reel or a web page are
    /// someone else's content — they stay in the library and never appear as drafts or "published".
    var myDrafts: [Recipe] { createdRecipes.filter { isDraft(recipeId: $0.id) } }
    var myPublished: [Recipe] { createdRecipes.filter { !isDraft(recipeId: $0.id) } }

    /// Your Library = recipes you created/imported (owner) or explicitly saved. NOT `canDelete`,
    /// which is a moderation check that's true for any imported/published recipe (so it leaked
    /// other creators' published recipes into your library — they belong only in Discover/Circle).
    /// Everything that's yours to cook: written or imported here, saved, or liked (owner call
    /// 2026-12-25: "All" shows every recipe the other sections show).
    var myLibraryRecipes: [Recipe] {
        recipes.filter { isOwner(of: $0) || isSaved(recipeId: $0.id) || isLiked(recipeId: $0.id) }
    }


    // Shared with the Share Extension (same literal strings live in ShareViewController).
    /// From Info.plist (CRAVE_APP_GROUP in Config/Signing.xcconfig = "group." + this build's bundle
    /// id), so the app and its Share extension always agree and no teammate's id is in the code.
    static let appGroupID = (Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String)
        .flatMap { $0.hasPrefix("group.") && !$0.contains("$(") ? $0 : nil } ?? "group.com.srmist.CraveCircle"
    static let pendingImportKey = "pending_import_url"
    /// R5: URL a guest tried to share while the sign-in wall was up. Lives in standard
    /// UserDefaults (not the App Group) because it's a per-install value, not shared with the
    /// Share Extension process. finishAuthenticatedSession reads + consumes it after sign-in.
    static let deferredImportKey = "deferred_guest_import_url"

    /// Import a link shared into the app from the system Share sheet.
    /// `passedURL` is the link carried in the `cravecircle://import?url=…` deep link (the primary
    /// path, works with no App Group). When nil, falls back to the App-Group hand-off (paid team).
    /// No-op when there's nothing pending or an import is already running.
    func importFromSharedURL(_ passedURL: String? = nil) async {
        // A share from outside the app is a write — gate it the same way the + button is gated,
        // but with the share-specific copy that reads less punitive ("we'd love you to keep it").
        // R5: if the user is a guest when the share arrives, stash the URL to UserDefaults so
        // signing in or signing up (whenever that happens — minutes or days later) can pick it
        // up. Otherwise the reel they wanted is lost the moment they tap "Not now".
        if await MainActor.run(body: { isGuest && Self.guestRestrictionsEnabled }) {
            // This runs with no URL on every launch/foreground, so only raise the wall when a
            // link was really shared (deep link, or the Share Extension's App Group hand-off).
            var shared = passedURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if shared.isEmpty, let defaults = UserDefaults(suiteName: Self.appGroupID),
               let stored = defaults.string(forKey: Self.pendingImportKey)?
                   .trimmingCharacters(in: .whitespacesAndNewlines), !stored.isEmpty {
                shared = stored
                defaults.removeObject(forKey: Self.pendingImportKey)
            }
            guard !shared.isEmpty else { return }
            UserDefaults.standard.set(shared, forKey: Self.deferredImportKey)
            _ = await MainActor.run(body: { requireRealSessionOrPrompt(reason: .share) })
            return
        }
        guard await MainActor.run(body: { requireRealSessionOrPrompt(reason: .share) }) else { return }
        var urlString = passedURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        // Did the guest previously stash a URL (R5)? Consume it now that we're signed in.
        if (urlString?.isEmpty ?? true),
           let deferred = UserDefaults.standard.string(forKey: Self.deferredImportKey),
           !deferred.isEmpty {
            urlString = deferred
            UserDefaults.standard.removeObject(forKey: Self.deferredImportKey)
        }

        if urlString?.isEmpty ?? true,
           let defaults = UserDefaults(suiteName: Self.appGroupID),
           let stored = defaults.string(forKey: Self.pendingImportKey) {
            urlString = stored.trimmingCharacters(in: .whitespacesAndNewlines)
            defaults.removeObject(forKey: Self.pendingImportKey)   // consume once
        }

        guard let urlString, !urlString.isEmpty else { return }
        // Busy? Queue it instead of dropping. The pump will auto-start it when the current
        // import finishes, fails (after a 15s grace) or is cancelled.
        if importState.isBusy {
            await MainActor.run { enqueueImport(urlString) }
            return
        }
        await startImport(from: urlString)
    }

    /// Append a URL to the import queue if it isn't already there (either currently importing
    /// or already queued). Dedupes so a double-tap doesn't book the same reel twice.
    func enqueueImport(_ url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if importQueue.contains(trimmed) { return }
        // Same post under a different link shape (?hl=en, /p/ vs /reel/) is still the same import.
        if let key = ReelURL.canonicalKey(trimmed),
           importQueue.contains(where: { ReelURL.canonicalKey($0) == key }) { return }
        importQueue.append(trimmed)
    }

    /// User-facing: how many imports are stacked up behind the one that's running.
    var pendingImportCount: Int { importQueue.count }

    /// On launch/foreground, resume a share's server job if the extension left one in the App Group
    /// (paid-team builds). No-op on free teams (no App Group) — there the deep link or refresh covers it.
    func checkPendingSharedImport() {
        guard !importState.isBusy, let d = UserDefaults(suiteName: Self.appGroupID) else { return }
        if let job = d.string(forKey: "pending_import_job"), !job.isEmpty {
            d.removeObject(forKey: "pending_import_job")
            resumeSharedImport(jobId: job)
            return
        }
        consumePendingSharedPhoto(defaults: d)
    }

    /// A share that was a photo (recipe written on the picture) rather than a reel link.
    /// Caption and, when the post has one, the audio are folded into the same recipe.
    private func consumePendingSharedPhoto(defaults: UserDefaults) {
        guard let name = defaults.string(forKey: "pending_import_image"), !name.isEmpty,
              let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID)
        else { return }
        let file = folder.appendingPathComponent(name)
        guard let image = UIImage(contentsOfFile: file.path) else {
            defaults.removeObject(forKey: "pending_import_image")
            return
        }
        let caption = defaults.string(forKey: "pending_import_caption")
        let page = defaults.string(forKey: "pending_import_page_url")
        defaults.removeObject(forKey: "pending_import_image")
        defaults.removeObject(forKey: "pending_import_caption")
        defaults.removeObject(forKey: "pending_import_page_url")
        try? FileManager.default.removeItem(at: file)
        Task { await importSharedPicture(image, caption: caption, pageURL: page) }
    }

    private func importSharedPicture(_ image: UIImage, caption: String?, pageURL: String?) async {
        let ocr = await PhotoTextOCR.recognize(image)
        if Task.isCancelled { return }
        if let pageURL, !pageURL.isEmpty {
            await startImport(from: pageURL, extraOnScreen: ocr, extraCaption: caption)
            if case .failed = importState {
                await importFromPhoto(image, caption: caption, recognized: ocr)
            }
            return
        }
        await importFromPhoto(image, caption: caption, recognized: ocr)
    }

    /// Resume watching a server-side import. Legacy: the Share Extension no longer submits
    /// server jobs (on-device import is canonical since 2026-12-20) — this only drains a
    /// job id stashed by an older build. Shows the live progress UI and, on completion,
    /// fetches the recipe, marks it as the user's, and files it in the library — same as an in-app
    /// import, but the heavy work ran on the server so it worked even while the app was closed.
    func resumeSharedImport(jobId: String) {
        guard !importState.isBusy else { return }   // don't stomp an import already in progress
        importState = .polling(jobId: jobId, status: .transcribing)
        beginPolling(jobId: jobId)
    }

    /// Public entry — runs the whole import inside the cancellable `importTask` so the Cancel button
    /// actually terminates it: it cancels the in-flight server/download requests AND stops the
    /// on-device transcription/OCR/extraction, and no late state write can revive the banner.
    func startImport(from instagramURL: String, extraOnScreen: String? = nil, extraCaption: String? = nil) async {
        let performanceStart = PerformanceDiagnostics.start()
        defer { PerformanceDiagnostics.record("Link recipe import", since: performanceStart) }
        // Guests browse everything, but importing is a write — route them to sign-in instead.
        guard await MainActor.run(body: { requireRealSessionOrPrompt(reason: .importRecipe) }) else { return }
        // Already in the library? Re-importing the same reel used to create a second
        // copy. When idle, open the existing recipe instead of downloading it again.
        // (When busy, the queue path below handles it — the pump re-enters here when
        // the current import finishes, by which time the first copy is in `recipes`.)
        let isIdle = await MainActor.run { !importState.isBusy }
        if isIdle, let key = ReelURL.canonicalKey(instagramURL),
           let existing = await MainActor.run(body: {
               recipes.first(where: { ReelURL.canonicalKey($0.sourceUrl ?? "") == key })
           }) {
            await MainActor.run {
                selectRecipe(existing)
                importState = .done(recipeId: existing.id)
            }
            return
        }
        // Busy with another import? Queue plain-URL calls (no caption/OCR extras) and bail.
        // The pump will auto-start the queued URL when the current one finishes/fails/cancels.
        let plainURLCall = (extraOnScreen == nil) && (extraCaption == nil)
        if plainURLCall, await MainActor.run(body: { importState.isBusy }) {
            await MainActor.run { enqueueImport(instagramURL) }
            return
        }
        // Already in the Library (same reel, whatever tracking the share added): open that one
        // instead of making a copy. A copy that came out empty may be imported again.
        if plainURLCall, let key = Recipe.importKey(instagramURL),
           let existing = myLibraryRecipes.first(where: {
               Recipe.importKey($0.sourceUrl) == key && $0.ingredients.contains { !$0.items.isEmpty }
           }) {
            lastImportWasDuplicate = true
            importState = .done(recipeId: existing.id)
            return
        }
        lastImportWasDuplicate = false
        lastImportSavedForLater = false
        // This reel is importing now: drop its other copies (saved for later, queued twice).
        offlineImports = ImportQueueRules.without(instagramURL, in: offlineImports)
        importQueue = ImportQueueRules.without(instagramURL, in: importQueue)
        importTask?.cancel()
        importState = .submitting
        let task = Task { [weak self] in
            guard let self else { return }
            await self._startImport(from: instagramURL, extraOnScreen: extraOnScreen, extraCaption: extraCaption)
        }
        importTask = task
        await task.value
    }

    private func _startImport(from instagramURL: String, extraOnScreen: String? = nil, extraCaption: String? = nil) async {
        do {
            // Audio only, so listening starts without a 720p file. One frame is downloaded after.
            importState = .polling(jobId: "link", status: .downloading)
            let (localAudio, reel) = try await downloadServerMedia(from: instagramURL, audioOnly: true)
            if Task.isCancelled { try? FileManager.default.removeItem(at: localAudio); return }

            let resolvedThumb = Self.absoluteMediaURL(reel.thumbnail, apiBase: await apiClient.currentBaseURL())
            // The Library's glowing importing card shows the reel's own tagline and cover from now on.
            ImportPreview.shared.show(caption: reel.caption, siteTitle: reel.title, cover: resolvedThumb)
            // Start the poster download now, while the CDN link is fresh, overlapping the listen.
            let coverTask = Task { await self.fetchCover(resolvedThumb) }
            let caption = [reel.caption, extraCaption].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
            await _importFromVideo(
                localAudio, caption: caption.isEmpty ? nil : caption, title: ReelCaption.dishName(reel.title), thumbnailUrl: resolvedThumb,
                reelLink: instagramURL, coverTask: coverTask, extraOnScreen: extraOnScreen)
            try? FileManager.default.removeItem(at: localAudio)
        } catch {
            if Task.isCancelled { return }   // a cancelled request throws — don't show "failed"
            print("❌ startImport error: \(error)")
            if Self.serverUnreachable(error) {
                // Not the link's fault: keep it and import it by itself once a server is back.
                if !offlineImports.contains(instagramURL) { offlineImports.append(instagramURL) }
                lastImportSavedForLater = true
                importState = .failed(message: "Can't reach CraveCircle right now. This reel will import on its own as soon as it's back.")
                scheduleOfflineImportRetry()
                return
            }
            importState = .failed(message: friendlyImportError(error))
        }
    }

    /// No CraveCircle server answered (as opposed to a link that can't be imported).
    nonisolated static func serverUnreachable(_ error: Error) -> Bool { APIClient.serverUnreachable(error) }

    /// Keeps trying while links wait: 30 s, 1, 2, 4, then every 5 min; also on returning to the app.
    func scheduleOfflineImportRetry() {
        guard offlineRetryTask == nil, !offlineImports.isEmpty else { return }
        offlineRetryTask = Task { [weak self] in
            var delay = 30
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 300)
                guard let self, !Task.isCancelled else { return }
                await self.retryOfflineImports()
                if self.offlineImports.isEmpty { break }
            }
            self?.offlineRetryTask = nil
        }
    }

    /// When a server answers again, import every waiting link (one after another, like a queue).
    func retryOfflineImports() async {
        guard !offlineImports.isEmpty, await apiClient.serverReachable() else { return }
        let links = offlineImports
        offlineImports = []
        for link in links { enqueueImport(link) }
        if importState == .idle || importState.isFailed, let first = importQueue.first {
            importQueue.removeFirst()
            importState = .idle
            await startImport(from: first)
        }
    }

    /// Server file for a reel link. `audioOnly` is the listen step; video is the later picture step.
    private func downloadServerMedia(from instagramURL: String, audioOnly: Bool) async throws -> (file: URL, reel: APIClient.ReelDownloadResult) {
        let reel = try await apiClient.downloadReel(url: instagramURL, audioOnly: audioOnly)
        if Task.isCancelled { throw CancellationError() }
        guard let downloadUrl = Self.absoluteMediaURL(reel.downloadUrl, apiBase: await apiClient.currentBaseURL()).flatMap(URL.init(string:)) else {
            throw URLError(.badURL)
        }
        let (tempFileUrl, _) = try await AppNetwork.session.download(for: importServerRequest(downloadUrl))
        if Task.isCancelled {
            try? FileManager.default.removeItem(at: tempFileUrl)
            throw CancellationError()
        }
        let ext = downloadUrl.pathExtension.lowercased()
        let fileExt = ext.isEmpty ? (audioOnly ? "m4a" : "mp4") : ext
        let local = FileManager.default.temporaryDirectory.appendingPathComponent("\(reel.mediaId).\(fileExt)")
        if FileManager.default.fileExists(atPath: local.path) {
            try? FileManager.default.removeItem(at: local)
        }
        try FileManager.default.moveItem(at: tempFileUrl, to: local)
        return (local, reel)
    }

    /// Request for a file on our own import server, keyed when the host matches the
    /// configured API host. External URLs (Instagram CDN posters, food sites) never
    /// get the key.
    func importServerRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        if url.host?.lowercased() == config.apiBaseURL.host?.lowercased(),
           let key = config.importAPIKey, !key.isEmpty {
            request.setValue(key, forHTTPHeaderField: "X-Api-Key")
        }
        return request
    }

    private static func absoluteMediaURL(_ path: String?, apiBase: URL) -> String? {
        guard let path, !path.isEmpty else { return nil }
        if path.starts(with: "http") { return path }
        return apiBase.appending(path: path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).absoluteString
    }

    /// Reel poster, saved while the link still works. Nil when the CDN refuses or the body isn't an image.
    private func fetchCover(_ urlString: String?) async -> Data? {
        guard let urlString, let url = URL(string: urlString), url.scheme?.hasPrefix("http") == true else { return nil }
        var request = importServerRequest(url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await AppNetwork.session.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              ImagePipeline.isImage(data) else { return nil }
        return data
    }

    /// Turn raw network errors into something a cook understands — and always point at the on-device
    /// path (pick a video), which needs no server, as the fallback.
    private func friendlyImportError(_ error: Error) -> String {
        // The import server's own reason ({"detail": ...} on its 400s) is already
        // user-facing — e.g. "This post needs a sign-in to download…". Show it as-is
        // instead of replacing a specific explanation with a generic failure.
        if let apiError = error as? APIError, case .serverError(let message) = apiError,
           !message.hasPrefix("Server error") {
            return ImportErrorText.shown(message)
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet:
                return "You're offline. Reconnect, or import a video from your phone instead — that works without a connection."
            case .timedOut, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .dnsLookupFailed:
                return "Can't reach the recipe server right now. Try again, or import a video from your phone instead."
            default: break
            }
        }
        return "That import didn't work. Try another link, or import a video from your phone instead."
    }

    /// On-device import: video → transcribe (Neural Engine) → structure (Foundation Models) → recipe.
    /// No backend, no auth, no download. Drives the same import-progress UI.
    /// Translate a recipe's text into the user's chosen language via the server translator.
    /// Best-effort: returns the original if anything fails or it's already in the target language.
    /// Deliver a recipe in the person's recipe language (Profile > Recipe language), written in that
    /// language's own script: a Portuguese reel shared by someone who picked Hindi arrives in Hindi.
    /// For any language but English it also keeps the ingredients in English, because nutrition and
    /// shopping read English food names. Best-effort and time-boxed: if the server doesn't answer in
    /// time the recipe is kept as it came, rather than stalling the import.
    func translateToPreferredLanguage(_ recipe: Recipe) async -> Recipe {
        let target = AppLanguage.preferred
        guard let (out, onDevice) = await translate(recipe, to: target) else {
            // No answer in time: keep the recipe as it came (English copy kept for shopping).
            return Self.applyingTranslation(recipe, translated: nil, english: nil, target: target)
        }
        // Remember the text it came with, so a later language change starts from it. Done on the
        // phone (no server): no version, so the server redoes it with its food glossary later.
        libraryLanguage[recipe.id] = LibraryTranslation(language: target.rawValue, original: RecipeText(recipe),
                                                        translated: RecipeText(out),
                                                        version: onDevice ? nil : LibraryLanguage.translatorVersion)
        return out
    }

    /// `recipe` in `target`, from a CraveCircle server, else on the phone (Apple's translator, six
    /// languages). Nil when neither can. `onDevice`: the server should redo it later.
    func translate(_ recipe: Recipe, to target: AppLanguage, allowDevice: Bool = true) async -> (recipe: Recipe, onDevice: Bool)? {
        let strings = Self.translatableStrings(recipe)
        let ingredientLines = recipe.ingredients.flatMap(\.items)
        let needEnglish = target != .english && !ingredientLines.isEmpty && recipe.englishIngredients == nil
        let api = apiClient
        let (translated, english): ([String]?, [String]?) = await withTaskGroup(of: (Int, [String]?).self) { group in
            group.addTask { (0, try? await api.translateTexts(strings, target: target.rawValue)) }
            if needEnglish {
                group.addTask { (1, try? await api.translateTexts(ingredientLines, target: AppLanguage.english.rawValue)) }
            }
            // A full recipe is many strings, so allow time.
            group.addTask { try? await Task.sleep(for: .seconds(30)); return (-1, nil) }
            var results: [Int: [String]] = [:]
            let wanted = needEnglish ? 2 : 1
            var answered = 0
            while let (key, value) = await group.next() {
                if key == -1 { break }
                if let value { results[key] = value }
                answered += 1
                // Done when every call has answered, success or not: a server that is down fails
                // at once instead of waiting out the 30 s limit.
                if answered == wanted { break }
            }
            group.cancelAll()
            return (results[0], results[1])
        }
        if let translated, translated.count == strings.count {
            return (Self.applyingTranslation(recipe, translated: translated, english: english, target: target), false)
        }
        // No server answered: the phone can do six of the ten languages itself.
        guard allowDevice, let local = await OnDeviceTranslator.translate(strings, to: target), local.count == strings.count else {
            return nil
        }
        let localEnglish = needEnglish ? await OnDeviceTranslator.translate(ingredientLines, to: .english) : nil
        return (Self.applyingTranslation(recipe, translated: local, english: localEnglish, target: target), true)
    }

    /// Puts every Library recipe (imported, written here or saved) into the chosen recipe language,
    /// one at a time in the background. Starts from each recipe's original text; skips what is
    /// already done; a recipe edited meanwhile is left alone; offline means it tries again next
    /// launch. Only Library recipes change, and only on this phone.
    func ensureLibraryLanguage(retry: Int = 0) {
        libraryLanguageTask?.cancel()
        if retry == 0 {
            repairLibraryRecipes()
            correctImportedServings()
            // Allergy and diet warnings read English food names: fill in any that are missing.
            Task { [weak self] in
                for recipe in self?.myLibraryRecipes.filter(\.needsEnglishIngredients) ?? [] {
                    _ = await self?.withEnglishIngredients(recipe)
                }
            }
        }
        let target = AppLanguage.preferred
        libraryLanguageTask = Task { [weak self] in
            guard let self else { return }
            let pending = self.myLibraryRecipes.filter {
                !LibraryLanguage.isDone($0, entry: self.libraryLanguage[$0.id], language: target.rawValue)
            }
            // Recipes still in another language first; upgrades of ones already in it after.
            let upgrades = Set(pending.filter {
                LibraryLanguage.needsServerOnly($0, entry: self.libraryLanguage[$0.id], language: target.rawValue)
            }.map(\.id))
            let todo = pending.map(\.id).filter { !upgrades.contains($0) } + pending.map(\.id).filter { upgrades.contains($0) }
            guard !todo.isEmpty else {
                self.libraryLanguageProgress = nil
                self.libraryLanguageWaiting = 0
                return
            }
            self.libraryLanguageProgress = (0, todo.count)
            var waiting = 0
            var serverDown = false
            for (n, id) in todo.enumerated() {
                if Task.isCancelled { return }
                if upgrades.contains(id) {
                    // Already readable in this language: only a server can improve it. Skip quietly
                    // while no server answers; the next launch or language change tries again.
                    if !serverDown, !(await self.putInLanguage(recipeId: id, target: target, allowDevice: false)) {
                        serverDown = true
                    }
                    self.libraryLanguageProgress = (n + 1, todo.count)
                    continue
                }
                guard await self.putInLanguage(recipeId: id, target: target) else {
                    // The server didn't answer: it is down for the rest too. Stop and try again later.
                    waiting = todo.count - n
                    break
                }
                self.libraryLanguageProgress = (n + 1, todo.count)
            }
            if Task.isCancelled { return }
            self.libraryLanguageProgress = nil
            self.libraryLanguageWaiting = waiting
            guard waiting > 0 else { return }
            // Try again on its own while the app is open: 30 s, 1 min, 2 min, then every 5 min.
            let delay = [30, 60, 120, 300][min(retry, 3)]
            try? await Task.sleep(for: .seconds(delay))
            if Task.isCancelled { return }
            self.ensureLibraryLanguage(retry: retry + 1)
        }
    }

    /// Older imports left step bullets ("- Heat the pan") and empty ingredient lists. Fix the
    /// original text once; a translated recipe is then redone from the fixed original.
    private func repairLibraryRecipes() {
        for recipe in myLibraryRecipes {
            if var entry = libraryLanguage[recipe.id] {
                let fixed = LibraryLanguage.repaired(entry.original, on: recipe)
                guard fixed != entry.original else { continue }
                // Only while the recipe still shows our text; a person's own edit is left alone.
                guard RecipeText(recipe) == entry.original || RecipeText(recipe) == entry.translated else { continue }
                let showingOriginal = RecipeText(recipe) == entry.original
                entry.original = fixed
                entry.version = nil                       // redo the translation from the fixed text
                libraryLanguage[recipe.id] = entry
                if showingOriginal, let i = recipes.firstIndex(where: { $0.id == recipe.id }) {
                    recipes[i] = fixed.applied(to: recipes[i])
                }
            } else {
                let fixed = LibraryLanguage.repaired(RecipeText(recipe), on: recipe)
                if fixed != RecipeText(recipe), let i = recipes.firstIndex(where: { $0.id == recipe.id }) {
                    recipes[i] = fixed.applied(to: recipes[i])
                }
            }
        }
    }

    /// Old imports saved as "2 servings" whatever they made. Each recipe is looked at once, so a
    /// number the person sets later is never changed. Skips dishes on the grocery list, whose
    /// amounts were worked out from the old number.
    private func correctImportedServings() {
        guard let userId = currentUser?.id else { return }
        let key = AccountScope.defaultsKey(userId: userId, key: "servings_checked")
        let done = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let todo = myLibraryRecipes.filter { $0.staysOnThisPhone && !done.contains($0.id) && groceryServings(for: $0) == nil }
        guard !todo.isEmpty else { return }
        Task { [weak self] in
            let fixes = await Task.detached(priority: .utility) {
                todo.compactMap { r in RecipeFinish.correctedServings(r).map { (r.id, $0) } }
            }.value
            guard let self, self.currentUser?.id == userId else { return }
            for (id, servings) in fixes {
                guard let i = self.recipes.firstIndex(where: { $0.id == id }), self.recipes[i].servings == 2 else { continue }
                self.recipes[i].servings = servings
            }
            UserDefaults.standard.set(Array(done.union(todo.map(\.id))), forKey: key)
        }
    }

    /// False only when the server didn't answer (so the run should wait and retry).
    @discardableResult
    private func putInLanguage(recipeId id: String, target: AppLanguage, allowDevice: Bool = true) async -> Bool {
        guard let recipe = recipes.first(where: { $0.id == id }) else { return true }
        let entry = libraryLanguage[id]
        let base = LibraryLanguage.base(of: recipe, entry: entry)
        guard let (out, onDevice) = await translate(base.applied(to: recipe), to: target, allowDevice: allowDevice) else { return false }
        if Task.isCancelled { return true }
        // Apply only if nothing changed while it was translating (an edit wins).
        guard let i = recipes.firstIndex(where: { $0.id == id }), RecipeText(recipes[i]) == RecipeText(recipe) else { return true }
        libraryLanguage[id] = LibraryTranslation(language: target.rawValue, original: base, translated: RecipeText(out),
                                                 version: onDevice ? nil : LibraryLanguage.translatorVersion)
        recipes[i] = RecipeText(out).applied(to: recipes[i])
        if selectedRecipe?.id == id { selectedRecipe = recipes[i] }
        return true
    }

    /// Title, description, every ingredient line, every step: the order `applyingTranslation` reads back.
    nonisolated static func translatableStrings(_ recipe: Recipe) -> [String] {
        var strings: [String] = [recipe.title, recipe.description ?? ""]
        for g in recipe.ingredients { strings.append(contentsOf: g.items) }
        for d in recipe.directions { strings.append(d.text) }
        return strings
    }

    /// Put translated text back into the recipe. A reply of the wrong length is ignored (the recipe
    /// stays as it came). `english` is the ingredient lines in English, kept for nutrition/shopping.
    nonisolated static func applyingTranslation(_ recipe: Recipe, translated: [String]?, english: [String]?,
                                                target: AppLanguage) -> Recipe {
        var out = recipe
        let lines = recipe.ingredients.flatMap(\.items)
        if target != .english, out.englishIngredients == nil {
            // English copy before the lines change. Prefer the server's English; the lines as they
            // came are the fallback (already English for most imports).
            var english = (english?.count == lines.count) ? english! : lines
            out.englishIngredients = recipe.ingredients.map { g in
                var copy = g
                copy.items = g.items.map { _ in english.removeFirst() }
                return copy
            }
        }
        guard let translated, translated.count == translatableStrings(recipe).count else { return out }
        var i = 0
        func next() -> String { defer { i += 1 }; return translated[i] }
        let title = next()
        if !title.trimmingCharacters(in: .whitespaces).isEmpty { out.title = title }
        let desc = next()
        if !(recipe.description ?? "").isEmpty { out.description = desc }
        for gi in out.ingredients.indices {
            for ii in out.ingredients[gi].items.indices {
                let translatedItem = next()
                if IngredientListFormat.isDisplayableIngredient(translatedItem) {
                    out.ingredients[gi].items[ii] = translatedItem
                }
            }
        }
        for di in out.directions.indices {
            let step = RecipeExtractor.clean(next())   // the model's "- " bullet survives translation
            if !step.isEmpty { out.directions[di].text = step }
        }
        if target == .english { out.englishIngredients = nil }
        return RecipeFinish.clean(out)
    }

    /// Build a recipe from a photo of a written/printed recipe (Vision OCR → extractor). The photo
    /// becomes the cover (stored locally). It's the user's own content, so it syncs like any original.
    func importFromPhoto(_ image: UIImage, caption: String? = nil, recognized: String? = nil) async {
        await importFromPhotos([image], caption: caption, recognized: recognized)
    }

    /// Same import, with every selected photo kept. The first is the cover; the rest page on the
    /// recipe the same way a recipe written here does. Capped at 6, matching the editor.
    func importFromPhotos(_ images: [UIImage], caption: String? = nil, recognized: String? = nil) async {
        let performanceStart = PerformanceDiagnostics.start()
        defer { PerformanceDiagnostics.record("Photo recipe import", since: performanceStart) }
        guard await MainActor.run(body: { requireRealSessionOrPrompt(reason: .importRecipe) }) else { return }
        importTask?.cancel()
        importState = .submitting
        let task = Task { [weak self] in
            guard let self else { return }
            await self._importFromPhotos(images, caption: caption, recognized: recognized)
        }
        importTask = task
        await task.value
    }

    /// One photo keeps `thumb-<id>.jpg`. Extra photos are `thumb-<id>-0.jpg` … so the detail page can page them.
    nonisolated static func photoImportFilenames(recipeId: String, count: Int) -> [String] {
        let n = min(max(count, 0), 6)
        guard n > 0 else { return [] }
        if n == 1 { return ["thumb-\(recipeId).jpg"] }
        return (0..<n).map { "thumb-\(recipeId)-\($0).jpg" }
    }

    private func _importFromPhotos(_ images: [UIImage], caption: String? = nil, recognized: String? = nil) async {
        let shots = Array(images.prefix(6))
        guard !shots.isEmpty else {
            importState = .failed(message: "Couldn't read that photo.")
            return
        }
        let ocr: String
        if let recognized {
            ocr = recognized
        } else {
            var parts: [String] = []
            for image in shots {
                if Task.isCancelled { return }
                let text = await PhotoTextOCR.recognize(image)
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count > 10 { parts.append(trimmed) }
            }
            ocr = parts.joined(separator: "\n")
        }
        if Task.isCancelled { return }
        importState = .polling(jobId: "on-device", status: .extracting)
        let note = caption?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard ocr.trimmingCharacters(in: .whitespacesAndNewlines).count > 10 || note.count > 10 else {
            importState = .failed(message: "Couldn't read text from that photo. Try a clearer shot of the recipe.")
            return
        }
        var recipe = await RecipeExtractor.extract(
            transcript: "", caption: note.isEmpty ? nil : note, ownerId: currentUser?.id ?? "",
            sourceLanguage: nil, onScreenText: ocr, targetLanguage: .english
        )
        // Built in English first, so nutrition, allergies and shopping read real food names; the
        // person's language is put on top of it (translateToPreferredLanguage).
        if AppLanguage.preferred != .english, !recipe.needsEnglishIngredients { recipe.englishIngredients = recipe.ingredients }
        if Task.isCancelled { return }
        guard ReelCaption.isEnough(recipe) else {
            importState = .failed(message: "That photo didn't have enough to build a recipe — try a clearer shot of the ingredients and steps.")
            return
        }
        guard RecipeExtractor.looksLikeFood(recipe) else {
            importState = .failed(message: "Hmm, that doesn't look like a recipe. Try a photo of a dish's ingredients and steps.")
            return
        }
        recipe = await translateToPreferredLanguage(recipe)
        if Task.isCancelled { return }
        let names = Self.photoImportFilenames(recipeId: recipe.id, count: shots.count)
        let saved = await ImportPhotos.save(shots, as: names)
        if Task.isCancelled { return }
        recipe.thumbnailUrl = saved.first
        recipe.galleryUrls = saved.count > 1 ? saved : nil
        recipe.sourceUrl = "cravecircle://import/photo/\(recipe.id)"
        recipe.visibility = .followers
        recipes.insert(recipe, at: 0)
        importState = .done(recipeId: recipe.id)
        notifyImportDone(recipeId: recipe.id, recipeTitle: recipe.title)
    }

    /// A food page the person opened in the in-app browser. Parsed on the phone.
    /// Nothing is sent to our server. The photo downloads after the screen has closed.
    func saveWebRecipe(_ recipe: Recipe) {
        // The same page again: open the copy they have. No second one, no free import used up.
        if let have = savedWebRecipe(recipe) { return openSoon(have.id) }
        var saved = recipe
        saved.visibility = .followers
        saved.ownerId = currentUser?.id ?? saved.ownerId
        if isGuest || !hasRealSession { GuestImportAllowance.recordImport() }
        let remote = saved.thumbnailUrl
        let referer = saved.sourceUrl
        recipes.insert(saved, at: 0)
        let id = saved.id
        // Food sites are in their own language; deliver the recipe in the person's, like reels.
        // Shown at once as it came, swapped for the translated text when the server answers.
        Task { [weak self] in
            guard let self else { return }
            let translated = await self.translateToPreferredLanguage(saved)
            await MainActor.run {
                guard let i = self.recipes.firstIndex(where: { $0.id == id }),
                      self.recipes[i].ingredients == saved.ingredients,      // not edited meanwhile
                      self.recipes[i].directions == saved.directions else { return }
                var updated = translated
                updated.thumbnailUrl = self.recipes[i].thumbnailUrl            // keep a cover saved meanwhile
                self.recipes[i] = updated
                if self.selectedRecipe?.id == id { self.selectedRecipe = updated }
            }
        }
        if let remote, remote.hasPrefix("http") {
            Task.detached { [weak self] in
                guard let data = await Self.fetchWebCover(remote, referer: referer),
                      let jpeg = ImageDownscale.jpeg(from: data, maxPixel: 720, quality: 0.6),
                      LocalStore.saveData(jpeg, to: "thumb-\(id).jpg") != nil else { return }
                await MainActor.run { [weak self] in
                    guard let self, let i = self.recipes.firstIndex(where: { $0.id == id }) else { return }
                    let name = "thumb-\(id).jpg"
                    RecipeCoverImage.noteCoverReady(name)
                    self.recipes[i].thumbnailUrl = name
                    if self.selectedRecipe?.id == id { self.selectedRecipe?.thumbnailUrl = name }
                }
            }
        }
        openSoon(id)
    }

    /// This page's recipe, when it is already in the Library.
    func savedWebRecipe(_ recipe: Recipe) -> Recipe? {
        recipe.samePage(in: myLibraryRecipes)
    }

    /// Open a recipe once the browser has slid away.
    private func openSoon(_ id: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard let current = self.recipes.first(where: { $0.id == id }) else { return }
            self.selectRecipe(current)
        }
    }

    /// Cover from the food site, not from our server. Short timeout so a slow host cannot stall the save.
    private static func fetchWebCover(_ urlString: String, referer: String?) async -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("image/avif,image/webp,image/*,*/*", forHTTPHeaderField: "Accept")
        if let referer, referer.hasPrefix("http") {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        guard let (data, response) = try? await AppNetwork.session.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              (1..<8_000_000).contains(data.count) else { return nil }
        return data
    }

    /// `studioUpload`: a creator's own clip picked in Studio. It lands in Studio's drafts and can be
    /// published. Any other picked video may be someone else's reel, so it stays on this phone.
    func importFromVideo(_ url: URL, caption: String? = nil, title: String? = nil, thumbnailUrl: String? = nil,
                         studioUpload: Bool = false) async {
        let performanceStart = PerformanceDiagnostics.start()
        defer { PerformanceDiagnostics.record("On-device video import", since: performanceStart) }
        guard await MainActor.run(body: { requireRealSessionOrPrompt(reason: .importRecipe) }) else { return }
        importTask?.cancel()
        importState = .submitting
        let task = Task { [weak self] in
            guard let self else { return }
            await self._importFromVideo(url, caption: caption, title: title, thumbnailUrl: thumbnailUrl,
                                        studioUpload: studioUpload)
        }
        importTask = task
        await task.value
    }

    private func _importFromVideo(
        _ url: URL, caption: String? = nil, title: String? = nil, thumbnailUrl: String? = nil,
        reelLink: String? = nil, coverTask: Task<Data?, Never>? = nil, extraOnScreen: String? = nil,
        studioUpload: Bool = false
    ) async {
        guard await OnDeviceTranscriber.ensureAuthorized() else {
            if Task.isCancelled { return }
            importState = .failed(message: "Enable Speech Recognition in Settings to import on device.")
            return
        }
        if Task.isCancelled { return }

        // A link import passes audio. A picked video passes the file itself (export + frame stay here).
        var videoFile: URL? = reelLink == nil ? url : nil
        var ownedVideo: URL?
        var serverFrame: String?
        var videoTooSlow = false
        defer { if let ownedVideo { try? FileManager.default.removeItem(at: ownedVideo) } }

        // 1) Transcribe narration. A silent / music-only clip just yields an empty string here —
        //    that's expected, not a failure, so we fall through to on-screen text.
        //    Auto-detect the spoken language from the caption/title (captions usually match the
        //    audio) so an English reel isn't transcribed by a Tamil recognizer and vice-versa —
        //    the recipe's OUTPUT language is handled separately by translateToPreferredLanguage().
        //    The speech model should already be on the phone from language selection. If it isn't,
        //    install it under its own status so that wait isn't labeled as the listen.
        var transcript = ""
        do {
            let locale = await SpokenLanguage.speechLocale(forHint: [title, caption].compactMap { $0 }.joined(separator: " "))
            if await OnDeviceTranscriber.isAssetInstalled(localeID: locale) {
                importState = .polling(jobId: "on-device", status: .transcribing)
            } else {
                importState = .polling(jobId: "on-device", status: .preparing)
                try await OnDeviceTranscriber.installAssetIfNeeded(localeID: locale)
                if Task.isCancelled { return }
                importState = .polling(jobId: "on-device", status: .transcribing)
            }
            let out = try await OnDeviceTranscriber.transcribe(url: url, localeID: locale)
            transcript = out.text
            print("🎙️ On-device transcription (\(locale)) succeeded. Characters: \(transcript.count)")
        } catch {
            print("⚠️ On-device transcription failed: \(error)")
        }
        if Task.isCancelled { return }

        let coverBytes = await coverTask?.value
        let hasCover = coverBytes?.isEmpty == false

        // 2) Little or no narration => read the ON-SCREEN text with Vision OCR (many reels put the
        //    whole recipe on screen with no voiceover and no caption). A complete caption skips
        //    this download. The cover frame is fetched afterwards either way.
        var onScreen = ""
        let context = [title, caption, transcript].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        let skipVideo = reelLink != nil && !TranscriptListen.needsVideoDownload(
            transcriptCount: transcript.count, context: context, hasCover: hasCover)
        if TranscriptListen.wantsScreenText(transcriptCount: transcript.count, context: context) && !skipVideo {
            if videoFile == nil, let reelLink {
                importState = .polling(jobId: "on-device", status: .downloading)
                if let got = await TimeLimit.run(TimeLimit.video, { try await self.downloadServerMedia(from: reelLink, audioOnly: false) }) {
                    videoFile = got.file
                    ownedVideo = got.file
                    if let t = got.reel.thumbnail, t.hasPrefix("/") { serverFrame = t }
                } else {
                    videoTooSlow = true
                }
            }
            if let videoFile {
                importState = .polling(jobId: "on-device", status: .extracting)
                onScreen = await VideoTextOCR.recognizeText(url: videoFile)
                if Task.isCancelled { return }
            }
        }
        if let extraOnScreen, !extraOnScreen.isEmpty {
            onScreen = [extraOnScreen, onScreen].filter { !$0.isEmpty }.joined(separator: "\n")
        }

        // 3) MULTILINGUAL BRIDGE: the heuristic extractor and food gate only understand English
        //    units/verbs/food words. Translate ALL text sources to English before extraction so
        //    Portuguese/Italian/Arabic/etc. reels parse correctly. Best-effort, time-boxed to 8s.
        //    The LLM path (Foundation Models) handles multilingual natively, but the food gate
        //    still needs English tokens, so we always translate.
        importState = .polling(jobId: "on-device", status: .extracting)
        var fullCaption = [title, caption].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")

        let textsToTranslate = [fullCaption, onScreen, transcript].filter { !$0.isEmpty }
        if !textsToTranslate.isEmpty {
            let englishTexts: [String]? = await withTaskGroup(of: [String]?.self) { group in
                group.addTask { try? await self.apiClient.translateTexts(textsToTranslate, target: "en") }
                group.addTask { try? await Task.sleep(for: .seconds(8)); return nil }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
            if let en = englishTexts, en.count == textsToTranslate.count {
                var idx = 0
                if !fullCaption.isEmpty { fullCaption = en[idx]; idx += 1 }
                if !onScreen.isEmpty { onScreen = en[idx]; idx += 1 }
                if !transcript.isEmpty { transcript = en[idx]; idx += 1 }
            }
        }

        if Task.isCancelled { return }
        var recipe = await RecipeExtractor.extract(
            transcript: transcript, caption: fullCaption.isEmpty ? nil : fullCaption, ownerId: currentUser?.id ?? "",
            sourceLanguage: nil, onScreenText: onScreen, targetLanguage: .english
        )
        // Built in English first, so nutrition, allergies and shopping read real food names; the
        // person's language is put on top of it (translateToPreferredLanguage).
        if AppLanguage.preferred != .english, !recipe.needsEnglishIngredients { recipe.englishIngredients = recipe.ingredients }
        // Caption is still in hand here. A stated per-serving line must not be replaced by the USDA fill-in.
        let captionSource = [fullCaption, onScreen].filter { !$0.isEmpty }.joined(separator: "\n")
        if let stated = NutritionEstimator.statedPerServing(in: captionSource) {
            recipe.nutrition = stated
        }
        if Task.isCancelled { return }

        // 4) Nothing readable anywhere (no audio, no caption, no on-screen text) => fail with a
        //    clear reason instead of saving an empty recipe.
        guard ReelCaption.isEnough(recipe) else {
            if videoTooSlow {
                importState = .failed(message: "The recipe may be written on the video, but it was too slow to load. Try again when your internet is better.")
                return
            }
            // Food reel, but nothing readable to build from — reassure, don't blame.
            importState = .failed(message: "This one didn't have quite enough for us to read — no spoken steps, caption, or on-screen text. If it's a recipe, try a reel where the creator lists or talks through the ingredients and steps, and we'll plate it up.")
            return
        }

        // 4.4) FOOD GATE: CraveCircle is for cooking. If the reel isn't a food recipe (a fashion/
        //      product clip can still parse into 'ingredients'), stop kindly instead of saving junk.
        //      Runs AFTER translation so English food words are present regardless of source language.
        guard RecipeExtractor.looksLikeFood(recipe) else {
            importState = .failed(message: "Hmm, this doesn't look like a cooking video. CraveCircle turns food & recipe reels into recipes — share one where someone's making a dish and we'll do the rest.")
            return
        }

        // 4.5) Deliver the recipe in the user's chosen Recipe Language. The on-device LLM already
        //      writes in the target language WHEN Apple Intelligence is available, but the heuristic
        //      fallback (and older devices) produce English — so translate the finished recipe
        //      server-side. No-op when it's already in the target language.
        recipe = await translateToPreferredLanguage(recipe)
        if Task.isCancelled { return }

        // 5) Cover is one frame of this reel, after listening. Poster if that fails or is slow.
        var covered = false
        if videoFile == nil, let reelLink {
            importState = .polling(jobId: "on-device", status: .downloading)
            // The server has already made the photo (27 KB). Never fetch the whole video for it.
            let api = apiClient
            if let reel = await TimeLimit.run(TimeLimit.cover, { try await api.downloadReel(url: reelLink, audioOnly: false) }),
               let t = reel.thumbnail, t.hasPrefix("/") {
                serverFrame = t
            }
            if Task.isCancelled { return }
        }
        if let frameURL = videoFile,
           let thumb = await VideoThumbnail.frame(from: frameURL),
           LocalStore.saveData(thumb.data, to: "thumb-\(recipe.id).\(thumb.ext)") != nil {
            recipe.thumbnailUrl = "thumb-\(recipe.id).\(thumb.ext)"
            covered = true
        }
        if !covered, let serverFrame,
           let data = await fetchCover(Self.absoluteMediaURL(serverFrame, apiBase: await apiClient.currentBaseURL())),
           LocalStore.saveData(data, to: "thumb-\(recipe.id).jpg") != nil {
            recipe.thumbnailUrl = "thumb-\(recipe.id).jpg"
            covered = true
        }
        if !covered, let data = coverBytes, !data.isEmpty,
           LocalStore.saveData(data, to: "thumb-\(recipe.id).jpg") != nil {
            recipe.thumbnailUrl = "thumb-\(recipe.id).jpg"
            covered = true
        }
        if !covered, let remote = thumbnailUrl, let rurl = URL(string: remote),
           rurl.scheme?.hasPrefix("http") == true,
           let (data, _) = try? await AppNetwork.session.data(for: importServerRequest(rurl)),
           LocalStore.saveData(data, to: "thumb-\(recipe.id).jpg") != nil {
            recipe.thumbnailUrl = "thumb-\(recipe.id).jpg"
            covered = true
        }
        if Task.isCancelled { return }

        let ownUpload = studioUpload && reelLink == nil
        recipe.sourceUrl = Recipe.videoImportSource(reelLink: reelLink, studioUpload: ownUpload, id: recipe.id)
        recipe.visibility = .followers
        if ownUpload {
            recipe.ownerId = currentUser?.id ?? recipe.ownerId
            recipe.ownerUsername = currentUser?.username ?? recipe.ownerUsername
            studioDraftIds.insert(recipe.id)   // review it in Studio › Drafts, then Publish
        }
        recipes.insert(recipe, at: 0)
        // Do NOT auto-set selectedRecipe here.
        importState = .done(recipeId: recipe.id)
        notifyImportDone(recipeId: recipe.id, recipeTitle: recipe.title)
    }

    /// Copy the server cover onto this phone. That file is a frame of the reel; Instagram's
    /// poster only if the frame grab failed. A CDN link expires and was being replaced by a
    /// bundled dish photo. A local `thumb-<id>.jpg` does not, and the card shows it first.
    private func storeCoverLocally(_ recipe: Recipe) async -> Recipe {
        guard let raw = recipe.thumbnailUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return recipe }
        if !raw.contains("://") && !raw.hasPrefix("/") { return recipe }
        let absolute = raw.hasPrefix("/")
            ? config.apiBaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + raw
            : raw
        guard let remote = URL(string: absolute) else { return recipe }
        var request = importServerRequest(remote)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await AppNetwork.session.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              ImagePipeline.isImage(data) else { return recipe }
        let name = "thumb-\(recipe.id).jpg"
        guard LocalStore.saveData(data, to: name) != nil else { return recipe }
        var copy = recipe
        copy.thumbnailUrl = name
        return copy
    }

    /// True when an extracted recipe actually has ingredients or steps.

    func loadGroceryList() async {
        // Grocery is local-first in this build (items carry client-side UUIDs). Only adopt the
        // backend list when it actually has items — an empty response must not wipe the
        // locally-added / demo items the user is looking at.
        do {
            let remote = Self.sanitizedGroceryItems(try await apiClient.fetchGroceryList())
            if !remote.isEmpty { groceryItems = remote }
            groceryError = nil
        } catch {
            // Backend unreachable or no grocery endpoint — keep the local list, stay silent.
            groceryError = nil
        }
    }

    func toggleGroceryItem(id: String, checked: Bool) async {
        // Local toggle is the source of truth here; the remote sync is best-effort. A missing
        // backend row must not surface an error banner over a checkbox that already flipped.
        do {
            let updated = try await apiClient.toggleGroceryItem(id: id, checked: checked)
            if let idx = groceryItems.firstIndex(where: { $0.id == updated.id }) {
                groceryItems[idx] = updated
            }
        } catch {
            // best-effort; local state already reflects the toggle
        }
        groceryError = nil
    }

    // MARK: - Follow Actions

    /// Pending follow writes keyed by handle. A rapid double-tap on Follow used to race the
    /// server (two POSTs fighting over which state wins). We debounce by only firing the server
    /// call after the local state has settled for ~400 ms, and we send the FINAL state at that
    /// moment — not every intermediate tap.
    private let followWrites = DebouncedToggleWrites()

    func toggleFollow(creatorHandle: String) {
        // Guests have no server identity — the Follow would be local-only and lie to the user.
        // Route them to the sign-in prompt instead of flipping an unauthoritative pill.
        guard requireRealSessionOrPrompt(reason: .follow) else { return }
        let willFollow = !followedCreators.contains(creatorHandle)
        if willFollow { followedCreators.insert(creatorHandle) } else { followedCreators.remove(creatorHandle) }
        scheduleFollowSync(creatorHandle: creatorHandle)
    }

    /// Sends the settled Follow state once; if the server refuses, the button goes back so the
    /// phone never shows "Following" for a follow the server doesn't have.
    private func scheduleFollowSync(creatorHandle: String) {
        followWrites.schedule(
            creatorHandle,
            current: { [weak self] in self?.followedCreators.contains(creatorHandle) ?? false },
            send: { [weak self] following in
                guard let self, let cid = await self.supabase.resolveProfileId(username: creatorHandle) else { return false }
                let accepted = await self.supabase.setFollow(creatorId: cid, following: following)
                if accepted { await self.syncRecipes() }
                return accepted
            },
            revert: { [weak self] following in
                guard let self else { return }
                if following { self.followedCreators.insert(creatorHandle) } else { self.followedCreators.remove(creatorHandle) }
                Haptics.warning()
            }
        )
    }

    /// Shared guest gate for any write (follow, like, save, comment, import, publish, share).
    /// Returns true when the caller can proceed; false when the paywall was shown and the action
    /// was blocked. `reason` picks the paywall copy so the user sees context for what they tried.
    @discardableResult
    func requireRealSessionOrPrompt(reason: GuestPromptReason = .generic) -> Bool {
        // Imports: a guest gets GuestImportAllowance.limit of them, then signs in.
        if reason == .importRecipe, isGuest || !hasRealSession {
            if GuestImportAllowance.canImport(used: GuestImportAllowance.used) { return true }
            promptGuestToSignIn(reason: .importLimit)
            return false
        }
        guard Self.guestRestrictionsEnabled || reason.alwaysNeedsAccount else { return true }
        if isGuest || !hasRealSession {
            promptGuestToSignIn(reason: reason)
            return false
        }
        return true
    }

    func isFollowing(creatorHandle: String) -> Bool {
        followedCreators.contains(creatorHandle)
    }

    // MARK: - Saved / Bookmark Actions
    /// Bookmark. The recipe is kept in `recipes` so Library's Saved folder and Home's library
    /// can show the card, not only the id.
    func toggleSaveRecipe(id: String, recipe: Recipe? = nil) {
        guard requireRealSessionOrPrompt(reason: .save) else { return }
        // Debounced server mirror — same rule as like/follow (DebouncedToggleWrites).
        saveWrites.schedule(
            id,
            current: { [weak self] in self?.savedRecipeIds.contains(id) ?? false },
            send: { [weak self] saved in await self?.supabase.setSave(recipeId: id, saved: saved) ?? false },
            revert: { [weak self] saved in self?.setSavedLocally(id, saved: saved) }
        )
        if savedRecipeIds.contains(id) {
            savedRecipeIds.remove(id)
            cancelCookNudge(recipeId: id)
        } else {
            if let card = recipe ?? recipes.first(where: { $0.id == id }),
               !recipes.contains(where: { $0.id == id }) {
                recipes.insert(card, at: 0)
            }
            savedRecipeIds.insert(id)
            logInteraction(recipeId: id, eventType: "save")
            ensureLibraryLanguage()
            if let title = (recipe ?? recipes.first(where: { $0.id == id }))?.title {
                scheduleCookNudge(recipeId: id, title: title)
            }
        }
        storeRecipeIdSet(savedRecipeIds, key: "saved_recipe_ids")
    }

    var savedRecipes: [Recipe] {
        recipes.filter { savedRecipeIds.contains($0.id) }
    }

    // MARK: - Cook-nudge (gentle "you saved this — cook it?" reminder)

    /// Remind the user, a couple of days after they save a recipe, to actually cook it — the habit
    /// loop the app was missing. One reminder per saved recipe; cancelled if they cook it or unsave.
    private func scheduleCookNudge(recipeId: String, title: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Still craving this?"
            content.body = "You saved '\(title)' a couple of days ago — cook it tonight?"
            content.sound = .default
            content.userInfo = ["recipeId": recipeId]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2 * 24 * 60 * 60, repeats: false)
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "cook-nudge-\(recipeId)", content: content, trigger: trigger))
        }
    }

    private func cancelCookNudge(recipeId: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["cook-nudge-\(recipeId)"])
    }

    func isSaved(recipeId: String) -> Bool {
        savedRecipeIds.contains(recipeId)
    }

    // MARK: - Liked / Heart Actions
    private(set) var likedRecipeIds: Set<String> = []

    var likedRecipes: [Recipe] {
        recipes.filter { likedRecipeIds.contains($0.id) }
    }

    func isLiked(recipeId: String) -> Bool {
        likedRecipeIds.contains(recipeId)
    }

    private let likeWrites = DebouncedToggleWrites()
    private let saveWrites = DebouncedToggleWrites()

    /// Undo for a like the server refused: the set, the count and the stored copy.
    private func setLikedLocally(_ id: String, liked: Bool) {
        if liked {
            likedRecipeIds.insert(id)
            if let n = recipeLikeCounts[id] { recipeLikeCounts[id] = n + 1 }
        } else {
            likedRecipeIds.remove(id)
            if let n = recipeLikeCounts[id] { recipeLikeCounts[id] = max(0, n - 1) }
            unbundleLikeNotification(recipeId: id)
        }
        storeRecipeIdSet(likedRecipeIds, key: "liked_recipe_ids")
    }

    /// Undo for a save the server refused.
    private func setSavedLocally(_ id: String, saved: Bool) {
        if saved { savedRecipeIds.insert(id) } else { savedRecipeIds.remove(id); cancelCookNudge(recipeId: id) }
        storeRecipeIdSet(savedRecipeIds, key: "saved_recipe_ids")
    }

    func toggleLikeRecipe(id: String) {
        guard requireRealSessionOrPrompt(reason: .like) else { return }
        // Settled taps are sent once; a refused write is undone (DebouncedToggleWrites).
        likeWrites.schedule(
            id,
            current: { [weak self] in self?.likedRecipeIds.contains(id) ?? false },
            send: { [weak self] liked in await self?.supabase.setLike(recipeId: id, liked: liked) ?? false },
            revert: { [weak self] liked in self?.setLikedLocally(id, liked: liked) }
        )
        if likedRecipeIds.contains(id) {
            likedRecipeIds.remove(id)
            if let n = recipeLikeCounts[id] { recipeLikeCounts[id] = max(0, n - 1) }
            unbundleLikeNotification(recipeId: id)
            Haptics.tap()
        } else {
            likedRecipeIds.insert(id)
            if let n = recipeLikeCounts[id] { recipeLikeCounts[id] = n + 1 }
            logInteraction(recipeId: id, eventType: "like")
            Haptics.success()
            if let r = recipes.first(where: { $0.id == id }) {
                bundleLikeNotification(for: r)
            }
        }
        storeRecipeIdSet(likedRecipeIds, key: "liked_recipe_ids")
    }

    // MARK: - Friend Actions
    /// Nil when the request is on the server. A message means it was not sent.
    func sendFriendRequest(usernameOrEmail: String) async -> String? {
        guard supabase.hasSession else { return "Sign in to add a friend." }
        let handle = AppConfig.shareHandle(usernameOrEmail)
        guard !handle.isEmpty else { return "Enter a username." }
        guard let otherId = await supabase.resolveProfileId(username: handle) else {
            return "No account with that username."
        }
        if otherId == currentUser?.id { return "That's your own account." }
        guard let me = currentUser?.id, await supabase.sendFriendRequest(fromUserId: me, toUserId: otherId) else {
            return "Couldn't send that request."
        }
        await loadFriendships()
        return nil
    }

    func loadFriendships() async {
        guard let rows = await supabase.fetchFriendships(), let me = currentUser?.id else { return }
        let others = rows.map { $0.requesterId == me ? $0.addresseeId : $0.requesterId }
        let names = await supabase.profileNames(ids: others)
        var friends: [FriendItem] = []
        var incoming: [FriendRequestItem] = []
        var outgoing: [FriendRequestItem] = []
        for row in rows {
            let otherId = row.requesterId == me ? row.addresseeId : row.requesterId
            let known = names[otherId]
            let username = known?.username ?? "@friend"
            let name = known?.name ?? username
            if row.status == "accepted" {
                let count = recipes.filter { ($0.ownerUsername ?? "").replacingOccurrences(of: "@", with: "").lowercased() == username.replacingOccurrences(of: "@", with: "").lowercased() }.count
                friends.append(FriendItem(id: row.id, name: name, username: username, bio: nil, recipesCount: count, avatarAsset: nil))
            } else if row.addresseeId == me {
                incoming.append(FriendRequestItem(id: row.id, name: name, username: username))
            } else {
                outgoing.append(FriendRequestItem(id: row.id, name: name, username: username))
            }
        }
        circleFriends = friends
        incomingRequests = incoming
        outgoingRequests = outgoing
    }

    func acceptFriendRequest(id: UUID) {
        Task {
            // The row only leaves once the server agrees; a refusal says so instead of doing nothing.
            guard await supabase.acceptFriendship(id: id) else {
                errorMessage = "Couldn't accept that request. Check your connection and try again."
                return
            }
            await loadFriendships()
            let notif = CircleNotificationItem(title: "New friend", message: "You are now connected.", timeAgo: "Just now", symbol: "person.2.fill", isRead: false, createdAt: Date())
            circleNotifications.insert(notif, at: 0)
        }
    }

    func declineFriendRequest(id: UUID) {
        Task {
            guard await supabase.deleteFriendship(id: id) else {
                errorMessage = "Couldn't remove that request. Check your connection and try again."
                return
            }
            await loadFriendships()
        }
    }

    func cancelOutgoingRequest(id: UUID) {
        Task {
            guard await supabase.deleteFriendship(id: id) else { return }
            await loadFriendships()
        }
    }

    // MARK: - Share Recipe With Friend
    enum LinkPrep { case ready, needsAccount, failed }

    /// Before an imported recipe is sent or shared by link: put a link-only copy on the server
    /// (visibility .link, cover uploaded) so whoever gets it can open it. Never in Discover:
    /// the database refuses imports as 'everyone'. Public recipes already have a working link.
    func prepareShareLink(for recipe: Recipe) async -> LinkPrep {
        guard recipe.staysOnThisPhone else { return .ready }
        guard !isGuest, hasRealSession, let uid = currentUser?.id, !uid.isEmpty else { return .needsAccount }
        guard recipe.ownerId == uid else { return .ready }       // someone else's: already on the server
        var copy = recipe
        copy.visibility = .link
        if let url = await uploadedThumbnailURL(for: copy) { copy.thumbnailUrl = url }
        switch await supabase.upsertRecipes([copy], ownerId: uid) {
        case .ok:
            // Keep it shareable: the private sync of imports leaves a .link recipe as .link.
            if let i = recipes.firstIndex(where: { $0.id == recipe.id }) { recipes[i].visibility = .link }
            return .ready
        case .unauthorized:
            if await authClient.refreshSessionIfPossible(),
               case .ok = await supabase.upsertRecipes([copy], ownerId: uid) { return .ready }
            return .needsAccount
        default:
            return .failed
        }
    }

    func shareRecipeWithFriend(recipeId: String, friend: FriendItem) async -> Bool {
        let ok = await shareRecipeToUsername(recipeId: recipeId, username: friend.username)
        guard ok, let recipe = recipes.first(where: { $0.id == recipeId }) else { return ok }
        let notif = CircleNotificationItem(title: "Recipe Shared", message: "Shared '\(recipe.title)' with \(friend.name)", timeAgo: "Just now", symbol: "paperplane.fill", isRead: false, recipeId: recipeId, createdAt: Date())
        circleNotifications.insert(notif, at: 0)
        return true
    }

    // MARK: - Collections Actions
    func createCollection(name: String, isShared: Bool, imageName: String? = nil) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return }
        let img = imageName ?? (recipes.first?.thumbnailUrl ?? "chickenRecipe")
        let item = CollectionItem(id: UUID(), name: clean, count: 0, shared: isShared, imageName: img, recipeIds: [])
        if isShared {
            sharedCollections.insert(item, at: 0)
        } else {
            ownedCollections.insert(item, at: 0)
        }
    }

    func deleteCollection(id: UUID) {
        ownedCollections.removeAll { $0.id == id }
        sharedCollections.removeAll { $0.id == id }
    }

    func addRecipeToCollection(recipeId: String, collectionId: UUID) {
        if let idx = ownedCollections.firstIndex(where: { $0.id == collectionId }) {
            if !ownedCollections[idx].recipeIds.contains(recipeId) {
                ownedCollections[idx].recipeIds.append(recipeId)
                ownedCollections[idx].count = ownedCollections[idx].recipeIds.count
            }
        } else if let idx = sharedCollections.firstIndex(where: { $0.id == collectionId }) {
            if !sharedCollections[idx].recipeIds.contains(recipeId) {
                sharedCollections[idx].recipeIds.append(recipeId)
                sharedCollections[idx].count = sharedCollections[idx].recipeIds.count
            }
        }
    }

    // MARK: - Studio Publishing Actions
    func isDraft(recipeId: String) -> Bool {
        studioDraftIds.contains(recipeId)
    }

    func publishDraft(recipeId: String) {
        guard requireRealSessionOrPrompt(reason: .publishRecipe) else { return }
        guard canPublish,
              let recipe = recipes.first(where: { $0.id == recipeId }),
              isOwner(of: recipe),
              // Never publish a recipe imported from someone else's social post — creators may only
              // publish their OWN original recipes. Social imports stay private to the importer.
              !recipe.staysOnThisPhone
        else { return }
        studioDraftIds.remove(recipeId)
        // Published means everyone can open it, the same as publishing from the new-recipe wizard.
        // Imports save as .followers, so a draft could otherwise go "live" to almost no one.
        if let i = recipes.firstIndex(where: { $0.id == recipeId }) { recipes[i].visibility = .everyone }
        // Publishing must actually push the recipe to the cloud so followers/everyone can see it —
        // not just flip a local draft flag. Mark it dirty and sync now, then refresh the feed.
        markRecipeDirty(recipeId)
        let notif = CircleNotificationItem(title: "Recipe Published", message: "Your recipe '\(recipe.title)' is now live on your profile.", timeAgo: "Just now", symbol: "sparkles", isRead: false, recipeId: recipeId, createdAt: Date())
        circleNotifications.insert(notif, at: 0)
        Task { await syncRecipes() }
    }

    func unpublishRecipe(recipeId: String) {
        guard canPublish,
              let recipe = recipes.first(where: { $0.id == recipeId }),
              isOwner(of: recipe),
              !recipe.staysOnThisPhone
        else { return }
        studioDraftIds.insert(recipeId)
    }

    func promoteToStudio(recipe: Recipe) {
        // Imports can't enter Studio at all — only the creator's own writing can be published.
        guard canPublish, isOwner(of: recipe), !recipe.staysOnThisPhone else { return }
        studioDraftIds.insert(recipe.id)
    }

    // MARK: - Grocery Batch Add & Local Toggle
    @discardableResult
    func addIngredientsToGrocery(recipe: Recipe, servings: Int? = nil) -> Int {
        var added = 0
        let baseServings = recipe.servings ?? 2
        let targetServings = servings ?? baseServings

        // De-dupe within THIS dish only (re-adding the same recipe won't double it), but keep dishes
        // separate so filtering to one dish shows its full ingredient list — even shared staples.
        let dish = recipe.title
        var seen = Set(groceryItems.filter { $0.recipeName == dish }.map { GrocerySort.coreName($0.ingredientName) })
        for group in recipe.ingredients {
            for item in group.items {
                let trimmed = IngredientListFormat.trimmingInvisible(item)
                guard IngredientListFormat.isDisplayableIngredient(trimmed) else { continue }
                let core = GrocerySort.coreName(trimmed)
                if !core.isEmpty, seen.contains(core) { continue }   // de-dupe within this dish
                if !core.isEmpty { seen.insert(core) }
                let scaledText = IngredientListFormat.scaledLine(trimmed, from: baseServings, to: targetServings)
                guard IngredientListFormat.isDisplayableIngredient(scaledText) else { continue }
                let english = recipe.englishLine(for: item).map {
                    IngredientListFormat.scaledLine($0, from: baseServings, to: targetServings)
                }
                groceryItems.append(GroceryItem(id: UUID().uuidString, ingredientName: scaledText,
                                         checked: arrivesTicked(english ?? scaledText),
                                         recipeName: dish, servings: targetServings, englishName: english))
                added += 1
            }
        }
        // The reel left out what the dish is made of ("Rajma Chawal" with no rajma or rice).
        for food in DishFoods.missing(title: dish, ingredients: recipe.ingredientsForMatching.flatMap(\.items))
        where seen.insert(GrocerySort.coreName(food)).inserted {
            groceryItems.append(GroceryItem(id: UUID().uuidString, ingredientName: food, checked: arrivesTicked(food),
                                            recipeName: dish, servings: targetServings))
            added += 1
        }
        if added > 0 {
            logInteraction(recipeId: recipe.id, eventType: "grocery")
        }
        return added
    }

    @discardableResult
    func addSpecificIngredientsToGrocery(recipe: Recipe, items: [String], servings: Int? = nil) -> Int {
        var added = 0
        let baseServings = recipe.servings ?? 2
        let targetServings = servings ?? baseServings

        let dish = recipe.title
        var seen = Set(groceryItems.filter { $0.recipeName == dish }.map { GrocerySort.coreName($0.ingredientName) })
        for item in items {
            let trimmed = IngredientListFormat.trimmingInvisible(item)
            guard IngredientListFormat.isDisplayableIngredient(trimmed) else { continue }
            let core = GrocerySort.coreName(trimmed)
            if !core.isEmpty, seen.contains(core) { continue }   // de-dupe within this dish
            if !core.isEmpty { seen.insert(core) }
            let scaledText = IngredientListFormat.scaledLine(trimmed, from: baseServings, to: targetServings)
            guard IngredientListFormat.isDisplayableIngredient(scaledText) else { continue }
            let english = (recipe.englishLine(for: item) ?? recipe.englishLine(for: trimmed)).map {
                IngredientListFormat.scaledLine($0, from: baseServings, to: targetServings)
            }
            groceryItems.append(GroceryItem(id: UUID().uuidString, ingredientName: scaledText,
                                         checked: arrivesTicked(english ?? scaledText),
                                         recipeName: dish, servings: targetServings, englishName: english))
            added += 1
        }
        if added > 0 {
            logInteraction(recipeId: recipe.id, eventType: "grocery")
        }
        return added
    }

    /// How many people a recipe is on the grocery list for; nil when it isn't on the list.
    /// Rows saved before servings were stored count as the recipe's own serving size.
    func groceryServings(for recipe: Recipe) -> Int? {
        let rows = groceryItems.filter { $0.recipeName == recipe.title }
        guard !rows.isEmpty else { return nil }
        return rows.compactMap(\.servings).first ?? max(1, recipe.servings ?? 2)
    }

    /// Re-scale a recipe that's already on the list: the same rows, ticks kept, new amounts.
    /// Adding the same recipe twice must never double it.
    func setGroceryServings(recipe: Recipe, to servings: Int) {
        let base = max(1, recipe.servings ?? 2)
        var original: [String: String] = [:]                 // core name -> the recipe's own line
        for line in recipe.ingredients.flatMap(\.items) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let core = GrocerySort.coreName(trimmed)
            if !core.isEmpty, original[core] == nil { original[core] = trimmed }
        }
        groceryItems = groceryItems.map { item in
            guard item.recipeName == recipe.title else { return item }
            let text = original[GrocerySort.coreName(item.ingredientName)]
                .map { IngredientListFormat.scaledLine($0, from: base, to: servings) } ?? item.ingredientName
            return GroceryItem(id: item.id, ingredientName: text, checked: item.checked,
                               recipeName: item.recipeName, servings: servings)
        }
        // A dish added before its missing main food was filled in (see DishFoods) gets it now.
        var have = Set(groceryItems.filter { $0.recipeName == recipe.title }.map { GrocerySort.coreName($0.ingredientName) })
        for food in DishFoods.missing(title: recipe.title, ingredients: recipe.ingredientsForMatching.flatMap(\.items))
        where have.insert(GrocerySort.coreName(food)).inserted {
            groceryItems.append(GroceryItem(id: UUID().uuidString, ingredientName: food, checked: false,
                                            recipeName: recipe.title, servings: servings))
        }
    }

    /// Drops blank, invisible-only, bullet-only, or parenthetical-only rows that would render
    /// as empty checklist boxes.
    nonisolated static func sanitizedGroceryItems(_ items: [GroceryItem]) -> [GroceryItem] {
        items.filter { IngredientListFormat.isDisplayableIngredient($0.ingredientName) }
    }

    /// One row per hand-typed item ("Milk" added twice before this was fixed). Keeps the first;
    /// it stays unticked if any copy was still unticked.
    nonisolated static func mergingHandAddedDuplicates(_ items: [GroceryItem]) -> [GroceryItem] {
        var firstIndex: [String: Int] = [:]
        var out: [GroceryItem] = []
        for item in items {
            guard item.recipeName == nil else { out.append(item); continue }
            let key = item.ingredientName.trimmingCharacters(in: .whitespaces).lowercased()
            if let i = firstIndex[key] {
                if !item.checked { out[i].checked = false }
            } else {
                firstIndex[key] = out.count
                out.append(item)
            }
        }
        return out
    }

    func addCustomGroceryItem(name: String) {
        let trimmed = IngredientListFormat.trimmingInvisible(name)
        guard IngredientListFormat.isDisplayableIngredient(trimmed) else { return }
        // Typing "Milk" twice is one row, not two. If it was already ticked off, bring it back.
        if let idx = groceryItems.firstIndex(where: {
            $0.recipeName == nil && $0.ingredientName.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            groceryItems[idx].checked = false
            return
        }
        let newItem = GroceryItem(id: UUID().uuidString, ingredientName: trimmed, checked: false)
        groceryItems.insert(newItem, at: 0)
        // Typed in Hindi, Tamil, Spanish...? Look up the English name once, now, so the shop search
        // never has to. English (plain ASCII) skips the server entirely.
        guard !trimmed.unicodeScalars.allSatisfy(\.isASCII) else { return }
        let id = newItem.id, api = apiClient
        Task { [weak self] in
            guard let english = try? await api.translateTexts([trimmed], target: AppLanguage.english.rawValue).first,
                  !english.isEmpty, english != trimmed else { return }
            await MainActor.run {
                guard let self, let i = self.groceryItems.firstIndex(where: { $0.id == id }) else { return }
                self.groceryItems[i].englishName = english
            }
        }
    }

    // MARK: Always at home

    /// Things the person always has (salt, oil): a dish's row for one arrives already ticked, so
    /// it never goes in the Swiggy cart. Core names ("2 tbsp oil" -> "oil"), kept on this device.
    var alwaysAtHome: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "grocery_always_at_home") ?? [])

    func isAlwaysAtHome(_ item: GroceryItem) -> Bool {
        alwaysAtHome.contains(GrocerySort.coreName(item.ingredientName))
    }

    /// Mark or unmark an item as always at home. Marking ticks every row of it now; unmarking
    /// leaves the ticks as they are (the person may have it today).
    func setAlwaysAtHome(_ item: GroceryItem, _ on: Bool) {
        setAlwaysAtHome(core: GrocerySort.coreName(item.ingredientName), on)
    }

    /// The same by food name ("mustard oil"), for the "Things I keep at home" list.
    func setAlwaysAtHome(core: String, _ on: Bool) {
        guard !core.isEmpty else { return }
        if on { alwaysAtHome.insert(core) } else { alwaysAtHome.remove(core) }
        UserDefaults.standard.set(alwaysAtHome.sorted(), forKey: "grocery_always_at_home")
        guard on else { return }
        let ticking = groceryItems.filter { !$0.checked && GrocerySort.coreName($0.ingredientName) == core }
        for row in ticking { toggleGroceryItemLocal(id: row.id) }
        Task { for row in ticking { await toggleGroceryItem(id: row.id, checked: true) } }
    }

    /// Dish title -> the servings its recipe was written for (2 when it doesn't say), for the
    /// dishes on the grocery list. The cart buys a spice's pack once per that many people.
    var groceryBaseServings: [String: Int] {
        let dishes = Set(groceryItems.compactMap(\.recipeName))
        var out: [String: Int] = [:]
        for recipe in recipes where dishes.contains(recipe.title) && out[recipe.title] == nil {
            out[recipe.title] = max(1, recipe.servings ?? 2)
        }
        return out
    }

    /// A dish's row arrives ticked when it's something the person always has.
    private func arrivesTicked(_ line: String) -> Bool {
        alwaysAtHome.contains(GrocerySort.coreName(line))
    }

    func toggleGroceryItemLocal(id: String) {
        if let idx = groceryItems.firstIndex(where: { $0.id == id }) {
            groceryItems[idx].checked.toggle()
        }
    }

    func removeGroceryItem(id: String) {
        groceryItems.removeAll { $0.id == id }
    }

    func clearCheckedGroceryItems() {
        groceryItems.removeAll { $0.checked }
    }

    func markAllGroceryComplete(dish: String? = nil) {
        for i in groceryItems.indices where !groceryItems[i].checked {
            if dish == nil || GrocerySort.dishName(groceryItems[i]) == dish {
                groceryItems[i].checked = true
            }
        }
    }

    /// Done shopping. No dish means the whole list. A dish name removes only that recipe.
    func finishGrocery(dish: String?) {
        groceryItems = GrocerySort.removingFinished(groceryItems, dish: dish)
    }

    // MARK: - Recipe Comments
    func comments(for recipeId: String) -> [RecipeComment] {
        recipeComments[recipeId] ?? []
    }

    /// Nil when the comment is shared. A message means it was not posted.
    func addComment(recipeId: String, text: String, image: UIImage? = nil) async -> String? {
        // Guests can't post — the comment would never leave the device.
        // With guest walls off, a guest's comment is kept on this phone only.
        let canPost = supabase.hasSession
        if !canPost || isGuest {
            await MainActor.run { promptGuestToSignIn(reason: .comment) }
            return "Sign in to post a comment."
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if CommentModeration.isBlocked(trimmed) {
            return "That comment isn't allowed."
        }
        // A comment needs text OR a photo (people can share just a picture of how it turned out).
        var imageData: Data? = nil
        if let image, let raw = image.jpegData(compressionQuality: 0.8) {
            imageData = ImageDownscale.jpeg(from: raw, maxPixel: 1200, quality: 0.7) ?? raw
        }
        guard !trimmed.isEmpty || imageData != nil else { return nil }
        let user = currentUser?.fullName ?? "You"
        let handle = currentUser?.username ?? "@cravecircle"
        var newComment = RecipeComment(
            recipeId: recipeId,
            authorName: user,
            authorUsername: handle.hasPrefix("@") ? handle : "@\(handle)",
            text: trimmed,
            timeAgo: "Just now",
            likesCount: 0,
            isLiked: false,
            imageData: imageData,
            createdAt: Date()
        )
        if canPost {
            // The photo goes to the server first so other people see it, not just this phone.
            if let imageData {
                guard let url = await supabase.uploadCommentPhoto(imageData, commentId: newComment.id) else {
                    return "Couldn't upload that photo. Try again."
                }
                newComment.imageURL = url
            }
            let posted = await supabase.postComment(newComment)
            if !posted { return "Couldn't share that comment. Try again." }
        }
        if canPost {
            pendingCommentIds.insert(newComment.id)
        }
        var list = recipeComments[recipeId] ?? []
        list.insert(newComment, at: 0)
        recipeComments[recipeId] = list
        if canPost {
            await refreshComments(for: recipeId)
        }
        logInteraction(recipeId: recipeId, eventType: "comment")

        let notif = CircleNotificationItem(
            title: "Comment Posted",
            message: "You commented on '\(recipes.first(where: { $0.id == recipeId })?.title ?? "Recipe")'",
            timeAgo: "Just now",
            symbol: "bubble.left.fill",
            isRead: false,
            recipeId: recipeId,
            createdAt: Date()
        )
        circleNotifications.insert(notif, at: 0)
        return nil
    }

    /// Pull the shared thread for this recipe. Both phones read the same rows.
    func refreshComments(for recipeId: String) async {
        async let remoteRows = supabase.fetchComments(recipeId: recipeId)
        async let likeRows = supabase.commentLikeCounts(recipeId: recipeId)
        guard let remote = await remoteRows else { return }
        let likes = await likeRows ?? [:]
        pendingCommentIds.subtract(remote.map(\.id))
        let local = (recipeComments[recipeId] ?? []).filter { !CommentModeration.isBlocked($0.text) }
        recipeComments[recipeId] = RecipeComment.synced(remote: remote, local: local, pendingIds: pendingCommentIds)
            .filter { !CommentModeration.isBlocked($0.text) && !deletingCommentIds.contains($0.id) }
            .map { comment in
                // Shared counts from the server; a comment not on the server keeps its own.
                guard let entry = likes[comment.id] else { return comment }
                var copy = comment
                copy.likesCount = entry.likes
                copy.isLiked = entry.mine
                return copy
            }
    }

    /// Delete a comment. Server-side RLS enforces who's allowed (author, recipe owner, admin);
    /// the UI only shows the delete affordance to those three roles so no one else even sees it.
    /// Optimistic: pop from the local list first, suppress in-flight polls while deleting, then
    /// always re-sync from the server so the deleter's phone matches Postgres whether the delete
    /// succeeded, was already deleted elsewhere, or was rejected by RLS.
    func deleteComment(recipeId: String, commentId: UUID) {
        guard !isGuest, supabase.hasSession else { return }
        guard var list = recipeComments[recipeId] else { return }
        pendingCommentIds.remove(commentId)
        deletingCommentIds.insert(commentId)
        list.removeAll { $0.id == commentId }
        recipeComments[recipeId] = list
        Task {
            _ = await supabase.deleteComment(id: commentId)
            deletingCommentIds.remove(commentId)
            await refreshComments(for: recipeId)
        }
    }

    /// Can the current viewer delete this comment? Mirrors the server-side RLS so the UI shows
    /// Delete only where it will actually work: the comment's author, the owner of the recipe
    /// the comment lives on, or an admin.
    func canDeleteComment(_ comment: RecipeComment, recipeId: String) -> Bool {
        guard !isGuest, supabase.hasSession else { return false }
        if isAdmin { return true }
        let myHandle = (currentUser?.username ?? "").lowercased()
        let mineAt   = myHandle.hasPrefix("@") ? myHandle : "@" + myHandle
        let author   = comment.authorUsername.lowercased()
        if !myHandle.isEmpty, author == myHandle || author == mineAt || author.replacingOccurrences(of: "@", with: "") == myHandle.replacingOccurrences(of: "@", with: "") {
            return true
        }
        if let r = recipes.first(where: { $0.id == recipeId }), isOwner(of: r) {
            return true
        }
        return false
    }

    func toggleCommentLike(recipeId: String, commentId: UUID) {
        guard requireRealSessionOrPrompt(reason: .like) else { return }
        guard var list = recipeComments[recipeId],
              let idx = list.firstIndex(where: { $0.id == commentId }) else { return }
        let liked = !list[idx].isLiked
        list[idx].isLiked = liked
        list[idx].likesCount = max(0, list[idx].likesCount + (liked ? 1 : -1))
        recipeComments[recipeId] = list
        // Signed in: the like is shared. If the server refuses, re-read the real counts.
        guard supabase.hasSession else { return }
        Task {
            let ok = await supabase.setCommentLike(commentId: commentId, liked: liked)
            if !ok { await refreshComments(for: recipeId) }
        }
    }

    // MARK: - Recipe like counts (shared)

    /// How many people liked each recipe, from the server. Missing = not loaded yet.
    private(set) var recipeLikeCounts: [String: Int] = [:]

    func refreshLikeCount(for recipeId: String) async {
        guard let counts = await supabase.recipeLikeCounts(ids: [recipeId]) else { return }
        recipeLikeCounts[recipeId] = counts[recipeId] ?? 0
    }

    // MARK: - Telemetry / Recommendation Engine

    struct InteractionEvent: Codable {
        let id: String
        let recipeId: String
        let eventType: String
        let durationSeconds: Int?
        let timestamp: Date
    }

    // Network queue — events waiting to be sent to the backend. Persisted so a batch that hasn't
    // reached the size threshold isn't lost when the app is killed. Capped so it can't grow forever
    // while the backend RPC doesn't exist yet.
    private(set) var pendingInteractions: [InteractionEvent] = [] { didSet { persist(pendingInteractions, "pending_interactions.json") } }
    // Durable local record used by the on-device recommender. Independent of the network flush, so
    // suggestions personalize immediately and keep working with no server. Capped to stay light.
    private(set) var interactionHistory: [InteractionEvent] = [] { didSet { persist(interactionHistory, "interaction_history.json") } }
    private(set) var suggestedRecipes: [Recipe] = []

    // MARK: Health & diet (on this phone only — see HealthProfile.swift)

    var healthProfile = HealthProfile() {
        didSet {
            persist(healthProfile, "health_profile.json")
            healthFlagCache = [:]
            if healthProfile.targets != oldValue.targets || healthProfile.targetReminder != oldValue.targetReminder {
                Task { await rescheduleTargetReminder() }
            }
            if healthProfile != oldValue {
                Task { await fetchSuggestedFeed(force: true) }
            }
        }
    }

    func rescheduleTargetReminder() async {
        await TargetReminderScheduler.reschedule(targets: healthProfile.targets, enabled: healthProfile.targetReminder)
    }

    /// Flags per recipe, kept until the profile changes. Home asks for these on every redraw.
    @ObservationIgnored private var healthFlagCache: [String: [HealthFlag]] = [:]
    @ObservationIgnored private var healthFlagCacheProfile = HealthProfile()

    func healthFlags(for recipe: Recipe) -> [HealthFlag] {
        if healthFlagCacheProfile != healthProfile {
            healthFlagCache = [:]
            healthFlagCacheProfile = healthProfile
        }
        let key = Self.healthFlagKey(recipe)
        if let cached = healthFlagCache[key] { return cached }
        let flags = HealthCheck.flags(for: recipe, profile: healthProfile)
        healthFlagCache[key] = flags
        return flags
    }

    /// The ingredient list is part of the key, so an edited recipe is checked again.
    nonisolated private static func healthFlagKey(_ recipe: Recipe) -> String {
        recipe.id + "|" + String(recipe.linesForChecks.joined(separator: "\u{1F}").hashValue)
    }

    /// Check every recipe against the diet and allergy rules in the background and fill the
    /// cache, so Home's first draw doesn't run ~90 rule checks on the main thread (it took a
    /// quarter of a second at launch). Results are dropped if the rules changed meanwhile.
    private func prewarmHealthFlags() {
        let profile = healthProfile
        let list = recipes
        guard !list.isEmpty else { return }
        Task { [weak self] in
            // The rule checks run off the main thread; only the finished map comes back here.
            let found = await Task.detached(priority: .utility) {
                var flags: [String: [HealthFlag]] = [:]
                for r in list { flags[Self.healthFlagKey(r)] = HealthCheck.flags(for: r, profile: profile) }
                return flags
            }.value
            guard let self else { return }
            if self.healthFlagCacheProfile != profile {
                guard self.healthProfile == profile else { return }
                self.healthFlagCache = [:]
                self.healthFlagCacheProfile = profile
            }
            self.healthFlagCache.merge(found) { current, _ in current }
        }
    }

    /// Map of raw ingredient item string -> concise reason for any active health alert or heads-up.
    func flaggedIngredients(for recipe: Recipe) -> [String: String] {
        HealthCheck.flaggedIngredients(for: recipe, profile: healthProfile)
    }

    /// Suggested for You without recipes that break an allergy, diet, faith rule or
    /// intolerance; High-protein and Mediterranean move matching dishes to the front.
    /// If fitting recipes fall short of `suggestionLimit` (e.g. from an old cache or tight
    /// restrictions), backfills from safe candidates so the grid and More picks stay filled.
    var suggestedForHealth: [Recipe] {
        var fitting = suggestedRecipes.filter { !healthFlags(for: $0).contains(where: \.hard) }
        let targetCount = Self.suggestionLimit
        if fitting.count < targetCount {
            let excludedIds = Set(recipes.filter { isOwner(of: $0) || isSaved(recipeId: $0.id) }.map(\.id))
                .union(fitting.map(\.id))
            let candidates = recipes.filter { !excludedIds.contains($0.id) && !healthFlags(for: $0).contains(where: \.hard) }
            if !candidates.isEmpty {
                let extra = RecommendationEngine.suggestions(
                    from: candidates,
                    history: interactionHistory,
                    excluding: [],
                    preferredCuisines: preferredCuisines,
                    limit: targetCount - fitting.count
                )
                for r in extra {
                    if suggestionReasons[r.id] == nil {
                        if let why = RecommendationEngine.reason(for: r, history: interactionHistory, allRecipes: recipes) {
                            suggestionReasons[r.id] = why
                        } else if let why = RecommendationEngine.cuisineReason(for: r, preferredCuisines: preferredCuisines) {
                            suggestionReasons[r.id] = why
                        }
                    }
                }
                fitting.append(contentsOf: extra)
            }
        }
        // Onboarding answers set the order: cuisines, goals, and variety (RecommendationEngine).
        fitting = RecommendationEngine.answerOrdered(
            fitting, goals: activeGoals, preferredCuisines: preferredCuisines,
            nutrition: nutritionForRanking(goals: activeGoals))
        guard healthProfile.diets.contains(.mediterranean) else { return fitting }
        let medWords = ["olive oil", "feta", "chickpea", "hummus", "tomato", "lentil", "salmon", "olive", "greek"]
        func boosted(_ r: Recipe) -> Bool {
            let text = (r.title + " " + r.linesForChecks.joined(separator: " ")).lowercased()
            return medWords.contains { text.contains($0) }
        }
        return fitting.filter(boosted) + fitting.filter { !boosted($0) }
    }

    // MARK: Onboarding answers

    /// Goals in effect: the onboarding answers, plus High-protein switched on in Health & diet.
    var activeGoals: Set<CookingGoal> {
        var goals = Set(onboardingGoalsRaw.split(separator: ",").compactMap { CookingGoal(rawValue: String($0)) })
        if healthProfile.diets.contains(.highProtein) { goals.insert(.protein) }
        return goals
    }

    /// Nutrition is only looked up when a goal ranks by it (each lookup hashes the recipe).
    private func nutritionForRanking(goals: Set<CookingGoal>) -> (Recipe) -> RecipeNutrition? {
        guard goals.contains(.protein) || goals.contains(.healthier) else { return { _ in nil } }
        return { [unowned self] r in self.rankingNutrition(for: r) }
    }

    /// Nutrition good enough to rank by: worked out on this phone from the recipe's own
    /// ingredients, or stated by the recipe. A stored rough estimate is not used: several starter
    /// recipes carry ones that are far off (guacamole at 31 g protein), which pushed them to the top.
    func rankingNutrition(for r: Recipe) -> RecipeNutrition? {
        if let cached = nutritionCache[r.id], cached.signature == NutritionEstimator.cacheSignature(for: r),
           cached.nutrition.calories > 0 {
            return cached.nutrition
        }
        guard let stored = r.nutrition, !stored.estimated else { return nil }
        return stored
    }

    /// The answers as they stand now: the saved set, or (for people who onboarded before it
    /// existed) one rebuilt from the profile, so Profile › Your cooking preferences opens filled in.
    var onboardingAnswers: OnboardingAnswers {
        _ = answersRevision   // the saved copy lives in UserDefaults; this makes views redraw on a save
        if var saved = OnboardingAnswers.load() {
            // Profile changes the language and the Indian-names switch on their own; the saved
            // answers must not put an old choice back when preferences are edited and saved.
            saved.language = UserDefaults.standard.string(forKey: LanguagePrefs.key) ?? saved.language
            saved.indianNames = UserDefaults.standard.bool(forKey: IndianIngredientNames.key)
            return saved
        }
        var a = OnboardingAnswers()
        a.eating = EatingStyle(diets: healthProfile.diets)
        a.allergens = healthProfile.allergens
        a.cuisines = preferredCuisines
        a.goals = Set(onboardingGoalsRaw.split(separator: ",").compactMap { CookingGoal(rawValue: String($0)) })
        a.habits = Set(onboardingSourcesRaw.split(separator: ",").compactMap { RecipeHabit(rawValue: String($0)) })
        a.language = UserDefaults.standard.string(forKey: LanguagePrefs.key) ?? LanguagePrefs.default.rawValue
        a.indianNames = UserDefaults.standard.bool(forKey: IndianIngredientNames.key)
        return a
    }

    /// Put every answer to work, save it with today's date, and (signed in) send it to the
    /// profile. `finish` also ends onboarding; Profile edits pass false.
    func applyOnboardingAnswers(_ answers: OnboardingAnswers, finish: Bool) {
        var a = answers
        a.answeredAt = Date()
        a.save()
        answersRevision += 1

        // Rules: eating style and allergens (kept on this phone, like the rest of Health & diet).
        var profile = healthProfile
        profile.diets.subtract([.vegetarian, .eggetarian, .vegan])
        if let diet = a.eating?.diet { profile.diets.insert(diet) }
        if a.goals.contains(.protein) { profile.diets.insert(.highProtein) } else { profile.diets.remove(.highProtein) }
        profile.allergens = a.allergens
        healthProfile = profile

        // Order: cuisines and goals. Habits pick the how-to.
        preferredCuisines = a.cuisines
        onboardingGoalsRaw = a.goals.map(\.rawValue).sorted().joined(separator: ",")
        onboardingSourcesRaw = a.habits.map(\.rawValue).sorted().joined(separator: ",")

        // How recipes read. Learning to cook turns on read-aloud in cook mode.
        UserDefaults.standard.set(a.language, forKey: LanguagePrefs.key)
        ensureLibraryLanguage()
        UserDefaults(suiteName: Self.appGroupID)?.set(a.language, forKey: "shared_recipe_language")
        UserDefaults.standard.set(a.indianNames, forKey: IndianIngredientNames.key)
        if a.goals.contains(.improve) { UserDefaults.standard.set(true, forKey: Self.readAloudDefaultKey) }

        if !isGuest {
            let cuisines = Array(a.cuisines).sorted()
            let goals = a.goals.map(\.rawValue).sorted()
            let habits = a.habits.map(\.rawValue).sorted()
            Task { _ = await supabase.saveOnboardingAnswers(cuisines: cuisines, goals: goals, sources: habits, hearAbout: nil) }
        }
        if finish { markOnboarded() }
        Task { await fetchSuggestedFeed(force: true) }
    }

    /// Bumped on every save of the answers (see `onboardingAnswers`).
    private(set) var answersRevision = 0

    /// Cook mode starts with read-aloud on when this is set ("Learn to cook").
    static let readAloudDefaultKey = "cook_read_aloud_default"

    /// "I have an account": skip the first-run questions and go to sign-in. If that account
    /// never onboarded, the questions come back after sign-in.
    func skipPreAuthOnboarding() {
        deviceOnboarded = true
    }

    /// The dishes the last onboarding screen shows: allowed by the rules, in answer order,
    /// each with up to three reasons drawn from the answers.
    func onboardingPicks(for a: OnboardingAnswers, limit: Int = 3) -> [(recipe: Recipe, reasons: [String])] {
        var profile = healthProfile
        profile.diets.subtract([.vegetarian, .eggetarian, .vegan])
        if let diet = a.eating?.diet { profile.diets.insert(diet) }
        profile.allergens = a.allergens
        let allowed = recipes.filter { !HealthCheck.flags(for: $0, profile: profile).contains(where: \.hard) }
        let nutrition: (Recipe) -> RecipeNutrition? = { [unowned self] r in self.rankingNutrition(for: r) }
        let ordered = RecommendationEngine.answerOrdered(allowed, goals: a.goals, preferredCuisines: a.cuisines,
                                                         nutrition: nutrition)
        return ordered.prefix(limit).map { r in
            var reasons: [String] = []
            if let chip = a.eating?.chip { reasons.append(chip) }
            if let id = RecommendationEngine.cuisineIds(for: r).first(where: { a.cuisines.contains($0) }),
               let label = RecommendationEngine.cuisines.first(where: { $0.id == id })?.label {
                reasons.append(label)
            }
            let minutes = RecipeSearch.totalMinutes(r)
            if a.goals.contains(.protein), let p = nutrition(r)?.proteinG, p >= 20 {
                reasons.append("\(Int(p.rounded())) g protein")
            } else if a.goals.contains(.healthier), let k = nutrition(r)?.calories, k > 0, k < 500 {
                reasons.append("\(Int(k.rounded())) kcal")
            } else if minutes > 0, minutes <= 30 {
                reasons.append("Quick")
            }
            if reasons.count < 3, let allergen = Allergen.allCases.first(where: { a.allergens.contains($0) }) {
                reasons.append("No \(allergen.title.lowercased())")
            }
            return (r, Array(reasons.prefix(3)))
        }
    }
    /// recipeId → short "why you're seeing this" reason, when there's a real personalized signal.
    private(set) var suggestionReasons: [String: String] = [:]
    /// Cuisine ids picked at onboarding — seed the feed so it's personal before any behavior exists.
    private(set) var preferredCuisines: Set<String> = [] { didSet { persist(Array(preferredCuisines), "preferred_cuisines.json") } }

    /// Set by onboarding when the user chooses to import their first reel; MainTabView opens the
    /// import sheet in response, then clears it.
    var pendingImportRequest = false
    /// Set by the "Write from scratch" home-screen widget tile (cravecircle://new) → open a blank editor.
    var pendingNewRecipe = false
    /// Set by the "Write to CEO" app-icon quick action → open the feedback form.
    var pendingFeedback = false

    /// Pull server-side onboarding answers into the local recommender inputs. Called after the
    /// profile is fetched on sign-in so a fresh install on a new device inherits the user's
    /// cuisines/goals immediately instead of starting cold.
    func hydrateOnboardingAnswersFromProfile() {
        guard let p = currentUser else { return }
        if !p.preferredCuisines.isEmpty { preferredCuisines = Set(p.preferredCuisines) }
        if !p.goals.isEmpty             { onboardingGoalsRaw = p.goals.sorted().joined(separator: ",") }
        if !p.recipeSources.isEmpty     { onboardingSourcesRaw = p.recipeSources.sorted().joined(separator: ",") }
    }

    private let maxPendingInteractions = 200
    private let maxInteractionHistory = 500

    func logInteraction(recipeId: String, eventType: String, durationSeconds: Int? = nil) {
        let event = InteractionEvent(
            id: UUID().uuidString,
            recipeId: recipeId,
            eventType: eventType,
            durationSeconds: durationSeconds,
            timestamp: Date()
        )
        pendingInteractions.append(event)
        if pendingInteractions.count > maxPendingInteractions {
            pendingInteractions.removeFirst(pendingInteractions.count - maxPendingInteractions)
        }
        interactionHistory.append(event)
        if interactionHistory.count > maxInteractionHistory {
            interactionHistory.removeFirst(interactionHistory.count - maxInteractionHistory)
        }

        if eventType == "cook" { cancelCookNudge(recipeId: recipeId) }
        if eventType == "view" { maybeOfferNPS() }

        if pendingInteractions.count >= 10 {
            flushTelemetry()
        }
    }

    func flushTelemetry() {
        guard !pendingInteractions.isEmpty else { return }
        let toSend = pendingInteractions

        Task {
            // POST to Supabase; only clear the queue on a confirmed success so a failed or
            // unauthenticated send never drops data — events stay queued (capped above) for later.
            let didSend = await supabase.logInteractions(toSend)
            if didSend {
                await MainActor.run {
                    self.pendingInteractions.removeAll { sent in toSend.contains { $0.id == sent.id } }
                }
            }
        }
    }

    /// The Discovery reel: personalized suggestions (viewed and owned ids excluded, same as before)
    /// mixed with Home's library — owned or saved — then shuffled. Owned library cards stay in
    /// the mix after a view so that exclusion can't empty Discover of recipes the user already has.
    func discoveryReel() -> [Recipe] {
        let seen = Set(interactionHistory.filter { $0.eventType == "view" }.map(\.recipeId))
        let rejected = Set(interactionHistory.filter { $0.eventType == "not_interested" }.map(\.recipeId))
        let own = Set(recipes.filter { isOwner(of: $0) }.map(\.id))
        let excluded = seen.union(own).union(rejected)
        var picks = RecommendationEngine.suggestions(
            from: recipes,
            history: interactionHistory,
            excluding: excluded,
            preferredCuisines: preferredCuisines,
            limit: recipes.count   // every unseen dish, favourite cuisines first; never a short reel
        )
        if picks.isEmpty {
            // Seen everything the recommender would pick — show the rest (unseen first).
            let unseen = recipes.filter { !own.contains($0.id) && !seen.contains($0.id) }
            picks = unseen.isEmpty ? recipes.filter { !own.contains($0.id) } : unseen
        }
        // Time-aware re-order: whatever the user could cook RIGHT NOW floats to the top. Stable
        // sort so the recommender's ranking inside each bucket survives. Breakfast at 8am sees
        // breakfast recipes first; dinner at 7pm sees dinners first; after that, anything.
        let nowSlot = MealSlot.suggested(for: Date())
        picks = picks.enumerated().sorted {
            let a = $0.element.mealSlots.contains(nowSlot) ? 0 : 1
            let b = $1.element.mealSlots.contains(nowSlot) ? 0 : 1
            return a == b ? $0.offset < $1.offset : a < b
        }.map(\.element)
        let library = recipes.filter { (isOwner(of: $0) || isSaved(recipeId: $0.id)) && !rejected.contains($0.id) }
        return DiscoveryReelRefresh.mixedReel(
            library: library,
            suggestions: picks,
            ownedIDs: own,
            viewedIDs: seen
        ).filter { !CommunitySafety.shared.hides($0) }   // never someone you blocked
    }

    /// Personalized suggestions. Prefers the server RPC (cross-user, dwell-weighted) when signed in;
    /// falls back to the on-device recommender when there's no session, the server is unreachable,
    /// or the server has nothing yet (e.g. recipes not synced) — so the feed is never empty.
    /// Picks are saved with a fingerprint of what the user has done. Same fingerprint → same
    /// picks (across refreshes and relaunches); real activity changes it and re-ranks.
    private struct SuggestionSnapshot: Codable {
        var signature: String
        var recipes: [Recipe]
    }
    private var suggestionSnapshot: SuggestionSnapshot?

    private var activitySignature: String {
        let lastEvent = interactionHistory.last?.id ?? "-"
        let healthSig = [
            healthProfile.diets.map(\.rawValue).sorted().joined(separator: ","),
            healthProfile.allergens.map(\.rawValue).sorted().joined(separator: ","),
            healthProfile.faith.map(\.rawValue).sorted().joined(separator: ","),
            healthProfile.intolerances.map(\.rawValue).sorted().joined(separator: ","),
            healthProfile.conditions.map(\.rawValue).sorted().joined(separator: ","),
            healthProfile.customAvoid.sorted().joined(separator: ",")
        ].joined(separator: ";")
        return [lastEvent, "\(interactionHistory.count)", "\(likedRecipeIds.count)", "\(savedRecipeIds.count)",
                "\(followedCreators.count)", "\(recipes.count)", preferredCuisines.sorted().joined(separator: ","),
                healthSig]
            .joined(separator: "|")
    }

    func fetchSuggestedFeed(force: Bool = false) async {
        let signature = activitySignature
        if !force, let snapshot = suggestionSnapshot, snapshot.signature == signature, !snapshot.recipes.isEmpty {
            if suggestedRecipes.isEmpty { setSuggestions(snapshot.recipes) }
            return
        }
        let performanceStart = PerformanceDiagnostics.start()
        defer { PerformanceDiagnostics.record("Suggestion feed", since: performanceStart) }
        let healthExcluded = Set(recipes.filter { healthFlags(for: $0).contains(where: \.hard) }.map(\.id))
        let excluded = Set(recipes.filter { isOwner(of: $0) || isSaved(recipeId: $0.id) }.map(\.id))
            .union(healthExcluded)
        let rankingStart = PerformanceDiagnostics.start()
        let local = RecommendationEngine.suggestions(
            from: recipes,
            history: interactionHistory,
            excluding: excluded,
            preferredCuisines: preferredCuisines,
            limit: Self.suggestionLimit
        )
        PerformanceDiagnostics.record("Local recommendation ranking", since: rankingStart)
        // Show on-device picks INSTANTLY (never wait on a slow/offline backend for first content)…
        if suggestedRecipes.isEmpty { setSuggestions(local) }
        // …then blend in the cross-user server feed when it responds. Blend, not replace: the
        // built-in catalog (incl. the Food.com seed recipes) only exists on the phone.
        let picks: [Recipe]
        if let rawRemote = await supabase.suggestedRecipes(limit: Self.suggestionLimit / 2), !rawRemote.isEmpty {
            let remote = rawRemote.filter { !healthFlags(for: $0).contains(where: \.hard) }
            picks = Self.interleave(remote, local, excluding: excluded, limit: Self.suggestionLimit)
        } else {
            picks = local
        }
        guard !picks.isEmpty else { return }
        setSuggestions(picks)
        suggestionSnapshot = SuggestionSnapshot(signature: signature, recipes: picks)
        persist(suggestionSnapshot, "suggested_feed.json")
    }

    /// 4 in the Suggested grid + the rest in the More picks rail.
    private static let suggestionLimit = 16

    /// Alternate server and on-device picks, skipping duplicates and excluded ids.
    private static func interleave(_ a: [Recipe], _ b: [Recipe], excluding: Set<String>, limit: Int) -> [Recipe] {
        var seen = excluding
        var out: [Recipe] = []
        for i in 0..<max(a.count, b.count) {
            for r in [a.indices.contains(i) ? a[i] : nil, b.indices.contains(i) ? b[i] : nil].compactMap({ $0 })
            where seen.insert(r.id).inserted {
                out.append(r)
            }
        }
        return Array(out.prefix(limit))
    }

    /// Publish a suggestions list + its per-item "why" reasons (behavior first, else onboarding cuisine).
    private func setSuggestions(_ list: [Recipe]) {
        let performanceStart = PerformanceDiagnostics.start()
        defer { PerformanceDiagnostics.record("Suggestion explanations", since: performanceStart) }
        suggestedRecipes = list
        // Each runs off the main thread once per recipe version; the feed re-orders as they land.
        for r in list { refreshAuthoritativeNutrition(for: r) }
        var reasons: [String: String] = [:]
        for r in list {
            if let why = RecommendationEngine.reason(for: r, history: interactionHistory, allRecipes: recipes) {
                reasons[r.id] = why
            } else if let why = RecommendationEngine.cuisineReason(for: r, preferredCuisines: preferredCuisines) {
                reasons[r.id] = why
            }
        }
        suggestionReasons = reasons
    }

    func cancelImport() {
        importTask?.cancel()
        importState = .idle
    }

    /// Call this on scenePhase == .active. Stamps the lifecycle timestamp (so the nudge scheduler
    /// can skip pinging an engaged user) and kicks off a background reschedule of today's local
    /// notifications. Safe to call every foreground — the scheduler wipes + rebuilds idempotently.
    func noteAppDidBecomeActive() {
        lastAppActiveAtRaw = Date().timeIntervalSinceReferenceDate
        // Back in the app after a while: renew the database pass before anything asks for it.
        if hasRealSession, SessionClock.needsRenewal(tokenStore.readAccessToken()) {
            Task { _ = await supabase.renewSession() }
        }
        Task { @MainActor in await rescheduleDailyNudges() }
    }

    /// Build the context the DailyNudgeScheduler needs from current state, then hand it off.
    /// Separated so callers can trigger it from debug menus or tests.
    @MainActor
    func rescheduleDailyNudges() async {
        guard appState == .signedIn, !isGuest else { return }
        let cal = Calendar.current
        let now = Date()
        let startOfToday = cal.startOfDay(for: now)
        let startOfTomorrow = cal.date(byAdding: .day, value: 1, to: startOfToday) ?? startOfToday
        let endOfTomorrow = cal.date(byAdding: .day, value: 1, to: startOfTomorrow) ?? startOfTomorrow

        func row(for meal: PlannedMeal) -> (Date, String, String, String)? {
            guard let r = recipes.first(where: { $0.id == meal.recipeId }) else { return nil }
            return (meal.when, meal.slot.displayName, r.title, r.id)
        }

        let todays = plannedMeals
            .filter { $0.when >= now && $0.when < startOfTomorrow }
            .sorted { $0.when < $1.when }
            .compactMap(row)
        let tomorrows = plannedMeals
            .filter { $0.when >= startOfTomorrow && $0.when < endOfTomorrow }
            .sorted { $0.when < $1.when }
            .compactMap(row)

        // Count imports the user never opened — a "view" interaction is cheap enough that any
        // real engagement writes one, so recipes without any view are the un-cooked pile.
        let viewed = Set(interactionHistory.filter { $0.eventType == "view" }.map(\.recipeId))
        let unCookedImports = recipes.filter {
            isOwner(of: $0) && $0.isImportedFromSocial && !viewed.contains($0.id)
        }.count

        let suggestedTitle = suggestedRecipes.first?.title

        let ctx = DailyNudgeScheduler.NudgeContext(
            now: now,
            lastAppActiveAt: lastAppActiveAt,
            plansToday: todays,
            plansTomorrow: tomorrows,
            savedCount: savedRecipeIds.count,
            unCookedImports: unCookedImports,
            suggestedTitle: suggestedTitle
        )
        await DailyNudgeScheduler.rescheduleDailyNudges(context: ctx)
        await rescheduleTargetReminder()
    }

    /// Pop the next queued URL and start importing it. Cancels any pending auto-dismiss timer.
    func startNextQueuedImport() {
        guard !importQueue.isEmpty else { return }
        let next = importQueue.removeFirst()
        queuePumpTask?.cancel()
        queuePumpTask = nil
        Task { await startImport(from: next) }
    }

    /// Called from `importState`'s didSet. Looks at the OLD → NEW transition and decides whether
    /// to pop the next queued import:
    ///   .done / .idle          → start next immediately
    ///   .failed                → keep the banner up for 15s so the user sees why, then auto-dismiss
    ///                            and start next. The user can also cancel to skip the wait.
    ///   .submitting / .polling → busy, do nothing
    private func pumpImportQueueIfIdle(after oldValue: ImportFlowState) {
        guard !importQueue.isEmpty else { return }
        switch importState {
        case .idle, .done:
            // Fire-and-forget — switching MainActor contexts without racing the didSet.
            queuePumpTask?.cancel()
            queuePumpTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self else { return }
                if self.importState == .idle || self.importState.isDone { self.startNextQueuedImport() }
            }
        case .failed:
            queuePumpTask?.cancel()
            queuePumpTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard let self, case .failed = self.importState else { return }
                self.importState = .idle   // auto-dismiss the failed banner
                // The .idle transition's didSet re-enters this pump and starts the next item.
            }
        case .submitting, .polling:
            return
        }
    }

    // MARK: - Live Activity (Dynamic Island + Lock Screen) for the import

    /// Start / update / end the "recipe cooking" Live Activity to mirror the import state. Driven by
    /// importState's didSet, so there's one source of truth.
    private func reflectImportInLiveActivity() {
        // Map ImportFlowState → the Live Activity stage.
        let stage: CookingImportAttributes.ContentState.Stage
        var recipeId: String? = nil
        var message: String? = nil
        switch importState {
        case .idle:
            showLiveActivity(nil); return
        case .submitting:
            stage = .downloading
        case .polling(_, let status):
            switch status {
            case .queued, .downloading, .preparing: stage = .downloading
            case .transcribing:         stage = .transcribing
            case .extracting:           stage = .extracting
            case .done:                 stage = .done
            case .error:                stage = .failed
            }
        case .done(let id):
            stage = .done; recipeId = id
        case .failed(let msg):
            stage = .failed; message = msg
        }

        let title = recipeId.flatMap { id in recipes.first { $0.id == id }?.title } ?? "New recipe"
        showLiveActivity(CookingImportAttributes.ContentState(
            stage: stage, recipeTitle: title, recipeId: recipeId,
            estimatedEnd: Date().addingTimeInterval(45), message: message))
    }

    /// Off the main thread, each change after the one before it.
    private func showLiveActivity(_ content: CookingImportAttributes.ContentState?) {
        let previous = liveActivityTask
        liveActivityTask = Task.detached(priority: .utility) {
            await previous?.value
            await ImportLiveActivity.shared.show(content)
        }
    }

    private func beginPolling(jobId: String) {
        importTask?.cancel()
        importTask = Task { [weak self] in
            guard let self else { return }
            var attempts = 0
            var consecutiveErrors = 0
            // ~6 min at 3s. Hindi / long reels transcribe slowly (60s chunks, CPU whisper), so the
            // old 2-min cap quit while the server was still working. A truly stuck job still fails.
            let maxAttempts = 120
            // Don't kill the whole import on one flaky poll — network blips are common over a 6-min
            // job. Only give up after several poll requests fail in a row.
            let maxConsecutiveErrors = 6
            while !Task.isCancelled {
                if attempts >= maxAttempts {
                    await MainActor.run {
                        self.importState = .failed(message: "This import is taking too long. Try again, or import a video from your phone instead.")
                    }
                    return
                }
                attempts += 1
                do {
                    let job = try await self.apiClient.fetchImportJob(jobId: jobId)

                    await MainActor.run {
                        self.importState = .polling(jobId: jobId, status: job.status)
                    }
                    if job.status == .done, let recipeId = job.recipeId {
                        var recipe = RecipeFinish.finish(try await self.apiClient.fetchRecipe(id: recipeId), servingsKnown: true)
                        if let myId = self.currentUser?.id, !myId.isEmpty {
                            recipe = Recipe(
                                id: recipe.id,
                                ownerId: myId,
                                title: recipe.title,
                                description: recipe.description,
                                prepTime: recipe.prepTime,
                                cookTime: recipe.cookTime,
                                servings: recipe.servings,
                                ingredients: recipe.ingredients,
                                directions: recipe.directions,
                                thumbnailUrl: recipe.thumbnailUrl,
                                ownerUsername: recipe.ownerUsername,
                                sourceLanguage: recipe.sourceLanguage,
                                nutrition: recipe.nutrition,
                                sourceUrl: recipe.sourceUrl
                            )
                        }
                        // Server-imported recipes can come back in the source language (its own
                        // translation is best-effort). Ensure the user's chosen Recipe Language on the
                        // app side too — no-op if the server already delivered it in the target.
                        recipe = await self.translateToPreferredLanguage(recipe)
                        if recipe.sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                            recipe.sourceUrl = "cravecircle://import/share/\(recipe.id)"
                        }
                        recipe.visibility = .followers
                        recipe = await self.storeCoverLocally(recipe)
                        await MainActor.run {
                            if let index = self.recipes.firstIndex(where: { $0.id == recipe.id }) {
                                self.recipes[index] = recipe
                            } else {
                                self.recipes.insert(recipe, at: 0)
                            }
                            // Do NOT auto-set selectedRecipe here. It causes a presentation conflict
                            // if the ImportProgressScreen sheet is currently active. Let the user
                            // explicitly tap "View" or "Open recipe" to select it.
                            self.importState = .done(recipeId: recipeId)
                            self.notifyImportDone(recipeId: recipeId, recipeTitle: recipe.title)
                        }
                        return
                    } else if job.status == .error {
                        await MainActor.run {
                            self.importState = .failed(message: job.errorMessage ?? "Import failed. Try another link.")
                        }
                        return
                    }

                    // Reset errors since we successfully polled a non-terminal status
                    consecutiveErrors = 0
                } catch {
                    consecutiveErrors += 1
                    // Tolerate transient blips; only fail after several in a row.
                    if consecutiveErrors >= maxConsecutiveErrors {
                        await MainActor.run {
                            self.importState = .failed(message: self.friendlyImportError(error))
                        }
                        return
                    }
                }

                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func fallbackUser(email: String? = nil) -> UserProfile {
        let base = email?.split(separator: "@").first.map(String.init) ?? "chef"
        return UserProfile(id: "local-\(base)", username: "@\(base)", fullName: "Local Profile", avatarUrl: nil)
    }

    /// Set of recipe ids we've already fired the "Recipe Ready!" alert for. Belt-and-braces on
    /// top of the stable identifier below — if two paths race to the alert before UNUserNotification-
    /// Center has had a chance to dedupe, this still blocks the second one.
    private var importDoneNotified: Set<String> = []

    /// Fires the "Recipe Ready!" tray alert. Prior build used `UUID().uuidString` as the request
    /// identifier, so if the client-side state transition AND the server poll both fired the
    /// alert for the same import, iOS treated them as two separate notifications instead of
    /// deduping (the user saw two "Recipe Ready" messages for one import). Fix:
    ///   1. Stable identifier `import-done-<recipeId>` so iOS REPLACES a pending/delivered
    ///      request with the same id instead of appending a second.
    ///   2. In-memory `importDoneNotified` set as a secondary guard — if two callers race us
    ///      before iOS registers the first add, we still skip the second.
    private func notifyImportDone(recipeId: String, recipeTitle: String) {
        guard !importDoneNotified.contains(recipeId) else { return }
        importDoneNotified.insert(recipeId)
        if isGuest || !hasRealSession { GuestImportAllowance.recordImport() }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            if granted {
                let content = UNMutableNotificationContent()
                content.title = "Recipe ready"
                content.body = "\(recipeTitle) is in your kitchen. Tap to open."
                content.sound = .default
                content.userInfo = ["recipe_id": recipeId]   // tapping it opens this recipe
                let request = UNNotificationRequest(
                    identifier: "import-done-\(recipeId)",
                    content: content,
                    trigger: nil
                )
                UNUserNotificationCenter.current().add(request)
            }
        }
    }

    // MARK: - Feedback / Admin

    /// Legacy call still used by the existing CEO-letter form. We map `type` onto the new
    /// Supabase `user_feedback` table and store the message in `text`, so existing UI keeps
    /// working while the new admin inbox reads from one source of truth.
    func submitFeedback(type: String, content: String, email: String? = nil, handle: String? = nil) async throws {
        var context: [String: String] = ["source": type]
        if let email, !email.isEmpty { context["email"] = email }
        if let handle, !handle.isEmpty { context["handle"] = handle }
        let ok = await supabase.submitUserFeedback(kind: "freeform", rating: nil, text: content, context: context)
        if !ok { throw APIError.serverError("Couldn't save feedback. Try again.") }
    }

    /// Contextual micro-prompt after a successful import — 1 (bad) to 5 (loved it). Rate-limited
    /// at the call site so a user isn't nagged every single reel.
    func submitImportFeedback(rating: Int, text: String?, recipeId: String?) async -> Bool {
        var context: [String: String] = [:]
        if let recipeId { context["recipe_id"] = recipeId }
        return await supabase.submitUserFeedback(kind: "import", rating: rating, text: text, context: context)
    }

    /// Admin-only: list open feedback for the triage inbox. Nil status returns everything.
    func loadAdminFeedback(status: String? = nil) async -> [UserFeedbackRow] {
        guard isAdmin else { return [] }
        return await supabase.listFeedback(status: status)
    }

    func markFeedbackStatus(id: String, status: String) async -> Bool {
        guard isAdmin else { return false }
        return await supabase.updateFeedbackStatus(id: id, status: status)
    }

    /// Legacy: the existing AdminRecipeReportsScreen still reads from the APIClient feedback
    /// endpoint for `recipe_report` rows. Kept as-is so that screen keeps working; the new
    /// Supabase feedback inbox lives alongside.
    func fetchRecipeReports() async throws -> [AdminFeedback] {
        guard isAdmin else { return [] }
        let rows = try await apiClient.fetchFeedback()
        return rows.filter { $0.type == "recipe_report" }
    }
}

enum ImportFlowState: Equatable {
    case idle
    case submitting
    case polling(jobId: String, status: ImportStatus)
    case done(recipeId: String)
    case failed(message: String)

    /// An import is running, so a new link has to wait. A finished or failed one only has its
    /// message on screen: counting that as busy left the next shared link in a queue that nothing
    /// ever started (2026-12-21).
    var isBusy: Bool {
        switch self {
        case .submitting, .polling: return true
        case .idle, .done, .failed: return false
        }
    }
    var isDone: Bool { if case .done = self { return true }; return false }
    var isFailed: Bool { if case .failed = self { return true }; return false }
}
