//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: AddRecipeSheet.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Fast-action modal sheet for manual recipe creation or quick paste.
//
// 2. ARCHITECTURAL ROLE:
//    Streamlined recipe creation sheet for users who want to jot down a quick recipe without going through the full wizard.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "AddRecipeSheet provides a fast way to manually type a recipe with title, ingredients, and directions without needing an external link or photo."
//
// ==============================================================================
//

//
//  AddRecipeSheet.swift
//  CraveCircle (AICookBook)
//
//  One-step "Add a recipe" sheet (structure inspired by Osta, UI is our cream/charcoal brand).
//  Opens from the Import (+) tab button. Four ways in: paste a social/web link, write from
//  scratch, or OCR a photo. Personal-use only — social imports stay private to the importer.
//

import SwiftUI
#if !XTOOL_WSL
import PhotosUI
#endif

// MARK: - SwiftUI View Component
struct AddRecipeSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var showing: Bool

    @State private var link = ""
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var importingPhotos = false
    @State private var showWrite = false
    @State private var showWeb = false
    @State private var showLink = false            // paste field is hidden until "Import from social media" is tapped
    @State private var blank = AddRecipeSheet.newBlank()
    @State private var contentHeight: CGFloat = 0  // drives a content-fitted sheet detent (no dead space)
    @State private var showCreatorRequest = false
    @State private var showStudio = false
    @FocusState private var linkFocused: Bool

    // Fit the sheet to its content; cap at 90% so a small screen still scrolls. Falls back before measure.
    private var detentHeight: CGFloat {
        contentHeight > 0 ? min(contentHeight, ScreenMetrics.bounds.height * 0.9) : 440
    }

    private var canImportLink: Bool { ReelURL.isValid(link) }

    // body is split into named pieces: one big expression took over 1 s to type-check, which
    // Xcode 26 rejects ("unable to type-check this expression in reasonable time").
    var body: some View {
        sheetContent
            .background(AppTheme.background)
            .presentationDetents([.height(detentHeight)])
            .presentationDragIndicator(.visible)
            .fullScreenCover(isPresented: $showWeb) {
                WebImportScreen {
                    showWeb = false
                    showing = false
                }
                .environment(environment)
            }
            .sheet(isPresented: $showCreatorRequest) {
                CreatorRequestSheet()
                    .environment(environment)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .fullScreenCover(isPresented: $showStudio) {
                NavigationStack { StudioScreen() }
                    .environment(environment)
            }
            .fullScreenCover(isPresented: $showWrite) {
                // Figma-aligned 4-step wizard: Photo → Basics → Ingredients → Method.
                // The old Form-based RecipeEditScreen is still used for the Edit flow from the
                // recipe detail ⋯ menu — we didn't delete it.
                NewRecipeWizard(draft: blank) { saved in
                    environment.updateRecipe(saved)
                    showWrite = false
                    showing = false
                }
                .environment(environment)
            }
            .onChange(of: pickedPhotos) { _, items in importPicked(items) }
            // Studio vs Become a Creator follows the server's role, not the one cached at launch.
            .task {
                await environment.refreshMyProfile()
                if environment.hasRealSession, !environment.canPublish { await environment.loadMyCreatorRequestStatus() }
            }
    }

    private var sheetContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                header

                socialBanner

                optionGrid

                if environment.hasPendingCreatorRequest && !environment.canPublish {
                    pendingCreatorNote
                }

                if showLink {
                    linkField
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(AppSpacing.md)
            .padding(.bottom, AppSpacing.lg)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
    }

    private var optionGrid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: AppSpacing.sm), GridItem(.flexible(), spacing: AppSpacing.sm)],
            spacing: AppSpacing.sm
        ) {
            optionCard("Write from scratch", subtitle: "Step by step", systemImage: "square.and.pencil", hint: "Open the recipe builder") { startWrite() }
            optionCard("Import from web", subtitle: "Browse any site", systemImage: "safari", accentTint: AppTheme.brand, hint: "Opens an in-app browser to find and save a recipe") {
                if environment.canStartImport { showWeb = true } else { askToSignIn(.importLimit) }
            }
            photoCard
            // Always four tiles (2 × 2), whatever the role: the fourth is Studio, the creator
            // request, or the request waiting on approval.
            if environment.canPublish {
                optionCard("Open Studio", subtitle: "Publish dishes", systemImage: "sparkles") { showStudio = true }
            } else if environment.hasPendingCreatorRequest {
                cardBody("ID being checked", subtitle: "Pending review", systemImage: "hourglass")
                    .accessibilityHint("The CraveCircle team is confirming your ID.")
            } else {
                // Studio is for creators the team has confirmed. A guest signs in first; then they
                // send their social ID with the request.
                optionCard("Become a Creator", subtitle: "Share recipes", systemImage: "person.badge.plus") {
                    if environment.isGuest || !environment.hasRealSession { askToSignIn(.publishRecipe) }
                    else { showCreatorRequest = true }
                }
            }
        }
    }

    /// Up to 6 picked photos become one recipe import.
    private func importPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty, !importingPhotos else { return }
        importingPhotos = true
        Task {
            var images: [UIImage] = []
            for item in items.prefix(6) {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let img = await ImagePipeline.decode(data, maxPixels: ImagePipeline.pickedPixels) {
                    images.append(img)
                }
            }
            pickedPhotos = []
            importingPhotos = false
            guard !images.isEmpty else { return }
            showing = false
            await environment.importFromPhotos(images)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Text("Add a recipe")
                .font(AppFont.display(24, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
            Spacer()
            Button {
                Haptics.tap()
                showing = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 36, height: 36)
                    .background { closeSurface }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Close")
        }
    }

    @ViewBuilder private var closeSurface: some View {
        if reduceTransparency {
            Circle().fill(AppTheme.surface).overlay(Circle().stroke(AppTheme.hairline, lineWidth: 1))
        } else {
            Circle().fill(AppTheme.surface.opacity(0.75))
                .glassEffect(.regular.interactive(), in: Circle())
        }
    }

    /// Shown while the creator request waits: Studio opens only after the team confirms the ID.
    private var pendingCreatorNote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppTheme.accentInk)
                .accessibilityHidden(true)
            Text("Thanks for applying! The CraveCircle team will confirm your ID, then you can start uploading your recipes in Studio.")
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
    }

    /// The sign-in sheet is shown by the tab view, so this sheet closes first.
    private func askToSignIn(_ reason: AppEnvironment.GuestPromptReason) {
        showing = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            environment.promptGuestToSignIn(reason: reason)
        }
    }

    // MARK: Social banner (paste a reel link)

    private var socialBanner: some View {
        Button { Haptics.tap(); revealLinkField() } label: {
            VStack(spacing: 8) {
                HStack(spacing: 14) {
                    Image(systemName: "camera.viewfinder").font(.system(size: 22))
                    Image(systemName: "play.rectangle.fill").font(.system(size: 22))
                    Image(systemName: "music.note").font(.system(size: 20))
                }
                .foregroundStyle(AppTheme.accent)
                Text("Import from social media")
                    .font(AppFont.body(15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("Instagram · TikTok · YouTube — paste a cooking-reel link")
                    .font(AppFont.body(12))
                    .foregroundStyle(AppTheme.textTertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, AppSpacing.md)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
    }

    // MARK: Option cards

    private func optionCard(
        _ title: String,
        subtitle: String? = nil,
        systemImage: String,
        accentTint: Color? = nil,
        hint: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            cardBody(title, subtitle: subtitle, systemImage: systemImage, accentTint: accentTint)
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint(hint ?? "")
    }

    private var photoCard: some View {
        PhotosPicker(selection: $pickedPhotos, maxSelectionCount: 6, matching: .images) {
            cardBody("Import from photo", subtitle: "Scan recipe", systemImage: "photo")
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint("Pick up to 6 recipe photos to scan")
    }

    private func cardBody(_ title: String, subtitle: String? = nil, systemImage: String, accentTint: Color? = nil) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 23, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(accentTint ?? AppTheme.textPrimary)
                .frame(height: 30)
            VStack(spacing: 2) {
                Text(title)
                    .font(AppFont.body(14, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .multilineTextAlignment(.center)
                if let subtitle {
                    Text(subtitle)
                        .font(AppFont.body(12))
                        .foregroundStyle(AppTheme.textTertiary)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 92)
        .padding(.vertical, AppSpacing.md)
        .padding(.horizontal, AppSpacing.xs)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
    }

    // MARK: Paste link field

    private func importLink() {
        guard canImportLink else { return }
        Haptics.tap()
        let url = link
        showing = false
        Task { await environment.startImport(from: url) }
    }

    private var linkField: some View {
        HStack(spacing: AppSpacing.xs) {
            Image(systemName: "link").font(.system(size: 15, weight: .semibold)).foregroundStyle(AppTheme.textTertiary)
            TextField("Import from link", text: $link)
                .font(AppFont.body(15))
                .foregroundStyle(AppTheme.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit(importLink)   // Return imports, same as the Import button
                .focused($linkFocused)
            if link.isEmpty {
                // Reads the clipboard only when tapped, so iOS doesn't ask for permission.
                PasteButton(payloadType: String.self) { strings in
                    guard let pasted = strings.first else { return }
                    Task { @MainActor in link = pasted.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                .labelStyle(.titleOnly)
                .buttonBorderShape(.capsule)
                .tint(AppTheme.accent)
            } else {
            Button(action: importLink) {
                Text("Import")
                    .font(AppFont.body(14, weight: .bold))
                    .foregroundStyle(canImportLink ? AppTheme.onAccent : AppTheme.textTertiary)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(canImportLink ? AppTheme.accent : AppTheme.accentSoft, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .disabled(!canImportLink)
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .frame(height: 52)
        .background(AppTheme.surface, in: Capsule())
        .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
        .overlay(alignment: .bottomLeading) { linkHint }
        .padding(.bottom, linkLooksWrong ? 22 : 0)
    }

    /// Something typed that isn't a reel link: say so while they type, not after Import.
    private var linkLooksWrong: Bool {
        !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !canImportLink
    }

    @ViewBuilder private var linkHint: some View {
        if linkLooksWrong {
            Text("Paste an Instagram reel, TikTok or YouTube Shorts link.")
                .font(AppFont.body(12))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.leading, AppSpacing.md)
                .offset(y: 20)
        }
    }

    // MARK: Reveal + focus the paste-link field (from the social-media option)

    private func revealLinkField() {
        withAnimation(reduceMotion ? nil : AppMotion.snappy) { showLink = true }
        // Field is mounted after the state change renders; focus on the next runloop tick so it sticks.
        DispatchQueue.main.async { linkFocused = true }
    }

    // MARK: Blank recipe for "Write from scratch"

    private func startWrite() { blank = AddRecipeSheet.newBlank(); showWrite = true }

    static func newBlank() -> Recipe {
        Recipe(
            id: "draft-\(UUID().uuidString.prefix(8))",
            ownerId: AppEnvironment.shared?.currentUser?.id ?? "",
            title: "",            // empty → the "Recipe Name" placeholder shows instead of pre-filled text
            description: "",
            prepTime: nil,
            cookTime: nil,
            servings: 2,
            ingredients: [IngredientGroup.emptyDraft()],
            directions: [DirectionStep(stepIndex: 1, text: "")],
            thumbnailUrl: nil,
            ownerUsername: AppEnvironment.shared?.currentUser?.username ?? "@you"
        )
    }
}
