//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: SharedScreen.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Dedicated inbox displaying recipes and meal plans shared directly by friends.
//
// 2. ARCHITECTURAL ROLE:
//    List view showing incoming shared dishes with sender attribution and 1-tap save actions.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "SharedScreen functions as a culinary inbox where friends can send each other recipes directly, complete with personal notes."
//
// ==============================================================================
//

import SwiftUI

// MARK: - SwiftUI View Component
struct SharedScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var selection = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Segmented control
                HStack {
                    LimeSegmentedControl(segments: ["Received", "Sent"], selection: $selection)
                        .frame(width: 200)
                }
                .padding(.vertical, AppSpacing.sm)
                .frame(maxWidth: .infinity)
                .background(AppTheme.background)
                .overlay(alignment: .bottom) { Divider().overlay(AppTheme.separator) }

                ScrollView {
                    LazyVStack(spacing: 0) {
                        let records = environment.sharedLog.filter { rec in
                            if selection == 0 {
                                // Received
                                return rec.toUserId == (environment.currentUser?.id ?? "me") || rec.toUserId == "me" // hack for mock
                            } else {
                                // Sent
                                return rec.fromUserId == (environment.currentUser?.id ?? "me")
                            }
                        }

                        if records.isEmpty {
                            EmptyRecipesState { }
                                .padding(.top, 40)
                        } else {
                            ForEach(records) { record in
                                let recipe = environment.recipes.first(where: { $0.id == record.recipeId })
                                SharedRecordRow(record: record, recipe: recipe)
                                Divider().overlay(AppTheme.separator).padding(.leading, 72)
                            }
                        }
                    }
                }
            }
            .background(AppScreenBackground())
            .navigationTitle("Shared Recipes")
            .navigationBarTitleDisplayMode(.inline)
        }
        .tint(AppTheme.accentInk)
    }
}

// MARK: - SwiftUI View Component
private struct SharedRecordRow: View {
    let record: SharedRecipeRecord
    let recipe: Recipe?
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        Button {
            Haptics.tap()
            if let recipe {
                environment.selectRecipe(recipe)
            } else {
                environment.openRecipe(id: record.recipeId)
            }
        } label: {
            HStack(spacing: AppSpacing.md) {
                if let recipe {
                    cover(recipe)
                        .frame(width: 60, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
                } else if let thumb = record.recipeThumbnail, UIImage(named: thumb) != nil {
                    Image(thumb).resizable().scaledToFill()
                        .frame(width: 60, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous)
                        .fill(AppTheme.surface)
                        .overlay(
                            Image(systemName: "fork.knife")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(AppTheme.textTertiary)
                        )
                        .frame(width: 60, height: 60)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(recipe?.title ?? record.recipeTitle ?? "Shared Recipe")
                        .font(AppFont.body(15, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    Text("\(subtitleLine) · \(ActivityFeed.timeLabel(for: record.createdAt))")
                        .font(AppFont.body(13))
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if recipe == nil {
                    Text("View")
                        .font(AppFont.body(13, weight: .semibold))
                        .foregroundStyle(AppTheme.accentInk)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(AppSpacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var subtitleLine: String {
        if record.fromUserId == environment.currentUser?.id {
            if let recipient = record.recipientDisplay {
                return "To \(recipient)"
            }
            return "Sent via \(record.channel ?? "Link")"
        }
        if let sender = record.senderDisplay {
            return "From \(sender)"
        }
        return "Received"
    }
}
