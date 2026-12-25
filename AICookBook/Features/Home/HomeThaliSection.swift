//
//  HomeThaliSection.swift
//  CraveCircle (AICookBook)
//
//  Home's 3-course plate: a main course beside a starter and a dessert, on a bento-style
//  thali. Design from the anims-and-dashboard-change branch. On main it sits under
//  "Suggested for you" and:
//  • is its own view, so its shuffle state doesn't redraw the whole Home page;
//  • draws from dishes not already shown above (the meal picks and the Suggested rows);
//  • uses Indian dishes when they make a full plate ("Today's Thali"), otherwise any cuisine
//    ("Your 3-course plate");
//  • opens a dish the same way as every other Home card: through selectRecipe, zooming from
//    the tapped tile.
//

import SwiftUI

struct HomeThaliSection: View {
    /// Dishes it may use: allowed by the person's rules and not already on screen above.
    let pool: [Recipe]

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var plateMetric: CGFloat = 256

    /// The plate after Randomize or Swap. Nil until then: the plate of the day shows.
    @State private var chosen: MealCourse.ThaliSelection?
    @State private var shuffleCount = 0

    /// Indian dishes when they cover all three courses, else the whole pool.
    private var plate: (dishes: [Recipe], isIndian: Bool) {
        let indian = pool.filter { r in
            let ids = RecommendationEngine.cuisineIds(for: r)
            return ids.contains("indian") || ids.contains("streetfood") || MealCourse.isIndianSweet(r)
        }
        return MealCourse.canPlate(indian) ? (indian, true) : (pool, false)
    }

    /// What's on the plate: your shuffle while its dishes are still allowed and not shown above,
    /// otherwise today's plate. Worked out in the body, so the section never waits on an
    /// onAppear (an empty section never appears, which left Home without it).
    private func current(in dishes: [Recipe]) -> MealCourse.ThaliSelection? {
        if let chosen, chosen.ids.isSubset(of: Set(dishes.map(\.id))) { return chosen }
        return MealCourse.plateOfTheDay(from: dishes)
    }

    var body: some View {
        let plate = plate
        if let thali = current(in: plate.dishes) {
            content(thali, dishes: plate.dishes, isIndian: plate.isIndian)
        }
    }

    // MARK: Choosing dishes

