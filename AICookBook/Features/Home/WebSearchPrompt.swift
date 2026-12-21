//
//  WebSearchPrompt.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Home search: "Find “jalebi” on the web". A full button when we don't have the dish, a quiet
//  link under real results ("Not here?"). Opens WebImportScreen with the search already done.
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

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            switch style {
            case .button: button
            case .link: link
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Find \(dish) on the web")
        .accessibilityHint("Opens Google inside the app. Pick a recipe to save it here.")
    }

    private var button: some View {
        Label("Find “\(dish)” on the web", systemImage: "globe")
            .font(AppFont.body(16, weight: .semibold))
            .foregroundStyle(AppTheme.onAccent)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, AppSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(AppTheme.accent, in: Capsule())
            .contentShape(Capsule())
    }

    private var link: some View {
        HStack(spacing: 6) {
            Text("Not here?").foregroundStyle(AppTheme.textSecondary)
            Label("Find it on the web", systemImage: "globe").foregroundStyle(AppTheme.accentInk)
        }
        .font(AppFont.body(14, weight: .semibold))
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }
}
