//
//  NutritionPortionTiles.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  The two facts people look for first on the nutrition page, as big tinted tiles (Apple Health
//  style): how many servings the recipe makes and how long it takes. They used to be one small
//  grey line under the dish name, and people missed them.
//

import SwiftUI

struct NutritionPortionTiles: View {
    let servings: Int
    /// "25 min", or nil when the recipe doesn't say.
    let cookTime: String?

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            tile(icon: "fork.knife", value: "\(servings)", label: servings == 1 ? "serving" : "servings")
            if let cookTime {
                tile(icon: "clock.fill", value: cookTime, label: "to cook")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func tile(icon: String, value: String, label: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(value)
                    .font(AppFont.body(19, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(label)
                    .font(AppFont.body(13, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AppSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 60)
        .background(AppTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// "Per serving" / "Whole recipe" as a bold tinted pill, so a calorie number always says which
/// portion it is. Ink on a soft tint (the design keeps coral for the logo only).
struct NutritionPortionLabel: View {
    let whole: Bool
    var size: CGFloat = 13

    var body: some View {
        Text(whole ? "Whole recipe" : "Per serving")
            .font(AppFont.body(size, weight: .bold))
            .foregroundStyle(AppTheme.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(AppTheme.accentSoft, in: Capsule())
            .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
    }
}
