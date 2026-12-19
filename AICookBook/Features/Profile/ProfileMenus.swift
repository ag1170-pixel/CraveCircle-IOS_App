//
//  ProfileMenus.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  The Profile page is a short menu of groups, like Instagram's settings: tap a group, see its
//  options. Each group below is its own screen so Profile stays readable and every screen stays
//  small (big SwiftUI bodies are slow to compile and break Xcode 26).
//

import SwiftUI
import Translation

// MARK: - Shared building blocks

/// A settings row that pushes a screen: same look as `SettingRow`, with a native back swipe.
struct SettingLinkRow<Destination: View>: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var badgeCount: Int? = nil
    var tint: Color = AppTheme.accent
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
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
                Spacer(minLength: AppSpacing.xs)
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
                        .lineLimit(1)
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

/// A titled group of rows in one rounded card.
struct SettingsGroup<Content: View>: View {
    let title: String?
    var footer: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            if let title { Text(title).sectionLabelStyle() }
            VStack(spacing: 0) { content() }
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
            if let footer {
                Text(footer)
                    .font(AppFont.body(12))
                    .foregroundStyle(AppTheme.textTertiary)
                    .padding(.horizontal, AppSpacing.xs)
            }
        }
    }
}

/// The hairline between rows, indented past the icon.
struct SettingsDivider: View {
    var body: some View {
        Divider().overlay(AppTheme.separator).padding(.leading, 56)
    }
}

/// A row with an on/off switch and an optional one-line explanation.
struct SettingToggleRow: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    let tint: Color
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppFont.body(16, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(AppFont.body(12))
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: AppSpacing.xs)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(AppTheme.brand)
                .accessibilityLabel(title)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 11)
    }
}

/// Common frame for every Profile sub-screen.
private struct ProfileMenuPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.xl) { content() }
                .padding(.horizontal, AppSpacing.md)
                .padding(.top, AppSpacing.md)
                .padding(.bottom, AppSpacing.xl)
        }
        .doodleScreenBackground()
        .scrollIndicators(.hidden)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .tint(AppTheme.accentInk)
    }
}

// MARK: - Your activity

/// Everything you've saved, liked, shared or been sent.
struct YourActivityScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @AppStorage("last_opened_shared_screen") private var lastOpenedSharedScreen: Double = 0
    @State private var showShared = false

    private var unreadSharedCount: Int {
        let lastDate = Date(timeIntervalSince1970: lastOpenedSharedScreen)
        let myId = environment.currentUser?.id ?? "me"
        return environment.sharedLog.filter {
            ($0.toUserId == myId || $0.toUserId == "me") && $0.createdAt > lastDate
        }.count
    }

    var body: some View {
        ProfileMenuPage(title: "Your activity") {
            SettingsGroup(title: "Recipes") {
                SettingLinkRow(icon: "book.fill", title: "Your recipes",
                               detail: "\(environment.myLibraryRecipes.count)", tint: Color(hex: "C2410C")) {
                    LibraryScreen()
                }
                SettingsDivider()
                SettingLinkRow(icon: "heart.fill", title: "Liked",
                               detail: "\(environment.likedRecipes.count)", tint: .pink) {
                    LibraryScreen(filter: .liked)
                }
                SettingsDivider()
                SettingLinkRow(icon: "square.stack.fill", title: "Collections",
                               detail: "\(environment.ownedCollections.count + environment.sharedCollections.count)",
                               tint: .purple) {
                    CollectionsScreen()
                }
            }
            SettingsGroup(title: "People") {
                SettingLinkRow(icon: "person.2.fill", title: "Friends",
                               detail: "\(environment.circleFriends.count)", tint: .blue) {
                    FriendsScreen()
                }
                SettingsDivider()
                SettingRow(icon: "tray.and.arrow.down.fill", title: "Shared with you",
                           badgeCount: unreadSharedCount, tint: .teal) {
                    lastOpenedSharedScreen = Date().timeIntervalSince1970
                    showShared = true
                }
            }
        }
        .sheet(isPresented: $showShared) { SharedScreen() }
    }
}

