//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: RecipeShareSheet.swift
// ==============================================================================
//
// 1. PURPOSE:
//    System sharing coordinator for exporting recipe deep links, text summaries, and recipe cards.
//
// 2. ARCHITECTURAL ROLE:
//    Configures UIActivityViewController to share recipes to iMessage, WhatsApp, AirDrop, or social platforms.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "RecipeShareSheet enables sharing recipes with friends via universal links (https://cravecircle.cc/recipe/id) so recipients without the app can view the recipe or install it from TestFlight."
//
// ==============================================================================
//

//
//  RecipeShareSheet.swift
//  CraveCircle (AICookBook)
//
//  Rich sharing sheet: direct 1-tap send to Circle friends, native iOS ShareLink,
//  and quick save to Collections.
//

import SwiftUI

// MARK: - SwiftUI View Component
struct RecipeShareSheet: View {
    let recipe: Recipe
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var sentFriendIds: Set<UUID> = []
    @State private var sendingFriendIds: Set<UUID> = []
    @State private var showCopiedAlert = false
    @State private var usernameToShare = ""
    @State private var usernameShareStatus: String?   // nil / sending / sent / notfound

    /// Imported recipes need a link-only copy on the server first (AppEnvironment.prepareShareLink).
    enum LinkState { case preparing, ready, needsAccount, failed }
    @State private var link: LinkState = .preparing

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    hero
                    linkActions
                    if link == .ready {
                        VStack(alignment: .leading, spacing: AppSpacing.md) {
                            Text("Send in CraveCircle").sectionLabelStyle()
                            if !environment.circleFriends.isEmpty { circleFriendsSection }
                            usernameShareSection
                        }
                    }
                    if !environment.ownedCollections.isEmpty {
                        collectionsSection
                    }
                }
                .padding(.horizontal, AppSpacing.md)
                .padding(.top, AppSpacing.sm)
                .padding(.bottom, AppSpacing.xl)
            }
            .background(AppScreenBackground())
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .font(AppFont.body(16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentInk)
                }
            }
        }
        .task {
            await prepareLink()
            await environment.loadFriendships()
        }
    }

    private func prepareLink() async {
        link = .preparing
        switch await environment.prepareShareLink(for: recipe) {
        case .ready: withAnimation(AppMotion.snappy) { link = .ready }
        case .needsAccount: link = .needsAccount
        case .failed: link = .failed
        }
    }

    // MARK: - The dish

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay { cover(recipe).scaledToFill() }
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                Text(recipe.title)
                    .font(AppFont.display(22, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(credit)
                    .font(AppFont.body(13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var credit: String {
        if recipe.staysOnThisPhone, let source = recipe.sourceUrl {
            let kind = ImportQueueRules.source(of: source)            // "Instagram reel", "YouTube video"…
            return kind == "Recipe link" ? "Imported from the web" : "From \(kind.hasPrefix("Instagram") ? "an" : "a") \(kind)"
        }
        let who = AppConfig.shareHandle(recipe.ownerUsername ?? "")
        return who.isEmpty ? "On CraveCircle" : "By @\(who) on CraveCircle"
    }

    // MARK: - Share the link anywhere

    @ViewBuilder
    private var linkActions: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            switch link {
            case .preparing:
                primaryLabel(Text("Getting your link ready…"), icon: nil)
                    .opacity(0.6)
            case .ready:
                if let url = RecipeLink.url(recipe.id) {
                    ShareLink(item: url, subject: Text(recipe.title), message: Text(RecipeLink.message(recipe)),
                              preview: SharePreview(recipe.title)) {
                        primaryLabel(Text("Share link"), icon: "square.and.arrow.up")
                    }
                    .buttonStyle(PressableStyle())
                    .simultaneousGesture(TapGesture().onEnded { Haptics.tap() })
                    Button {
                        Haptics.success()
                        UIPasteboard.general.url = url
                        withAnimation { showCopiedAlert = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { showCopiedAlert = false } }
                    } label: {
                        Label(showCopiedAlert ? "Link copied" : "Copy link", systemImage: showCopiedAlert ? "checkmark" : "link")
                            .font(AppFont.body(16, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(AppTheme.surface, in: Capsule())
                            .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(PressableStyle())
                }
            case .needsAccount:
                Button {
                    environment.promptGuestToSignIn(reason: .shareImport)
                } label: {
                    primaryLabel(Text("Sign in to share"), icon: "person.crop.circle")
                }
                .buttonStyle(PressableStyle())
            case .failed:
                Text("Couldn't get a link for this recipe. Check your connection.")
                    .font(AppFont.body(14))
                    .foregroundStyle(AppTheme.textSecondary)
                Button {
                    Task { await prepareLink() }
                } label: {
                    primaryLabel(Text("Try again"), icon: "arrow.clockwise")
                }
                .buttonStyle(PressableStyle())
            }
            Label(note, systemImage: recipe.staysOnThisPhone ? "lock.fill" : "iphone")
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.top, 2)
        }
    }

    private var note: String {
        recipe.staysOnThisPhone
            ? "Only people with this link can open it. It never appears in Discover."
            : "The link opens CraveCircle. Without the app, it shows the dish and where to get CraveCircle."
    }

    private func primaryLabel(_ text: Text, icon: String?) -> some View {
        HStack(spacing: 8) {
            if let icon { Image(systemName: icon).font(.system(size: 17, weight: .bold)) }
            text.font(AppFont.body(17, weight: .bold))
        }
        .foregroundStyle(AppTheme.onBrand)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(AppTheme.brand, in: Capsule())
    }

    // MARK: - Send to a CraveCircle user (by @username — any user, no creator role needed)

    private var usernameShareSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Send to a CraveCircle User").sectionLabelStyle()
            HStack(spacing: AppSpacing.xs) {
                HStack(spacing: 4) {
                    Text("@").foregroundStyle(AppTheme.textTertiary)
                    TextField("username", text: $usernameToShare)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .foregroundStyle(AppTheme.textPrimary)
                        .onChange(of: usernameToShare) { _, _ in usernameShareStatus = nil }
                }
                .font(AppFont.body(16))
                .padding(.horizontal, AppSpacing.md)
                .frame(height: 46)
                .background(AppTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))

                Button { sendToUsername() } label: {
                    Group {
                        if usernameShareStatus == "sending" { ProgressView().tint(AppTheme.onAccent) }
                        else { Image(systemName: usernameShareStatus == "sent" ? "checkmark" : "paperplane.fill") }
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.onAccent)
                    .frame(width: 46, height: 46)
                    .background(AppTheme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(usernameToShare.trimmingCharacters(in: .whitespaces).isEmpty || usernameShareStatus == "sending")
                .accessibilityLabel("Send to user")
            }
            if usernameShareStatus == "sent" {
                Text("Sent — they'll see it in their Shared inbox.")
                    .font(AppFont.body(12)).foregroundStyle(AppTheme.accent)
            } else if usernameShareStatus == "notfound" {
                Text("No CraveCircle user with that username (they need an account).")
                    .font(AppFont.body(12)).foregroundStyle(AppTheme.destructive)
            } else if usernameShareStatus == "signedout" {
                Text("Sign in to send this to another CraveCircle account.")
                    .font(AppFont.body(12)).foregroundStyle(AppTheme.destructive)
            }
        }
    }

    private func sendToUsername() {
        let handle = AppConfig.shareHandle(usernameToShare)
        guard !handle.isEmpty else { return }
        guard environment.hasRealSession else {
            usernameShareStatus = "signedout"
            return
        }
        usernameShareStatus = "sending"
        Task {
            let ok = await environment.shareRecipeToUsername(recipeId: recipe.id, username: handle)
            await MainActor.run {
                usernameShareStatus = ok ? "sent" : "notfound"
                if ok { Haptics.success(); usernameToShare = "" }
            }
        }
    }

    // MARK: - Circle friends 1-tap send

    private var circleFriendsSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Send to Circle Friends").sectionLabelStyle()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.md) {
                    ForEach(environment.circleFriends) { friend in
                        let isSent = sentFriendIds.contains(friend.id)
                        let isSending = sendingFriendIds.contains(friend.id)
                        VStack(spacing: 6) {
                            Circle()
                                .fill(AppTheme.accentSoft)
                                .frame(width: 56, height: 56)
                                .overlay(
                                    Text(friend.initials)
                                        .font(AppFont.serif(18, weight: .bold))
                                        .foregroundStyle(AppTheme.accentInk)
                                )
                                .overlay(
                                    Circle()
                                        .stroke(isSent ? Color.green : AppTheme.accent, lineWidth: 2)
                                        .padding(-2)
                                )
                            Text(friend.name.split(separator: " ").first.map(String.init) ?? friend.name)
                                .font(AppFont.body(12, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Button {
                                guard !isSent && !isSending else { return }
                                sendingFriendIds.insert(friend.id)
                                Task {
                                    let ok = await environment.shareRecipeWithFriend(recipeId: recipe.id, friend: friend)
                                    await MainActor.run {
                                        sendingFriendIds.remove(friend.id)
                                        if ok {
                                            Haptics.success()
                                            withAnimation(AppMotion.snappy) { _ = sentFriendIds.insert(friend.id) }
                                        }
                                    }
                                }
                            } label: {
                                Text(isSent ? "Sent ✓" : (isSending ? "…" : "Send"))
                                    .font(AppFont.body(11, weight: .bold))
                                    .foregroundStyle(isSent ? Color.green : AppTheme.onAccent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(isSent ? Color.green.opacity(0.12) : AppTheme.accent, in: Capsule())
                            }
                            .buttonStyle(PressableStyle())
                            .disabled(isSent || isSending)
                        }
                        .frame(width: 72)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollClipDisabled()
        }
    }

    // MARK: - Save to collection

    private var collectionsSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Save to Collection").sectionLabelStyle()
            VStack(spacing: 0) {
                ForEach(Array(environment.ownedCollections.enumerated()), id: \.element.id) { index, col in
                    let isSaved = col.recipeIds.contains(recipe.id)
                    Button {
                        Haptics.tap()
                        withAnimation(AppMotion.snappy) {
                            environment.addRecipeToCollection(recipeId: recipe.id, collectionId: col.id)
                        }
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(isSaved ? AppTheme.accentInk : AppTheme.textTertiary)
                                .frame(width: 28)
                            Text(col.name)
                                .font(AppFont.body(15, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            if isSaved {
                                Text("Saved")
                                    .font(AppFont.body(12, weight: .bold))
                                    .foregroundStyle(AppTheme.accentInk)
                            }
                        }
                        .padding(.horizontal, AppSpacing.md)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)

                    if index < environment.ownedCollections.count - 1 {
                        Divider().overlay(AppTheme.separator).padding(.leading, 48)
                    }
                }
            }
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
        }
    }
}
