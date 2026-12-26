//
//  RecipeGridSkeleton.swift
//  CraveCircle
//
//  Created by CraveCircle team.
//
//  Grey recipe cards shown while the first recipes load, so the page has its shape at once
//  and fills in: frame first, then text, then photos (owner request 2026-12-26). A gentle
//  shimmer, still when Reduce Motion is on.
//

import SwiftUI

struct RecipeGridSkeleton: View {
    var columns: [GridItem]
    var count = 6

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: AppSpacing.lg) {
            ForEach(0..<count, id: \.self) { _ in
                SkeletonRecipeCard()
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading recipes")
    }
}

struct SkeletonRecipeCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lit = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .aspectRatio(1.29, contentMode: .fit)
            Capsule().frame(height: 14).padding(.trailing, 24)
            Capsule().frame(width: 70, height: 11)
            Capsule().frame(width: 90, height: 11)
        }
        .foregroundStyle(AppTheme.textPrimary.opacity(0.08))
        .opacity(lit ? 0.55 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { lit = true }
        }
    }
}
