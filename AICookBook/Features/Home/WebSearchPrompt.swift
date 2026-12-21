//
//  WebSearchPrompt.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Home search: "Find “jalebi” on the web". A prominent Apple-style capsule when we don't have
//  the dish, and a crisp grouped pill under real results ("Not here? Find it on the web").
//  Opens WebImportScreen with the search already done.
//

import SwiftUI

/// The dish to open the in-app browser on.
struct WebDishSearch: Identifiable {
    let dish: String
    var id: String { dish }
}

struct WebSearchPrompt: View {
    enum Style { case button, link }

    let dish: String
    let style: Style
    let action: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            switch style {
            case .button: prominentButton
            case .link: quietPill
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Find \(dish) on the web")
        .accessibilityHint("Opens an in-app browser to search for a recipe and save it here.")
    }

    private var prominentButton: some View {
        HStack(spacing: AppSpacing.xs) {
            Image(systemName: "safari")
                .font(.system(size: 17, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
            Text("Find “\(dish)” on the web")
                .font(AppFont.body(16, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .minimumScaleFactor(0.9)
            Spacer(minLength: 4)
            Image(systemName: "arrow.up.right")
                .font(.system(size: 13, weight: .bold))
                .opacity(0.75)
        }
        .foregroundStyle(AppTheme.onAccent)
        .padding(.horizontal, AppSpacing.lg)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background { prominentSurface }
        .contentShape(Capsule())
    }

    @ViewBuilder private var prominentSurface: some View {
        if reduceTransparency {
            Capsule(style: .continuous).fill(AppTheme.accent)
        } else {
            Capsule(style: .continuous)
                .fill(AppTheme.accent)
                .glassEffect(.regular.tint(AppTheme.accent).interactive(), in: Capsule(style: .continuous))
        }
    }

    private var quietPill: some View {
        HStack(spacing: 8) {
            Image(systemName: "safari")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.brand)
            Text("Not here?")
                .foregroundStyle(AppTheme.textSecondary)
            Text("Find “\(dish)” on the web")
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(AppTheme.textTertiary)
        }
        .font(AppFont.body(14, weight: .semibold))
        .padding(.horizontal, AppSpacing.md)
        .frame(minHeight: 44)
        .background(AppTheme.surface, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
        .frame(maxWidth: .infinity)
        .contentShape(Capsule())
    }
}
