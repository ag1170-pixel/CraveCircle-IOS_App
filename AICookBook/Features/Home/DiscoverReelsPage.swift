//
//  DiscoverReelsPage.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  The full-screen recipe reel, opened from Discover's "Reels" button now that Discover shows
//  the browse page (search, Suggested, Circle). It keeps its own stack of cards while open and
//  hides the tab bar like any immersive page; the back button and the edge swipe return.
//

import SwiftUI

struct DiscoverReelsPage: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reel: [Recipe] = []
    @State private var currentID: String?

    var body: some View {
        RecipeReelScreen(reel: $reel, currentID: $currentID)
            .overlay(alignment: .topLeading) {
                Button {
                    Haptics.tap(); dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 0.5))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                .padding(.leading, AppSpacing.md)
                .padding(.top, AppSpacing.xs)
            }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .leadingEdgeBack { dismiss() }
    }
}
