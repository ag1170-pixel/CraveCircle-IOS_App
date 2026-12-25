//
//  CommunityRulesSheet.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  The community rules in plain words. Shown once before someone's first comment or post
//  ("I agree"), and any time from Profile > Help & about. App Store guideline 1.2 asks for
//  terms that say objectionable content isn't allowed.
//

import SwiftUI

struct CommunityRules {
    static let rules: [(icon: String, title: String, detail: String)] = [
        ("heart.fill", "Be kind", "Talk about the food, not the person. No insults, hate or bullying."),
        ("fork.knife", "Keep it about cooking", "Recipes, tips, swaps and photos of what you made."),
        ("hand.raised.fill", "No spam or ads", "No selling, links for money, or the same message again and again."),
        ("person.crop.circle.badge.checkmark", "Share what's yours", "Post your own recipes and photos. Credit the creator when you cook theirs."),
        ("exclamationmark.bubble.fill", "Report, block, move on", "Long-press a comment or open a profile to report or block. We read every report."),
    ]
}

struct CommunityRulesSheet: View {
    /// Shown before a first post: the agree button. Nil when just reading the rules.
    var onAgree: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    Text("CraveCircle is for people who love to cook. A few rules keep it that way.")
                        .font(AppFont.body(17))
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(CommunityRules.rules, id: \.title) { rule in
                        HStack(alignment: .top, spacing: AppSpacing.md) {
                            Image(systemName: rule.icon)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(AppTheme.onAccent)
                                .frame(width: 40, height: 40)
                                .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(rule.title)
                                    .font(AppFont.body(17, weight: .bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(rule.detail)
                                    .font(AppFont.body(15))
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Text("Comments or posts that break these rules are removed, and accounts that keep breaking them are closed.")
                        .font(AppFont.body(14))
                        .foregroundStyle(AppTheme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let onAgree {
                        Button {
                            Haptics.success()
                            CommunitySafety.shared.acceptRules()
                            dismiss()
                            onAgree()
                        } label: {
                            Text("I agree")
                                .font(AppFont.body(17, weight: .semibold))
                                .foregroundStyle(AppTheme.onAccent)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(AppTheme.accent, in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(AppSpacing.lg)
            }
            .navigationTitle("Community rules")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(onAgree == nil ? "Done" : "Not now") { dismiss() }
                }
            }
        }
        .tint(AppTheme.accentInk)
    }
}
