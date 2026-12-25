//
//  ProSheet.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  CraveCircle Pro: the convenience features planned as a monthly subscription (mentor review,
//  23 Dec 2026). The app stays free; Pro adds the reel kept inside the recipe and ordering the
//  ingredients in one tap. Nothing can be bought yet, so the PRO button shows only in
//  development builds (`ProFeature.isVisible`): App Review rejects "coming soon" screens.
//  Turn it on for release once the subscription is real (StoreKit).
//

import SwiftUI

enum ProFeature {
    static var isVisible: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }
}

struct ProSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let perks: [(icon: String, title: String, detail: String)] = [
        ("play.rectangle.fill", "The reel inside your recipe",
         "Watch the video right above the steps. Tap a step and it jumps to that moment."),
        ("cart.fill", "Order the ingredients",
         "Send what you need to your grocery app in one tap, at the price you choose."),
        ("sparkles", "Everything free stays free",
         "Importing, cooking hands-free, nutrition and your Library never cost anything."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("PRO")
                        .font(AppFont.label(13, weight: .heavy))
                        .tracking(1)
                        .foregroundStyle(AppTheme.onAccent)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(AppTheme.accent, in: Capsule())
                    Text("CraveCircle Pro")
                        .font(AppFont.display(32, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("Coming soon, as a monthly plan.")
                        .font(AppFont.body(17))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                VStack(spacing: AppSpacing.md) {
                    ForEach(perks, id: \.title) { perk in
                        HStack(alignment: .top, spacing: AppSpacing.md) {
                            Image(systemName: perk.icon)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(AppTheme.onAccent)
                                .frame(width: 44, height: 44)
                                .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(perk.title)
                                    .font(AppFont.body(17, weight: .bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(perk.detail)
                                    .font(AppFont.body(15))
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Button {
                    Haptics.tap(); dismiss()
                } label: {
                    Text("Got it")
                        .font(AppFont.body(17, weight: .semibold))
                        .foregroundStyle(AppTheme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(AppTheme.accent, in: Capsule())
                }
                .buttonStyle(PressableStyle())
            }
            .padding(AppSpacing.lg)
        }
    }
}