// MARK: - Diet & health

/// What the app checks recipes against, and what Home suggests.
struct DietAndHealthScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showPreferences = false

    /// "Vegetarian · 3 cuisines" — what the feed is built on right now.
    private var preferencesSummary: String? {
        let answers = environment.onboardingAnswers
        var parts: [String] = []
        if let eating = answers.eating { parts.append(eating.title) }
        if !answers.cuisines.isEmpty {
            parts.append("\(answers.cuisines.count) cuisine\(answers.cuisines.count == 1 ? "" : "s")")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        ProfileMenuPage(title: "Diet & health") {
            HealthProfileSection()
            SettingsGroup(title: "Suggestions", footer: "Diet, cuisines and goals shape what Home suggests.") {
                SettingRow(icon: "slider.horizontal.3", title: "Cooking preferences",
                           detail: preferencesSummary, tint: Color(hex: "C2410C")) {
                    showPreferences = true
                }
            }
        }
        .fullScreenCover(isPresented: $showPreferences) {
            OnboardingView(editing: true,
                           onCompletion: { showPreferences = false },
                           onCancel: { showPreferences = false })
        }
    }
}

// MARK: - Language

/// Recipe language and Indian ingredient names.
struct LanguageSettingsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @AppStorage(LanguagePrefs.key) private var langCode = LanguagePrefs.default.rawValue
    @AppStorage(IndianIngredientNames.key) private var indianNames = false   // badam, haldi, bhindi
    @State private var showLanguagePicker = false
    /// The picked language, downloaded to the phone (iOS asks) for when no server answers.
    @State private var languageDownload: TranslationSession.Configuration?

    private var language: AppLanguage { AppLanguage(rawValue: langCode) ?? LanguagePrefs.default }

    private var languageDetail: String {
        if let progress = environment.libraryLanguageProgress { return "Updating \(progress.done)/\(progress.total)" }
        return environment.libraryLanguageWaiting > 0 ? "Waiting…" : language.nativeName
    }

    var body: some View {
        ProfileMenuPage(title: "Language") {
            SettingsGroup(title: nil, footer: "Your whole Library changes to this language. Recipes elsewhere stay as they are.") {
                SettingRow(icon: "globe", title: "Recipe language", detail: languageDetail, tint: AppTheme.accent) {
                    showLanguagePicker = true
                }
                SettingsDivider()
                SettingToggleRow(icon: "character.bubble.fill", title: "Indian ingredient names",
                                 subtitle: "Badam, haldi, bhindi instead of almond, turmeric, okra",
                                 tint: Color(hex: "2E8B57"), isOn: $indianNames)
            }
        }
        .sheet(isPresented: $showLanguagePicker) {
            LanguagePickerSheet(selection: $langCode)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground { AppScreenBackground() }
        }
        .translationTask(languageDownload) { session in
            try? await session.prepareTranslation()
        }
        .onChange(of: langCode) { _, newValue in
            // Mirror into the App Group so the Share Extension imports in this language too.
            UserDefaults(suiteName: AppEnvironment.appGroupID)?.set(newValue, forKey: "shared_recipe_language")
            environment.ensureLibraryLanguage()   // every Library recipe follows, in the background
            languageDownload = AppLanguage(rawValue: newValue).flatMap(OnDeviceTranslator.configuration(for:))
            if let lang = AppLanguage(rawValue: newValue) {
                Task { try? await OnDeviceTranscriber.installAssetIfNeeded(localeID: lang.localeID) }
            }
        }
    }
}

// MARK: - App & storage

struct AppSettingsScreen: View {
    @AppStorage("kitchen_cat_enabled") private var kitchenCatEnabled = true   // the playful chef-cat on Home
    @State private var cacheCleared = false