    private func randomize(_ thali: MealCourse.ThaliSelection, from dishes: [Recipe]) {
        guard let next = MealCourse.pickThali(from: dishes, avoiding: (thali.starter.id, thali.main.id, thali.dessert.id))
        else { return }
        Haptics.select()
        if !reduceMotion { shuffleCount += 1 }   // the icon bounces only with motion on
        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84)) {
            chosen = next
        }
    }

    private func swap(_ course: MealCourse, on thali: MealCourse.ThaliSelection, in dishes: [Recipe]) {
        guard let replacement = MealCourse.pickReplacement(for: course, in: dishes, current: thali) else { return }
        Haptics.select()
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
            chosen = thali.replacing(course, with: replacement)
        }
    }

    private func open(_ recipe: Recipe, in thali: MealCourse.ThaliSelection) {
        Haptics.tap()
        environment.zoomNext(from: "thali-\(recipe.id)")
        environment.selectRecipe(recipe, in: thali.dishes)
    }

    // MARK: Layout

    private func content(_ thali: MealCourse.ThaliSelection, dishes: [Recipe], isIndian: Bool) -> some View {
        let plateHeight = min(plateMetric, 320)
        let spacing: CGFloat = 8
        let title = isIndian ? "Today's Thali" : "Your 3-course plate"
        return VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(AppFont.display(22, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text("Starter · Main · Dessert")
                        .font(AppFont.body(13))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer(minLength: 8)
                Button {
                    randomize(thali, from: dishes)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 13, weight: .bold))
                            .symbolEffect(.bounce, value: shuffleCount)
                        Text("Randomize")
                            .font(AppFont.body(14, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.accentInk)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(AppTheme.accentSoft, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Randomize the 3-course plate")
            }
            .padding(.horizontal, AppSpacing.md)

            GeometryReader { geo in
                let inner = max(0, geo.size.width - spacing)
                let mainWidth = floor(inner * 0.57)
                let sideWidth = max(0, inner - mainWidth)
                let sideHeight = max(0, (plateHeight - spacing) / 2)
                HStack(spacing: spacing) {
                    tile(thali.main, course: .main, primary: true, thali: thali, dishes: dishes)
                        .frame(width: mainWidth, height: plateHeight)
                    VStack(spacing: spacing) {
                        tile(thali.starter, course: .starter, primary: false, thali: thali, dishes: dishes)
                            .frame(width: sideWidth, height: sideHeight)
                        tile(thali.dessert, course: .dessert, primary: false, thali: thali, dishes: dishes)
                            .frame(width: sideWidth, height: sideHeight)
                    }
                }
            }
            .frame(height: plateHeight)
            .padding(8)
            .background { trayWell }
            .padding(10)
            .background { outerRim }
            .padding(.horizontal, AppSpacing.md)
        }
    }

    /// The raised rim of the plate.
    private var outerRim: some View {
        let dark = colorScheme == .dark
        let rim = dark
            ? [Color(hex: "39302B"), Color(hex: "2A231F"), Color(hex: "1E1815")]
            : [Color(hex: "FCF9F2"), Color(hex: "EFE8DA"), Color(hex: "E1D7C4")]
        return RoundedRectangle(cornerRadius: 30, style: .continuous)
            .fill(LinearGradient(colors: rim, startPoint: .top, endPoint: .bottom))
            .overlay(
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.16 : 0.92),
                                                          .black.opacity(dark ? 0.45 : 0.12)],
                                                 startPoint: .top, endPoint: .bottom),
                                  lineWidth: 1.5)
            )
            .shadow(color: .black.opacity(dark ? 0.42 : 0.10), radius: 14, y: 6)
            .shadow(color: .black.opacity(dark ? 0.25 : 0.05), radius: 3, y: 1)
    }

    /// The recessed tray the three dishes sit in.
    private var trayWell: some View {
        let dark = colorScheme == .dark
        return RoundedRectangle(cornerRadius: 21, style: .continuous)
            .fill(dark ? Color(hex: "14100E") : Color(hex: "D9CFC0"))
            .overlay(
                RoundedRectangle(cornerRadius: 21, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.black.opacity(dark ? 0.60 : 0.18),
                                                          .white.opacity(dark ? 0.08 : 0.65)],
                                                 startPoint: .top, endPoint: .bottom),
                                  lineWidth: 1.5)
            )
    }

    private func tile(_ recipe: Recipe, course: MealCourse, primary: Bool,
                      thali: MealCourse.ThaliSelection, dishes: [Recipe]) -> some View {
        let zoomID = "thali-\(recipe.id)"
        let canSwap = MealCourse.pickReplacement(for: course, in: dishes, current: thali) != nil
        return Button {
            open(recipe, in: thali)
        } label: {
            ZStack(alignment: .bottomLeading) {
                Color.clear
                    .overlay { RecipeCoverImage(recipe: recipe).scaledToFill() }
                    .clipped()
                VStack(alignment: .leading, spacing: 3) {
                    Text(course.eyebrow)
                        .font(AppFont.label(primary ? 11 : 10, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color(hex: "FFB59E"))
                    Text(recipe.title)
                        .font(primary ? AppFont.display(18, weight: .bold) : AppFont.body(14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if primary {
                        let meta = HomeScreen.metaLine(recipe)
                        if !meta.isEmpty {
                            Text(meta)
                                .font(AppFont.body(12))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                                .padding(.top, 2)
                        }
                    }
                }
                .padding(.horizontal, primary ? 14 : 11)
                .padding(.bottom, primary ? 14 : 10)
                .padding(.top, primary ? 36 : 26)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { FrostedCardBackdrop() }
            }
            .overlay(alignment: .top) {
                LinearGradient(colors: [.black.opacity(0.20), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 18)
                    .allowsHitTesting(false)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.black.opacity(0.24), .white.opacity(0.14)],
                                                 startPoint: .top, endPoint: .bottom),
                                  lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .recipeZoomSource(zoomID, cornerRadius: 15)
            .id("\(course.rawValue)-\(recipe.id)")
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
        }
        .buttonStyle(PressableStyle())
        .contextMenu {
            // A tap opens it; long-press shares or swaps.
            Button {
                ShareCenter.shared.share(recipe)
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            if canSwap {
                Button {
                    swap(course, on: thali, in: dishes)
                } label: {
                    Label("Swap \(course.title)", systemImage: "shuffle")
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(course.title): \(recipe.title)")
        .accessibilityHint(canSwap ? "Opens the recipe. Hold to swap this course." : "Opens the recipe.")
        .accessibilityAddTraits(.isButton)
        .accessibilityActions {
            if canSwap {
                Button("Swap \(course.title)") { swap(course, on: thali, in: dishes) }
            }
        }
    }
}

/// Frosted glass behind the words at the bottom of a photo card (the meal picks and the
/// plate). A plain dark fade with Reduce Transparency on.
struct FrostedCardBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: .black.opacity(0.68), location: 0.28),
                                   .init(color: .black.opacity(0.88), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        } else {
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                LinearGradient(stops: [.init(color: .clear, location: 0),
                                       .init(color: .black.opacity(0.28), location: 0.45),
                                       .init(color: .black.opacity(0.55), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .mask(
                LinearGradient(stops: [.init(color: .clear, location: 0),
                                       .init(color: .black.opacity(0.55), location: 0.25),
                                       .init(color: .black, location: 0.52),
                                       .init(color: .black, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            )
        }
    }
}
