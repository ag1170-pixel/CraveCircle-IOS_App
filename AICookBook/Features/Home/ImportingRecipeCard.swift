//
//  ImportingRecipeCard.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  The box that appears in the Library the moment a reel starts importing: the same size as a
//  recipe card, with a calm light passing over it (the way an image develops while Google makes
//  it). Colours come from AppTheme: warm paper in light mode, charcoal in dark; nothing bright. When the reel is found,
//  its cover fades in softly blurred and its dish name appears at the bottom (never a link). No
//  status text on purpose. When the recipe is ready the real card takes its place.
//  Reduce Motion: the light holds still.
//

import SwiftUI

struct ImportingRecipeCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .body) private var titleSlotHeight: CGFloat = 40
    private var preview: ImportPreview { ImportPreview.shared }
    private var palette: ImportGlow.Palette { scheme == .dark ? .dark : .light }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .frame(maxWidth: .infinity)
                .aspectRatio(1 / 0.78, contentMode: .fit)
                .overlay { box }
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous)
                        .stroke(AppTheme.hairline, lineWidth: 1)
                }
            // Quiet placeholders where the title and meta will go, so the row lines up.
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(AppTheme.accentSoft).frame(height: 12)
                Capsule().fill(AppTheme.accentSoft).frame(width: 90, height: 12)
            }
            .frame(maxWidth: .infinity, minHeight: titleSlotHeight, alignment: .topLeading)
            Capsule().fill(AppTheme.accentSoft.opacity(0.7)).frame(width: 64, height: 10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(preview.tagline.map { "Importing \($0)" } ?? "Importing a recipe")
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var box: some View {
        ZStack(alignment: .bottomLeading) {
            palette.base
            if let url = preview.coverURL {
                // In an overlay so a wide cover fills the card without widening it (a wider
                // ZStack pushed the dish name off the left edge).
                Color.clear
                    .overlay {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: { Color.clear }
                    }
                    .clipped()
                    .blur(radius: 10)
                    .opacity(palette.coverOpacity)
                    .transition(.opacity)
            }
            ImportGlow(palette: palette, moving: !reduceMotion)
            if let tagline = preview.tagline {
                LinearGradient(colors: [.clear, palette.scrim], startPoint: .center, endPoint: .bottom)
                Text(tagline)
                    .font(AppFont.body(14, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: preview.tagline)
        .animation(.easeInOut(duration: 0.8), value: preview.coverURL)
    }
}

/// A reel waiting its turn: the same glow (it's on its way), where it stands in line, and where
/// it's from. Long-press to take it out of the line. One per waiting reel (owner, 2026-12-25).
struct WaitingImportCard: View {
    let item: ImportQueueRules.Waiting
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .body) private var titleSlotHeight: CGFloat = 40
    private var palette: ImportGlow.Palette { scheme == .dark ? .dark : .light }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .frame(maxWidth: .infinity)
                .aspectRatio(1 / 0.78, contentMode: .fit)
                .overlay { box }
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous)
                        .stroke(AppTheme.hairline, lineWidth: 1)
                }
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(AppTheme.accentSoft).frame(height: 12)
                Capsule().fill(AppTheme.accentSoft).frame(width: 90, height: 12)
            }
            .frame(maxWidth: .infinity, minHeight: titleSlotHeight, alignment: .topLeading)
            Capsule().fill(AppTheme.accentSoft.opacity(0.7)).frame(width: 64, height: 10)
        }
        .contextMenu {
            Button(role: .destructive) {
                Haptics.tap()
                withAnimation(AppMotion.smooth) { environment.removeQueuedImport(item.link) }
            } label: {
                Label("Don't import", systemImage: "xmark")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.source), \(item.status)")
    }

    private var box: some View {
        ZStack(alignment: .topLeading) {
            palette.base
            ImportGlow(palette: palette, moving: !reduceMotion)
            Text(item.status)
                .font(AppFont.body(12, weight: .bold))
                .foregroundStyle(palette.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(10)
            VStack {
                Spacer()
                Text(item.source)
                    .font(AppFont.body(14, weight: .semibold))
                    .foregroundStyle(palette.text.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
        }
    }
}

/// A soft light that breathes and passes slowly across the card, tinted to the theme.
struct ImportGlow: View {
    /// Our own theme colours (AppTheme), so it sits with the cards around it in light, dark and
    /// high contrast: a quiet surface, one lighter pool of light, a faint warm tint, and a soft
    /// sheen passing over. Nothing bright: Google-style "developing" placeholders stay calm.
    struct Palette {
        let base: Color
        let glow: Color
        let warmth: Color
        let sheen: Color
        let scrim: Color
        let text: Color
        let coverOpacity: Double

        /// Warm paper: the accent-soft card colour with white light over it.
        static let light = Palette(
            base: AppTheme.accentSoft, glow: AppTheme.surface, warmth: Color(hex: "EADCCB"),
            sheen: .white.opacity(0.6), scrim: AppTheme.background.opacity(0.94),
            text: AppTheme.textPrimary, coverOpacity: 0.5)
        /// Charcoal: the dark card colour with a slightly lighter, warm light.
        static let dark = Palette(
            base: AppTheme.surface, glow: AppTheme.hairline, warmth: Color(hex: "3A2F25"),
            sheen: .white.opacity(0.07), scrim: .black.opacity(0.6),
            text: AppTheme.textPrimary, coverOpacity: 0.4)
    }

    let palette: Palette
    var moving = true

    var body: some View {
        if moving {
            TimelineView(.animation) { context in
                field(time: context.date.timeIntervalSinceReferenceDate)
            }
        } else {
            field(time: 0)
        }
    }

    private func field(time: TimeInterval) -> some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let drift = sin(time * 0.45)
            ZStack {
                // Two soft pools of light drifting slowly.
                Circle()
                    .fill(palette.glow)
                    .frame(width: w * 0.9, height: w * 0.9)
                    .position(x: w * (0.3 + 0.12 * drift), y: h * (0.35 + 0.08 * cos(time * 0.38)))
                    .opacity(0.85)
                Circle()
                    .fill(palette.warmth)
                    .frame(width: w * 0.8, height: w * 0.8)
                    .position(x: w * (0.75 - 0.1 * drift), y: h * (0.75 + 0.06 * sin(time * 0.31)))
                    .opacity(0.6)
            }
            .blur(radius: w * 0.18)
            .overlay {
                // The light passing over, edge to edge, every few seconds.
                let sweep = (time * 0.28).truncatingRemainder(dividingBy: 1.4) - 0.2
                LinearGradient(colors: [.clear, palette.sheen, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: w * 0.55, height: h * 2)
                    .rotationEffect(.degrees(18))
                    .position(x: w * sweep, y: h / 2)
                    .blur(radius: 6)
                    .opacity(moving ? 1 : 0)
            }
        }
        .clipped()
    }
}