    var body: some View {
        ProfileMenuPage(title: "App & storage") {
            SettingsGroup(title: "Look") {
                SettingToggleRow(icon: "cat.fill", title: "Kitchen cat",
                                 subtitle: "The chef cat that peeks over cards on Home",
                                 tint: Color(hex: "EA5A38"), isOn: $kitchenCatEnabled)
            }
            SettingsGroup(title: "Storage", footer: "Frees saved recipe photos. They download again when you need them.") {
                Button(action: clearCache) {
                    HStack(spacing: AppSpacing.sm) {
                        Image(systemName: cacheCleared ? "checkmark" : "trash.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(cacheCleared ? AppTheme.accent : Color.gray,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        Text(cacheCleared ? "Cache cleared" : "Clear cache")
                            .font(AppFont.body(16, weight: .medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                    }
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func clearCache() {
        URLCache.shared.removeAllCachedResponses()
        Haptics.success()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { cacheCleared = true }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation { cacheCleared = false }
        }
    }
}

// MARK: - Help & about

struct HelpAndAboutScreen: View {
    @State private var showFeedbackForm = false
    @State private var showContactOptions = false
    @State private var activeSafariURL: IdentifiableURL?
    @State private var activeLegalDocument: LocalLegalDocument?

    var body: some View {
        ProfileMenuPage(title: "Help & about") {
            SettingsGroup(title: "Support") {
                SettingRow(icon: "star.bubble.fill", title: "Give feedback", tint: .orange) { showFeedbackForm = true }
                SettingsDivider()
                SettingRow(icon: "envelope.fill", title: "Contact the team", tint: .pink) { showContactOptions = true }
                SettingsDivider()
                SettingRow(icon: "questionmark.circle.fill", title: "Help & support", tint: .teal) {
                    activeSafariURL = IdentifiableURL(url: AppConfig.supportURL)
                }
            }
            SettingsGroup(title: "Legal") {
                SettingRow(icon: "hand.raised.fill", title: "Privacy policy", tint: .green) { activeLegalDocument = .privacy }
                SettingsDivider()
                SettingRow(icon: "doc.text.fill", title: "Terms of service", tint: .blue) { activeLegalDocument = .terms }
            }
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
        }
        .sheet(isPresented: $showFeedbackForm) { FeedbackFormView() }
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
        .confirmationDialog("Contact the team", isPresented: $showContactOptions, titleVisibility: .visible) {
            Button("Email: adityagupta2646@gmail.com") { open("mailto:adityagupta2646@gmail.com") }
            Button("Call: 8218836531") { open("tel://8218836531") }
            Button("Message: 8218836531") { open("sms://8218836531") }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("How would you like to get in touch?")
        }
    }

    private func open(_ link: String) {
        if let url = URL(string: link) { UIApplication.shared.open(url) }
    }
}

// MARK: - Admin

/// Moderation tools; only admins see the row that opens this.
struct AdminToolsScreen: View {
    var body: some View {
        ProfileMenuPage(title: "Admin") {
            SettingsGroup(title: "Moderation") {
                SettingLinkRow(icon: "checkmark.shield.fill", title: "Creator requests", tint: .green) { AdminRequestsScreen() }
                SettingsDivider()
                SettingLinkRow(icon: "exclamationmark.bubble.fill", title: "Recipe reports", tint: AppTheme.brand) {
                    AdminRecipeReportsScreen()
                }
            }
            SettingsGroup(title: "Insights") {
                SettingLinkRow(icon: "chart.bar.fill", title: "Signals", tint: .purple) { AdminSignalsScreen() }
                SettingsDivider()
                SettingLinkRow(icon: "magnifyingglass", title: "Recipes people want", tint: Color(hex: "C7362A")) {
                    AdminSearchDemandScreen()
                }
            }
            // Hidden 2026-12-19 (developer-only, not needed in the app). Bring back by uncommenting:
            // SettingLinkRow(icon: "speedometer", title: "Developer Tools", tint: .purple) { DeveloperToolsScreen() }
            // SettingLinkRow(icon: "sparkles.rectangle.stack.fill", title: "Preview cooking island") { LiveActivityPreviewScreen() }
            // SettingLinkRow(icon: "waveform", title: "On-device transcription") { TranscribeTestView() }
            // Kitchen Server picker: KitchenServerSheet(serverUrl: $customApiUrl) in ProfileScreen.swift
        }
    }
}
