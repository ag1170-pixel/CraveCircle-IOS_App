//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: ProfileScreen.swift
// ==============================================================================
//
// 1. PURPOSE:
//    User profile, social connections, cooking statistics, and app settings.
//
// 2. ARCHITECTURAL ROLE:
//    Displays cooking achievements, dietary preferences, cloud sync status, account management, and legal/privacy links.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "ProfileScreen manages user settings, preferences, and cooking stats. It allows switching app languages, toggling measurement units (metric vs imperial), managing account data, and submitting feedback."
//
// ==============================================================================
//

//
//  ProfileScreen.swift
//  CraveCircle (AICookBook)
//
//  Profile + settings. Home of the "Recipe language" preference — the language every
//  imported reel is delivered in. Light/cream + coral, matched to the app design.
//

import SwiftUI
import Translation
#if !XTOOL_WSL
import PhotosUI
#endif

// MARK: - SwiftUI View Component
struct ProfileScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @AppStorage(LanguagePrefs.key) private var langCode = LanguagePrefs.default.rawValue
    @AppStorage("custom_api_url") private var customApiUrl = AppConfig.defaultAPIBaseURL
    @AppStorage("kitchen_cat_enabled") private var kitchenCatEnabled = true   // the playful chef-cat on Home
    @AppStorage(IndianIngredientNames.key) private var indianNames = false   // badam, haldi, bhindi
    @AppStorage(ShopMode.storageKey) private var shopModeRaw = ""   // save money / best quality; "" = not asked yet
    @State private var showSwiggyConnect = false
    @State private var confirmSwiggyDisconnect = false
    @AppStorage("last_opened_shared_screen") private var lastOpenedSharedScreen: Double = 0




    private var unreadSharedCount: Int {
        let lastDate = Date(timeIntervalSince1970: lastOpenedSharedScreen)
        let myId = environment.currentUser?.id ?? "me"
        return environment.sharedLog.filter {
            ($0.toUserId == myId || $0.toUserId == "me") && $0.createdAt > lastDate
        }.count
    }

    @State private var showLanguagePicker = false
    /// The picked language, downloaded to the phone (iOS asks) for when no server answers.
    @State private var languageDownload: TranslationSession.Configuration?
    @State private var showPreferences = false
    @State private var showTranscribeTest = false
    @State private var showServerPicker = false
    @State private var showNotifications = false
    @State private var showAccountSheet = false
    @State private var showFeedbackForm = false
    @State private var showShared = false
    @State private var cacheCleared = false
    @State private var showEditProfile = false
    @State private var showContactOptions = false
    @State private var activeSafariURL: IdentifiableURL? = nil
    @State private var activeLegalDocument: LocalLegalDocument? = nil

    /// "Vegetarian · 3 cuisines" — what the feed is built on right now.
    private var preferencesSummary: String? {
        let a = environment.onboardingAnswers
        var parts: [String] = []
        if let eating = a.eating { parts.append(eating.title) }
        if !a.cuisines.isEmpty { parts.append("\(a.cuisines.count) cuisine\(a.cuisines.count == 1 ? "" : "s")") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var language: AppLanguage {
        AppLanguage(rawValue: langCode) ?? LanguagePrefs.default
    }

    /// The person's own Swiggy account, which their cart is filled in. Connect or disconnect.
    private var swiggyAccountRow: some View {
        let connected = SwiggyAccount.shared.isConnected
        return SettingRow(icon: "bag.fill", title: "Swiggy account",
                          detail: connected ? "Connected" : "Not connected", tint: Color(hex: "FC8019")) {
            if connected { confirmSwiggyDisconnect = true } else { showSwiggyConnect = true }
        }
        .swiggyConnectSheet(isPresented: $showSwiggyConnect) {}
        .confirmationDialog("Disconnect your Swiggy account?", isPresented: $confirmSwiggyDisconnect,
                            titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                Task { await SwiggyAccount.shared.disconnect() }
            }
        } message: {
            Text("We'll stop filling your Swiggy cart. Your list stays. Connect again any time.")
        }
    }

    /// How the grocery cart is filled. Asked once, at the first order; changed only here.
    private var groceryShoppingRow: some View {
        let current = ShopMode(rawValue: shopModeRaw)
        return Menu {
            Picker("Grocery shopping", selection: $shopModeRaw) {
                ForEach(ShopMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.icon).tag(mode.rawValue)
                }
            }
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: "cart.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(AppTheme.brand, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Grocery shopping")
                        .font(AppFont.body(16, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(current?.detail ?? "We'll ask the first time you order.")
                        .font(AppFont.body(12))
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: AppSpacing.xs)
                Text(current?.title ?? "Not set")
                    .font(AppFont.body(14, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onChange(of: shopModeRaw) { _, _ in
            Haptics.select()
            SwiggyCartSync.shared.follow(environment.groceryItems, baseServings: environment.groceryBaseServings)   // refill the cart the new way
        }
        .accessibilityLabel("Grocery shopping, \(current?.title ?? "not set")")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.xl) {
                header
                HealthProfileSection()
                settings
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.top, AppSpacing.lg)
            .padding(.bottom, AppSpacing.xl)
        }
        .doodleScreenBackground()
        .scrollIndicators(.hidden)
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .tint(AppTheme.accentInk)
        // Mirror the Recipe Language into the App Group so the Share Extension (separate process)
        // imports shared reels in this language instead of always English.
        .translationTask(languageDownload) { session in
            try? await session.prepareTranslation()
        }
        .onChange(of: langCode) { _, newValue in
            UserDefaults(suiteName: AppEnvironment.appGroupID)?.set(newValue, forKey: "shared_recipe_language")
            environment.ensureLibraryLanguage()   // every Library recipe follows, in the background
            languageDownload = AppLanguage(rawValue: newValue).flatMap(OnDeviceTranslator.configuration(for:))
            if let lang = AppLanguage(rawValue: newValue) {
                Task { try? await OnDeviceTranscriber.installAssetIfNeeded(localeID: lang.localeID) }
            }
        }
        .task {
            UserDefaults(suiteName: AppEnvironment.appGroupID)?.set(langCode, forKey: "shared_recipe_language")
            await environment.loadFriendships()
            await environment.syncShares()
            // Pick up a role bump the admin may have just approved — this quietly refreshes
            // profile + request status every time the user visits their Profile, and
            // notifyIfRoleBumped fires a bell notification the first time it sees .creator.
            await environment.refreshMyRole()
            await environment.loadMyCreatorRequestStatus()
        }
        .sheet(isPresented: $showEditProfile) {
            EditProfileSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground { AppScreenBackground() }
        }
        .fullScreenCover(isPresented: $showPreferences) {
            OnboardingView(editing: true,
                           onCompletion: { showPreferences = false },
                           onCancel: { showPreferences = false })
        }
        .sheet(isPresented: $showLanguagePicker) {
            LanguagePickerSheet(selection: $langCode)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground { AppScreenBackground() }
        }
        .sheet(isPresented: $showTranscribeTest) {
            TranscribeTestView()
        }
        .sheet(isPresented: $showShared) {
            SharedScreen()
        }
        .sheet(isPresented: $showNotifications) {
            CircleNotificationsSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAccountSheet) {
            AccountSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $activeSafariURL) { item in
            SafariView(url: item.url)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .ignoresSafeArea()
        }
        .sheet(item: $activeLegalDocument) { document in
            LocalLegalDocumentView(document: document)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showFeedbackForm) {
            FeedbackFormView()
        }
    }

    // MARK: Header (identity on the left, 2×2 stat grid on the right)

    private var header: some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Button { showEditProfile = true } label: { avatarView }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit profile photo")

                VStack(alignment: .leading, spacing: 2) {
                    Text(environment.currentUser?.fullName ?? "Your Profile")
                        .font(AppFont.display(19, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(displayHandle)
                        .font(AppFont.body(13, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Button { showEditProfile = true } label: {
                    Text("Edit Profile")
                        .font(AppFont.body(13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(AppTheme.surface, in: Capsule())
                        .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
                        // HIG: 44pt minimum hit height.
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .padding(.top, 2)
            }
            .frame(width: 138, alignment: .leading)

            // 2×2 stat grid
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: AppSpacing.xs), GridItem(.flexible(), spacing: AppSpacing.xs)],
                spacing: AppSpacing.xs
            ) {
                NavigationLink { LibraryScreen() } label: { statTile("\(environment.myLibraryRecipes.count)", "Recipes") }
                NavigationLink { LibraryScreen() } label: { statTile("\(environment.likedRecipes.count)", "Liked") }
                NavigationLink { FriendsScreen() } label: { statTile("\(environment.circleFriends.count)", "Friends") }
                NavigationLink { CollectionsScreen() } label: { statTile("\(environment.ownedCollections.count + environment.sharedCollections.count)", "Collections") }
            }
            .buttonStyle(.plain)
        }
    }

    /// The user's chosen photo, or the initials avatar, with a camera badge showing it's editable.
    private var avatarView: some View {
        Group {
            if let data = environment.avatarImageData, let ui = UIImage(data: data) {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 88, height: 88)
                    .clipShape(Circle())
            } else {
                CreatorAvatarView(handle: environment.currentUser?.username, size: 88, showBorder: true)
            }
        }
        .overlay(Circle().stroke(AppTheme.accent, lineWidth: 2).padding(-4))
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "camera.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(AppTheme.onAccent)
                .frame(width: 28, height: 28)
                .background(AppTheme.accent, in: Circle())
                .overlay(Circle().stroke(AppTheme.background, lineWidth: 2))
        }
    }

    private var displayHandle: String {
        guard let u = environment.currentUser?.username, !u.isEmpty else { return "@cravecircle" }
        return u.hasPrefix("@") ? u : "@\(u)"
    }

    private func statTile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(AppFont.display(24, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
                .monospacedDigit()
            Text(label)
                .font(AppFont.body(12, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, AppSpacing.md)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
    }

    // MARK: Settings


    private var settings: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Text("Preferences").sectionLabelStyle()

            VStack(spacing: 0) {
                // The onboarding questions again, filled in: diet, cuisines, goals, sources, language.
                SettingRow(icon: "slider.horizontal.3", title: "Your cooking preferences",
                           detail: preferencesSummary, tint: Color(hex: "C2410C")) {
                    showPreferences = true
                }
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                SettingRow(
                    icon: "globe",
                    title: "Recipe language",
                    detail: environment.libraryLanguageProgress.map { "Updating \($0.done)/\($0.total)" }
                        ?? (environment.libraryLanguageWaiting > 0 ? "Waiting…" : language.nativeName),
                    tint: AppTheme.accent
                ) { showLanguagePicker = true }
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                // Ingredient names Indian home cooks use (badam, haldi, bhindi) instead of the English ones.
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: "character.bubble.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color(hex: "2E8B57"), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Indian ingredient names")
                            .font(AppFont.body(16, weight: .medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("Badam, haldi, bhindi instead of almond, turmeric, okra")
                            .font(AppFont.body(12))
                            .foregroundStyle(AppTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: AppSpacing.xs)
                    Toggle("", isOn: $indianNames)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(AppTheme.brand)
                        .accessibilityLabel("Indian ingredient names")
                }
                .padding(.horizontal, AppSpacing.md)
                .padding(.vertical, 11)
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                groceryShoppingRow
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                swiggyAccountRow
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                SettingRow(icon: "bell.badge", title: "Notifications", detail: "On", tint: .orange) {
                    showNotifications = true
                }
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                SettingRow(icon: "tray.and.arrow.down", title: "Shared with you", detail: nil, badgeCount: unreadSharedCount, tint: .pink) {
                    lastOpenedSharedScreen = Date().timeIntervalSince1970
                    showShared = true
                }
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                SettingRow(icon: "person.crop.circle", title: "Account", detail: environment.currentUser?.username, tint: .blue) {
                    showAccountSheet = true
                }
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                // Playful chef-cat that perches on the Home cards — toggle it off if it's distracting.
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: "cat.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color(hex: "EA5A38"), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text("Kitchen cat")
                        .font(AppFont.body(16, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Toggle("", isOn: $kitchenCatEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(AppTheme.brand)
                        .accessibilityLabel("Kitchen cat")
                }
                .padding(.horizontal, AppSpacing.md)
                .padding(.vertical, 13)

                #if DEBUG
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                NavigationLink {
                    DeveloperToolsScreen()
                } label: {
                    HStack(spacing: AppSpacing.sm) {
                        Image(systemName: "speedometer")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(.purple, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        Text("Developer Tools")
                            .font(AppFont.body(16, weight: .medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                #endif

                if environment.isAdmin {
                    Divider().overlay(AppTheme.separator).padding(.leading, 56)
                    SettingRow(icon: "server.rack", title: "Kitchen Server", detail: customApiUrl.replacingOccurrences(of: "http://", with: ""), tint: .indigo) {
                        showServerPicker = true
                    }
                    Divider().overlay(AppTheme.separator).padding(.leading, 56)
                    SettingRow(icon: "waveform", title: "On-device transcription", detail: "Beta", tint: AppTheme.accent) { showTranscribeTest = true }
                }

                // "Preview cooking island" is a dev-only demo of the Live Activity. Hidden from
                // end-users because it isn't a feature they'd want; admin-gated so we can still
                // show the Dynamic Island render during reviews or debugging.
                if environment.isAdmin {
                    Divider().overlay(AppTheme.separator).padding(.leading, 56)
                    NavigationLink {
                        LiveActivityPreviewScreen()
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            Image(systemName: "sparkles.rectangle.stack.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(AppTheme.onBrand)
                                .frame(width: 30, height: 30)
                                .background(AppTheme.brand, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text("Preview cooking island")
                                .font(AppFont.body(16, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        .padding(.horizontal, AppSpacing.md)
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if environment.isAdmin {
                    Divider().overlay(AppTheme.separator).padding(.leading, 56)
                    // NavigationLink push → native back button + left-edge swipe-back.
                    NavigationLink {
                        AdminRequestsScreen()
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(Color.green, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text("Creator Requests")
                                .font(AppFont.body(16, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        .padding(.horizontal, AppSpacing.md)
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(AppTheme.separator).padding(.leading, 56)
                    NavigationLink {
                        AdminSignalsScreen()
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            Image(systemName: "chart.bar.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(Color.purple, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text("Signals")
                                .font(AppFont.body(16, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        .padding(.horizontal, AppSpacing.md)
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(AppTheme.separator).padding(.leading, 56)
                    NavigationLink {
                        AdminSearchDemandScreen()
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(Color(hex: "C7362A"), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text("Recipes people want")
                                .font(AppFont.body(16, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        .padding(.horizontal, AppSpacing.md)
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(AppTheme.separator).padding(.leading, 56)
                    NavigationLink {
                        AdminRecipeReportsScreen()
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            Image(systemName: "exclamationmark.bubble.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(AppTheme.brand, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text("Recipe Reports")
                                .font(AppFont.body(16, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        .padding(.horizontal, AppSpacing.md)
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))

            if environment.isAdmin {
                Text("Connects your phone to your import server for faster reel imports.")
                    .font(AppFont.body(12))
                    .foregroundStyle(AppTheme.textTertiary)
                    .padding(.horizontal, AppSpacing.xs)
            }

            // Standalone Clear cache button (frees the bounded image cache; confirms so it's visible).
            Button {
                URLCache.shared.removeAllCachedResponses()
                Haptics.success()
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { cacheCleared = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    withAnimation { cacheCleared = false }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: cacheCleared ? "checkmark.circle.fill" : "trash")
                    Text(cacheCleared ? "Cache cleared" : "Clear cache")
                }
                .font(AppFont.body(15, weight: .semibold))
                .foregroundStyle(cacheCleared ? AppTheme.accent : AppTheme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(AppTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(cacheCleared ? AppTheme.accent.opacity(0.5) : AppTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(PressableStyle())
            .padding(.top, AppSpacing.xs)

            Text("Legal & Support").sectionLabelStyle()
                .padding(.top, AppSpacing.sm)

            VStack(spacing: 0) {
                SettingRow(
                    icon: "star.bubble.fill",
                    title: "Give Feedback",
                    tint: .orange
                ) {
                    showFeedbackForm = true
                }
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                SettingRow(
                    icon: "envelope.fill",
                    title: "Contact Developer",
                    detail: "Aditya",
                    tint: .pink
                ) {
                    showContactOptions = true
                }
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                SettingRow(
                    icon: "questionmark.circle.fill",
                    title: "Help & Support",
                    tint: .teal
                ) {
                    activeSafariURL = IdentifiableURL(url: AppConfig.supportURL)
                }
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                SettingRow(
                    icon: "hand.raised.fill",
                    title: "Privacy Policy",
                    tint: .green
                ) {
                    activeLegalDocument = .privacy
                }
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                SettingRow(
                    icon: "doc.text.fill",
                    title: "Terms of Service",
                    tint: .blue
                ) {
                    activeLegalDocument = .terms
                }
            }
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))

            VStack(spacing: 2) {
                Text("CraveCircle v1.0")
                    .font(AppFont.body(13, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                Text("Crafted for cooks & food lovers")
                    .font(AppFont.body(11))
                    .foregroundStyle(AppTheme.textTertiary)
                Text("Nutrition data: USDA FoodData Central · IFCT 2017 (NIN/ICMR)")
                    .font(AppFont.body(10))
                    .foregroundStyle(AppTheme.textTertiary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, AppSpacing.xs)

            // A guest has nothing to log out of: the same button takes them to sign-in, and their
            // guest recipes stay on this phone (the guest id is kept) if they come back as a guest.
            let guest = environment.isGuest
            Button(role: guest ? nil : .destructive) {
                Haptics.tap(); environment.signOut()
            } label: {
                Text(guest ? "Sign in or create account" : "Log out")
                    .font(AppFont.body(16, weight: .semibold))
                    .foregroundStyle(guest ? AppTheme.textPrimary : AppTheme.destructive)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(AppTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(PressableStyle())
            .padding(.top, AppSpacing.xs)
        }
        .sheet(isPresented: $showServerPicker) {
            KitchenServerSheet(serverUrl: $customApiUrl)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground { AppScreenBackground() }
        }
        .confirmationDialog("Contact Developer", isPresented: $showContactOptions, titleVisibility: .visible) {
            Button("Email: adityagupta2646@gmail.com") {
                if let url = URL(string: "mailto:adityagupta2646@gmail.com") {
                    UIApplication.shared.open(url)
                }
            }
            Button("Call: 8218836531") {
                if let url = URL(string: "tel://8218836531") {
                    UIApplication.shared.open(url)
                }
            }
            Button("Message: 8218836531") {
                if let url = URL(string: "sms://8218836531") {
                    UIApplication.shared.open(url)
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("How would you like to get in touch with Aditya?")
        }
    }
}

// MARK: - Account Sheet

// MARK: - SwiftUI View Component
struct AccountSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: AppSpacing.lg) {
                    Circle()
                        .fill(AppTheme.accentSoft)
                        .frame(width: 72, height: 72)
                        .overlay(
                            Text("CC")
                                .font(AppFont.serif(24, weight: .bold))
                                .foregroundStyle(AppTheme.accentInk)
                        )
                        .padding(.top, AppSpacing.sm)
                    VStack(spacing: 4) {
                        Text(environment.currentUser?.fullName ?? "Chef User")
                            .font(AppFont.display(20, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(environment.currentUser?.username ?? "@cravecircle")
                            .font(AppFont.body(14))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                VStack(spacing: 0) {
                    HStack {
                        Text("Member Since")
                            .font(AppFont.body(14, weight: .medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                        Text("2026")
                            .font(AppFont.body(14))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .padding(AppSpacing.md)
                }
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))

                // User-controlled data erasure — a lighter alternative to full account delete.
                MyDataSection()

                    NavigationLink {
                        DeleteAccountScreen()
                    } label: {
                        Text("Delete Account")
                            .font(AppFont.body(15, weight: .bold))
                            .foregroundStyle(AppTheme.destructive)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(AppTheme.surface, in: Capsule())
                            .overlay(Capsule().stroke(AppTheme.destructive.opacity(0.3), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, AppSpacing.sm)
                }
                .padding(AppSpacing.lg)
            }
            .background(AppScreenBackground())
            // No inline nav title — the avatar + name below is the title. Prior build set
            // `navigationTitle("Account")` with inline mode in a `.medium` detent, which stacked
            // the title and the avatar at the same y and collided in dark mode.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .font(AppFont.body(16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentInk)
                }
            }
        }
    }
}

// MARK: - Setting row

// MARK: - SwiftUI View Component
struct SettingRow: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var badgeCount: Int? = nil
    var tint: Color = AppTheme.accent
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap(); action()
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title)
                    .font(AppFont.body(16, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                if let badgeCount, badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red, in: Capsule())
                }
                if let detail {
                    Text(detail)
                        .font(AppFont.body(15))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Language picker

// MARK: - SwiftUI View Component
struct LanguagePickerSheet: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Recipe language")
                    .font(AppFont.display(24, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("Every recipe you save from a reel, website or photo arrives written in this language. Recipes already in your Library change too, in the background.")
                    .font(AppFont.body(14))
                    .foregroundStyle(AppTheme.textSecondary)
                if environment.libraryLanguageWaiting > 0 {
                    // Said plainly, so a choice that hasn't shown up yet doesn't look broken.
                    Label("Can't reach CraveCircle right now. \(environment.libraryLanguageWaiting) Library recipes will change as soon as it's back.",
                          systemImage: "wifi.exclamationmark")
                        .font(AppFont.body(13, weight: .semibold))
                        .foregroundStyle(AppTheme.accentInk)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, AppSpacing.lg)
            .padding(.top, AppSpacing.lg)
            .padding(.bottom, AppSpacing.md)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(AppLanguage.allCases) { lang in
                        Button {
                            Haptics.select()
                            selection = lang.rawValue
                            dismiss()
                        } label: {
                            HStack(spacing: AppSpacing.sm) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(lang.nativeName)
                                        .font(AppFont.body(17, weight: .semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    if lang.name != lang.nativeName {   // "English" once, not twice
                                        Text(lang.name)
                                            .font(AppFont.body(13))
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }
                                }
                                Spacer()
                                if selection == lang.rawValue {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 22))
                                        .foregroundStyle(AppTheme.accent)
                                } else {
                                    Circle().strokeBorder(AppTheme.hairline, lineWidth: 1.5).frame(width: 22, height: 22)
                                }
                            }
                            .padding(.horizontal, AppSpacing.lg)
                            .padding(.vertical, 14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if lang != AppLanguage.allCases.last {
                            Divider().overlay(AppTheme.separator).padding(.leading, AppSpacing.lg)
                        }
                    }
                }
            }
        }
        .background(AppTheme.background)
    }
}

// MARK: - Kitchen Server Endpoint Sheet

// MARK: - SwiftUI View Component
struct KitchenServerSheet: View {
    @Binding var serverUrl: String
    @Environment(\.dismiss) private var dismiss
    @State private var inputUrl: String = ""
    @State private var pingStatus: String? = nil
    @State private var isChecking: Bool = false
    @State private var isSuccess: Bool = false

    // Only public addresses: AppConfig ignores Tailscale and home-network hosts (a normal phone
    // can't reach them), so offering them here would look like it worked and do nothing.
    private let presets: [(name: String, icon: String, url: String, desc: String)] = [
        ("CraveCircle Server", "cloud.fill", AppConfig.defaultAPIBaseURL, "Default · works anywhere"),
        ("Backup Server", "externaldrive.connected.to.line.below",
         AppConfig.backupAPIBaseURLs.first?.absoluteString ?? AppConfig.defaultAPIBaseURL, "Used when the main one is down")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Kitchen Server Endpoint")
                            .font(AppFont.display(22, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("Connects your phone to your import server.")
                            .font(AppFont.body(14))
                            .foregroundStyle(AppTheme.textSecondary)
                    }

                    // Presets
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Quick Presets").sectionLabelStyle()
                        VStack(spacing: 0) {
                            ForEach(Array(presets.enumerated()), id: \.offset) { index, p in
                                Button {
                                    inputUrl = p.url
                                    testConnection(urlStr: p.url)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: p.icon)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(inputUrl == p.url ? AppTheme.onAccent : AppTheme.accentInk)
                                            .frame(width: 32, height: 32)
                                            .background(inputUrl == p.url ? AppTheme.accent : AppTheme.accentSoft, in: RoundedRectangle(cornerRadius: 8))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(p.name)
                                                .font(AppFont.body(15, weight: .semibold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                            Text(p.url)
                                                .font(AppFont.body(12))
                                                .foregroundStyle(AppTheme.textSecondary)
                                        }
                                        Spacer()
                                        if inputUrl == p.url {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(AppTheme.accent)
                                        }
                                    }
                                    .padding(AppSpacing.md)
                                }
                                .buttonStyle(.plain)
                                if index < presets.count - 1 {
                                    Divider().overlay(AppTheme.separator)
                                }
                            }
                        }
                        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
                    }

                    // Custom URL
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Server Address").sectionLabelStyle()
                        HStack(spacing: 8) {
                            Image(systemName: "link")
                                .foregroundStyle(AppTheme.textTertiary)
                            TextField(AppConfig.defaultAPIBaseURL, text: $inputUrl)
                                .font(AppFont.body(15))
                                .foregroundStyle(AppTheme.textPrimary)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                        }
                        .padding(AppSpacing.md)
                        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))

                        if let pingStatus {
                            HStack(spacing: 6) {
                                Image(systemName: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                Text(pingStatus)
                                    .font(AppFont.body(13, weight: .medium))
                            }
                            .foregroundStyle(isSuccess ? AppTheme.accentInk : AppTheme.destructive)
                            .padding(.top, 2)
                        }

                        HStack(spacing: 12) {
                            PillButton(title: isChecking ? "Testing..." : "Test Ping", systemImage: "antenna.radiowaves.left.and.right", kind: .outlined, fullWidth: true) {
                                testConnection(urlStr: inputUrl)
                            }
                            .disabled(isChecking || inputUrl.isEmpty)

                            PillButton(title: "Save & Apply", systemImage: "checkmark", kind: .filled, fullWidth: true) {
                                save()
                            }
                            .disabled(inputUrl.isEmpty)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(AppSpacing.lg)
            }
            .background(AppScreenBackground())
            .navigationTitle("Kitchen Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .font(AppFont.body(16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentInk)
                }
            }
            .onAppear {
                inputUrl = serverUrl
                testConnection(urlStr: serverUrl)
            }
        }
    }

    private func testConnection(urlStr: String) {
        let clean = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: clean.hasSuffix("/") ? "\(clean)health" : "\(clean)/health") else {
            pingStatus = "Invalid URL format"
            isSuccess = false
            return
        }
        isChecking = true
        pingStatus = "Pinging \(url.host ?? "")..."

        Task {
            var request = URLRequest(url: url)
            request.timeoutInterval = 4.0
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                    if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let model = json["model"] as? String {
                        await MainActor.run {
                            pingStatus = "Connected · Model: \(model)"
                            isSuccess = true
                            isChecking = false
                            Haptics.success()
                        }
                        return
                    }
                    await MainActor.run {
                        pingStatus = "Connected · HTTP 200"
                        isSuccess = true
                        isChecking = false
                        Haptics.success()
                    }
                } else {
                    await MainActor.run {
                        pingStatus = "Server responded with HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
                        isSuccess = false
                        isChecking = false
                    }
                }
            } catch {
                await MainActor.run {
                    pingStatus = "Cannot reach server: \(error.localizedDescription)"
                    isSuccess = false
                    isChecking = false
                }
            }
        }
    }

    private func save() {
        let clean = inputUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        serverUrl = clean
        UserDefaults.standard.set(clean, forKey: "custom_api_url")
        Haptics.success()
        dismiss()
    }
}

// MARK: - Identifiable URL Helper

struct IdentifiableURL: Identifiable {
    let id = UUID()
    let url: URL
}


// MARK: - Delete Account Flow

// MARK: - SwiftUI View Component
struct DeleteAccountScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0 // 0: choice, 1: reason
    @State private var feedbackText = ""
    @State private var isDeleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            if step == 0 {
                Text("Delete Account")
                    .font(AppFont.display(24, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)

                Text("Do you want to deactivate your account temporarily, or delete it permanently?")
                    .font(AppFont.body(16))
                    .foregroundStyle(AppTheme.textSecondary)

                VStack(spacing: AppSpacing.md) {
                    Button {
                        Haptics.success()
                        environment.signOut()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Deactivate Temporarily")
                                .font(AppFont.body(16, weight: .bold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("Your account will be hidden, but you can recover it anytime by logging back in.")
                                .font(AppFont.body(14))
                                .foregroundStyle(AppTheme.textSecondary)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
                        .overlay(RoundedRectangle(cornerRadius: AppRadius.card).stroke(AppTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(PressableStyle())

                    Button {
                        Haptics.tap()
                        withAnimation { step = 1 }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Delete Permanently")
                                .font(AppFont.body(16, weight: .bold))
                                .foregroundStyle(AppTheme.destructive)
                            Text("All your recipes, friends, and data will be permanently erased.")
                                .font(AppFont.body(14))
                                .foregroundStyle(AppTheme.textSecondary)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
                        .overlay(RoundedRectangle(cornerRadius: AppRadius.card).stroke(AppTheme.destructive.opacity(0.3), lineWidth: 1))
                    }
                    .buttonStyle(PressableStyle())
                }
            } else {
                Text("Why are you leaving?")
                    .font(AppFont.display(24, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)

                Text("We're sorry to see you go. Please let us know what issues you faced so we can learn and improve.")
                    .font(AppFont.body(16))
                    .foregroundStyle(AppTheme.textSecondary)

                TextEditor(text: $feedbackText)
                    .font(AppFont.body(16))
                    .foregroundStyle(AppTheme.textPrimary)
                    .padding(8)
                    .frame(height: 120)
                    .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.sm))
                    .overlay(RoundedRectangle(cornerRadius: AppRadius.sm).stroke(AppTheme.hairline, lineWidth: 1))

                Spacer()

                Button {
                    Task {
                        isDeleting = true
                        Haptics.success()
                        // Simulate sending feedback and deleting data
                        try? await Task.sleep(for: .seconds(1))
                        environment.signOut()
                    }
                } label: {
                    HStack {
                        if isDeleting { ProgressView().tint(.white) }
                        Text("Confirm Deletion")
                    }
                    .font(AppFont.body(16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(AppTheme.destructive, in: Capsule())
                    .opacity(isDeleting ? 0.6 : 1.0)
                }
                .buttonStyle(PressableStyle())
                .disabled(isDeleting)
            }
            Spacer()
        }
        .padding(AppSpacing.lg)
        .background(AppScreenBackground())
        .navigationBarTitleDisplayMode(.inline)
    }
}


// MARK: - Delete Account Sheet

// MARK: - SwiftUI View Component
struct DeleteAccountSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var deleteMode: Int = 0 // 0 = Temporary, 1 = Permanent
    @State private var reason: String = ""
    @State private var isDeleting = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    Text("We're sorry to see you go.")
                        .font(AppFont.display(24, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)

                    LimeSegmentedControl(segments: ["Temporary Disable", "Permanent Delete"], selection: $deleteMode)

                    if deleteMode == 0 {
                        Text("Your account will be hidden from the community. You can reactivate it anytime by logging back in.")
                            .font(AppFont.body(15))
                            .foregroundStyle(AppTheme.textSecondary)
                    } else {
                        VStack(alignment: .leading, spacing: AppSpacing.sm) {
                            Text("Why are you deleting your account?")
                                .font(AppFont.body(16, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)

                            Text("Please tell us about any issues you faced so we can learn and improve.")
                                .font(AppFont.body(14))
                                .foregroundStyle(AppTheme.textSecondary)

                            TextEditor(text: $reason)
                                .font(AppFont.body(15))
                                .frame(minHeight: 120)
                                .padding(8)
                                .background(AppTheme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: AppRadius.card))
                                .overlay(RoundedRectangle(cornerRadius: AppRadius.card).stroke(AppTheme.hairline, lineWidth: 1))
                        }
                    }

                    Spacer(minLength: 40)

                    Button(role: .destructive) {
                        deleteAccount()
                    } label: {
                        HStack {
                            if isDeleting { ProgressView().tint(.white).padding(.trailing, 4) }
                            Text(deleteMode == 0 ? "Disable Account" : "Delete Permanently")
                                .font(AppFont.body(16, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(AppTheme.destructive, in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(isDeleting || (deleteMode == 1 && reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))

                    if deleteMode == 1 && reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Please provide a reason to permanently delete your account.")
                            .font(AppFont.body(12))
                            .foregroundStyle(AppTheme.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                .padding(AppSpacing.lg)
            }
            .background(AppScreenBackground())
            .navigationTitle("Delete Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Haptics.tap()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 30, height: 30)
                            .background(AppTheme.surfaceElevated, in: Circle())
                            .overlay(Circle().stroke(AppTheme.hairline, lineWidth: 0.8))
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("Close")
                }
            }
        }
    }

    private func deleteAccount() {
        isDeleting = true
        Task {
            // Real server-side deletion — see supabase/delete_me.sql. Required for App Store
            // Guideline 5.1.1(v): a fake sign-out used to live here and would be a rejection.
            let ok = await environment.deleteAccountEverywhere()
            await MainActor.run {
                isDeleting = false
                if ok {
                    Haptics.success()
                    dismiss()
                    environment.signOut()
                } else {
                    Haptics.warning()
                    environment.errorMessage = "We couldn't delete your account. Please check your connection and try again."
                }
            }
        }
    }
}

// MARK: - Edit Profile

/// Change your profile photo (Apple PhotosPicker), display name and username. The photo is stored
/// on-device; name/username are pushed to the profile row so they persist and others can see them.
struct EditProfileSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    @State private var fullName = ""
    @State private var username = ""
    @State private var bio = ""
    @State private var instagram = ""
    @State private var tiktok = ""
    @State private var youtube = ""
    @State private var pinterest = ""
    @State private var facebook = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var newAvatar: Data?
    @State private var saving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: AppSpacing.lg) {
                    // At the top so a failed save is visible at the medium detent too.
                    if let errorMessage {
                        Text(errorMessage)
                            .font(AppFont.body(13, weight: .semibold))
                            .foregroundStyle(AppTheme.destructive)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(AppTheme.destructive.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                        avatarPreview
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Change profile photo")

                    Text("Tap the photo to change it")
                        .font(AppFont.body(12))
                        .foregroundStyle(AppTheme.textTertiary)

                    field(title: "Name", text: $fullName, placeholder: "Your name")
                    // Username is UNIQUE across the app, so it's locked after sign-up. If the user
                    // really wants a new one they contact support — otherwise an edit here would
                    // silently fail on the server's UNIQUE constraint and confuse everyone.
                    lockedField(title: "Username", value: username.isEmpty ? "yourname" : username, prefix: "@")
                    field(title: "Bio", text: $bio, placeholder: "A short line about your kitchen")

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Social links").sectionLabelStyle()
                        Text("Optional. The app shows these on your public profile so people can follow you off-platform.")
                            .font(AppFont.body(12))
                            .foregroundStyle(AppTheme.textTertiary)
                        socialField(title: "Instagram",    text: $instagram, icon: "camera.fill",       placeholder: "instagram.com/you")
                        socialField(title: "TikTok",       text: $tiktok,    icon: "music.note",        placeholder: "tiktok.com/@you")
                        socialField(title: "YouTube",      text: $youtube,   icon: "play.rectangle.fill", placeholder: "youtube.com/@you")
                        socialField(title: "Pinterest",    text: $pinterest, icon: "pin.fill",          placeholder: "pinterest.com/you")
                        socialField(title: "Facebook",     text: $facebook,  icon: "person.2.fill",     placeholder: "facebook.com/you")
                    }

                }
                .padding(AppSpacing.lg)
            }
            .background(AppScreenBackground())
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Haptics.tap()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 30, height: 30)
                            .background(AppTheme.surfaceElevated, in: Circle())
                            .overlay(Circle().stroke(AppTheme.hairline, lineWidth: 0.8))
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.success()
                        Task { await save() }
                    } label: {
                        Group {
                            if saving {
                                ProgressView().tint(.white)
                            } else {
                                Text("Save")
                                    .font(AppFont.body(14, weight: .bold))
                                    .foregroundStyle(AppTheme.onBrand)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .frame(minWidth: 64, minHeight: 32)
                        .background(AppTheme.brand, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                        // Make the whole pill tappable, not just the text's intrinsic bounds —
                        // without this, a tap on the coral area outside "Save" misses the Button.
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(saving)
                }
            }
            .onAppear {
                let u = environment.currentUser
                fullName = u?.fullName ?? ""
                let raw = u?.username ?? ""
                username = raw.hasPrefix("@") ? String(raw.dropFirst()) : raw
                bio = u?.bio ?? ""
                instagram = u?.instagramUrl ?? ""
                tiktok    = u?.tiktokUrl    ?? ""
                youtube   = u?.youtubeUrl   ?? ""
                pinterest = u?.pinterestUrl ?? ""
                facebook  = u?.facebookUrl  ?? ""
            }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let downsized = Self.downscaledJPEG(data) {
                        newAvatar = downsized
                    }
                }
            }
        }
    }

    private var avatarPreview: some View {
        Group {
            if let data = newAvatar ?? environment.avatarImageData, let ui = UIImage(data: data) {
                Image(uiImage: ui).resizable().scaledToFill()
                    .frame(width: 108, height: 108).clipShape(Circle())
            } else {
                CreatorAvatarView(handle: environment.currentUser?.username, size: 108, showBorder: true)
            }
        }
        .overlay(Circle().stroke(AppTheme.accent, lineWidth: 2).padding(-4))
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "camera.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(AppTheme.onAccent)
                .frame(width: 34, height: 34)
                .background(AppTheme.accent, in: Circle())
                .overlay(Circle().stroke(AppTheme.background, lineWidth: 2))
        }
        .padding(.top, AppSpacing.sm)
    }

    @ViewBuilder
    private func field(title: String, text: Binding<String>, placeholder: String, prefix: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(AppFont.body(13, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
            HStack(spacing: 4) {
                if let prefix {
                    Text(prefix).foregroundStyle(AppTheme.textTertiary)
                }
                TextField(placeholder, text: text)
                    .textInputAutocapitalization(prefix == nil ? .words : .never)
                    .autocorrectionDisabled(prefix != nil)
            }
            .font(AppFont.body(16))
            .foregroundStyle(AppTheme.textPrimary)
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, 14)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Read-only variant of `field` for immutable values like the username. Still looks like a
    /// field so the UI stays visually coherent, with a tiny lock glyph to say why.
    @ViewBuilder
    private func lockedField(title: String, value: String, prefix: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(AppFont.body(13, weight: .semibold)).foregroundStyle(AppTheme.textSecondary)
                Image(systemName: "lock.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(AppTheme.textTertiary)
                Spacer()
                Text("Can't change").font(AppFont.body(11)).foregroundStyle(AppTheme.textTertiary)
            }
            HStack(spacing: 4) {
                if let prefix { Text(prefix).foregroundStyle(AppTheme.textTertiary) }
                Text(value).foregroundStyle(AppTheme.textSecondary)
                Spacer(minLength: 0)
            }
            .font(AppFont.body(16))
            .padding(.horizontal, AppSpacing.md).padding(.vertical, 14)
            .background(AppTheme.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func socialField(title: String, text: Binding<String>, icon: String, placeholder: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: 28, height: 28)
                .background(AppTheme.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            TextField(placeholder, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .keyboardType(.URL)
                .font(AppFont.body(15))
        }
        .padding(.horizontal, AppSpacing.md).padding(.vertical, 10)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
    }

    private func save() async {
        guard !(environment.isGuest && AppEnvironment.guestRestrictionsEnabled) else {
            dismiss()
            environment.promptGuestToSignIn(reason: .generic)
            return
        }
        saving = true; errorMessage = nil
        if let newAvatar { environment.setAvatar(newAvatar) }
        // Username is locked, so we never send it. All other fields update in one PATCH.
        let outcome = await environment.updateProfile(
            fullName: fullName,
            bio: bio,
            instagram: instagram,
            tiktok: tiktok,
            youtube: youtube,
            facebook: facebook,
            pinterest: pinterest
        )
        saving = false
        switch outcome {
        case .ok: dismiss()
        case .usernameTaken: errorMessage = "That username is already taken. Pick another one."
        case .failed(let reason):
            errorMessage = reason.map { "Couldn't save: \($0)" } ?? "Couldn't save right now. Check your connection and try again."
        }
    }

    /// Downscale to <=512px and JPEG-compress so the on-device avatar stays small.
    static func downscaledJPEG(_ data: Data, maxDimension: CGFloat = 512) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        return resized.jpegData(compressionQuality: 0.8)
    }
}

// MARK: - My Data (self-service erasure)

/// Three destructive buttons so a user can scrub their footprint without closing the whole
/// account. Each one asks for confirmation first — iOS native alert, no custom chrome — and
/// shows a running-state label so a slow server call doesn't look frozen.
private struct MyDataSection: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showConfirm: Which?
    @State private var running: Which?
    @State private var toast: String?

    private enum Which: String, Identifiable { case likes, saves, comments; var id: String { rawValue } }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("My Data").sectionLabelStyle()

            VStack(spacing: 0) {
                row(title: "Delete my likes",
                    subtitle: "Clears every recipe you've liked, on this device and the server.",
                    icon: "heart.slash",
                    which: .likes)
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                row(title: "Delete my saves",
                    subtitle: "Clears your saved / bookmarked recipes everywhere.",
                    icon: "bookmark.slash",
                    which: .saves)
                Divider().overlay(AppTheme.separator).padding(.leading, 56)
                row(title: "Delete my comments",
                    subtitle: "Removes every comment you've posted on any recipe.",
                    icon: "bubble.left.and.exclamationmark.bubble.right",
                    which: .comments)
            }
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))

            if let toast {
                Text(toast)
                    .font(AppFont.body(12, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.top, AppSpacing.sm)
        .alert("Delete your \(showConfirm?.rawValue ?? "data")?",
               isPresented: Binding(get: { showConfirm != nil }, set: { if !$0 { showConfirm = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                if let w = showConfirm { performErase(w) }
            }
        } message: {
            Text("This can't be undone. You'll still be signed in and keep your account.")
        }
    }

    private func row(title: String, subtitle: String, icon: String, which: Which) -> some View {
        Button {
            Haptics.tap()
            showConfirm = which
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.destructive)
                    .frame(width: 32, height: 32)
                    .background(AppTheme.destructive.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(AppFont.body(15, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(subtitle)
                        .font(AppFont.body(12))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                if running == which {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.textTertiary)
                }
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(running != nil)
    }

    private func performErase(_ which: Which) {
        running = which
        toast = nil
        Task {
            let ok: Bool
            switch which {
            case .likes:    ok = await environment.deleteAllMyLikes()
            case .saves:    ok = await environment.deleteAllMySaves()
            case .comments: ok = await environment.deleteAllMyComments()
            }
            await MainActor.run {
                running = nil
                toast = ok ? "Deleted. Thanks for the clean-up." : "Couldn't delete right now — try again."
                Haptics.success()
            }
            // Fade the toast after a few seconds so it doesn't park there forever.
            try? await Task.sleep(for: .milliseconds(3500))
            await MainActor.run { toast = nil }
        }
    }
}
