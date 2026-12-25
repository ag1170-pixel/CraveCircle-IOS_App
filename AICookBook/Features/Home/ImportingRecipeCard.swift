//
//  ImportingRecipeCard.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  The box that appears in the Library the moment a reel starts importing: the same size as a
//  recipe card, filled with a soft moving glow (like Gemini while it makes an image), and the
//  reel's own Instagram tagline at the bottom once it's known. No status text on purpose: the
//  glow says "working". When the recipe is ready the import finishes and the real card takes
//  its place. Reduce Motion: the glow holds still.
//

import SwiftUI

struct ImportingRecipeCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var titleSlotHeight: CGFloat = 40
    private var preview: ImportPreview { ImportPreview.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .frame(maxWidth: .infinity)
                .aspectRatio(1 / 0.78, contentMode: .fit)
                .overlay { box }
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous)
                        .stroke(.white.opacity(0.22), lineWidth: 1)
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
            Color(hex: "1C1712")
            if let url = preview.coverURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: { Color.clear }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .blur(radius: 6)
                .opacity(0.45)
                .transition(.opacity)
            }
            ImportGlow(moving: !reduceMotion)
                .blendMode(.screen)
            if let tagline = preview.tagline {
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                Text(tagline)
                    .font(AppFont.body(14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(12)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.5), value: preview.tagline)
        .animation(.easeInOut(duration: 0.5), value: preview.coverURL)
    }
}

/// Soft blobs of warm light drifting and breathing, with a slow sheen across.
struct ImportGlow: View {
    var moving = true

    private static let blobs: [(color: Color, x: Double, y: Double, speed: Double, size: CGFloat)] = [
        (Color(hex: "EA5A38"), 0.25, 0.30, 0.55, 0.95),   // coral
        (Color(hex: "F2B14C"), 0.75, 0.25, 0.42, 0.85),   // amber
        (Color(hex: "D96570"), 0.70, 0.80, 0.48, 0.90),   // rose
        (Color(hex: "9B72CB"), 0.20, 0.78, 0.37, 0.80),   // violet
    ]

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
            ZStack {
                ForEach(Array(Self.blobs.enumerated()), id: \.offset) { i, blob in
                    let phase = time * blob.speed + Double(i) * 1.7
                    let breathe = 0.85 + 0.15 * sin(phase * 1.3)
                    Circle()
                        .fill(blob.color.opacity(0.85))
                        .frame(width: w * blob.size * breathe, height: w * blob.size * breathe)
                        .position(x: w * (blob.x + 0.16 * sin(phase)), y: h * (blob.y + 0.14 * cos(phase * 0.9)))
                }
                // A slow diagonal sheen, like light passing over the card.
                let sweep = (time * 0.35).truncatingRemainder(dividingBy: 1.6) - 0.3
                LinearGradient(colors: [.clear, .white.opacity(0.28), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: w * 0.45)
                    .rotationEffect(.degrees(20))
                    .offset(x: w * (sweep - 0.5))
                    .opacity(moving ? 1 : 0)
            }
            .blur(radius: w * 0.12)
        }
        .drawingGroup()
    }
}
