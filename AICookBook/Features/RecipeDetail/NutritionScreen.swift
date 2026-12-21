//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: NutritionScreen.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Detailed nutritional breakdown and USDA macro analysis view.
//
// 2. ARCHITECTURAL ROLE:
//    Renders Apple Activity-style nutrient rings (Calories, Protein, Carbs, Fat) and comprehensive vitamin tables.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "NutritionScreen visualizes recipe macros using custom SwiftUI animated concentric rings inspired by the Apple Fitness Activity rings, giving health-conscious cooks an immediate breakdown per serving."
//
// ==============================================================================
//

//
//  NutritionScreen.swift
//  CraveCircle (AICookBook)
//
//  One ring split by this meal (protein, carbs, fat), calories in the middle.
//  Whole recipe multiplies the stored per-serving numbers by the batch.
//

import SwiftUI

// MARK: - SwiftUI View Component
struct NutritionScreen: View {
    let recipe: Recipe

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var whole = false
    @State private var openMacro: MacroKind?
    @State private var portionPickerFrame: CGRect = .zero

    private var hasNutrition: Bool {
        environment.shownNutrition(for: recipe) != nil
            || (environment.selectedRecipe?.id == recipe.id && environment.selectedRecipe?.nutrition != nil)
    }
    private var nutrition: RecipeNutrition {
        environment.shownNutrition(for: recipe)
            ?? (environment.selectedRecipe?.id == recipe.id ? environment.selectedRecipe?.nutrition : nil)
            ?? recipe.nutritionOrEstimate
    }
    private var servings: Int { max(recipe.servings ?? 1, 1) }
    private var shown: (kcal: Int, proteinG: Int, carbsG: Int, fatG: Int) {
        nutrition.shown(servings: servings, whole: whole)
    }
    private var scale: Double { RecipeNutrition.portionMultiplier(servings: servings, whole: whole) }
    /// Grams of each ingredient in the portion on screen, by breakdown name.
    private var ingredientGrams: [String: Double] {
        let perServing = Double(max(recipe.servings ?? 2, 1))
        return NutritionEstimator.ingredientGrams(for: recipe).mapValues { $0 / perServing * scale }
    }

    private let proteinColor = Color(hex: "E0A02E")
    private let carbsColor = Color(hex: "E25B4C")
    private let fatColor = Color(hex: "4C8FE8")

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if hasNutrition {
                ScrollView {
                    VStack(alignment: .leading, spacing: AppSpacing.md) {
                        dishHeading
                        portionPicker
                        ringCard
                        macros
                        uncountedNote
                    }
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.top, AppSpacing.sm)
                    .padding(.bottom, AppSpacing.xl)
                }
            } else {
                Spacer()
                ProgressView("Calculating nutrition…")
                    .tint(AppTheme.accent)
                Spacer()
            }
        }
        .background(AppScreenBackground())
        .coordinateSpace(name: "nutrition")
        .simultaneousGesture(
            DragGesture(minimumDistance: 25, coordinateSpace: .named("nutrition"))
                .onEnded { value in
                    guard portionPickerFrame.contains(value.startLocation),
                          value.startLocation.x > 32,
                          abs(value.translation.width) > abs(value.translation.height) * 1.3,
                          abs(value.translation.width) > 50 else { return }
                    let nextWhole = value.translation.width < 0
                    guard nextWhole != whole else { return }
                    withAnimation(AppMotion.smooth) { whole = nextWhole }
                    Haptics.select()
                }
        )
        .leadingEdgeBack { dismiss() }
        .task { environment.refreshAuthoritativeNutrition(for: recipe) }
    }

    private var topBar: some View {
        ZStack {
            Text("Nutrition")
                .font(AppFont.body(17, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
            HStack {
                Button {
                    Haptics.tap()
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(Color.primary.opacity(0.14), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Spacer()
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var dishHeading: some View {
        HStack(alignment: .center, spacing: 12) {
            RecipeCoverImage(recipe: recipe)
                .scaledToFill()
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(recipe.title)
                    .font(AppFont.body(16, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(headingMeta)
                    .font(AppFont.body(13, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var headingMeta: String {
        let count = servings
        var parts = ["\(count) \(count == 1 ? "serving" : "servings")"]
        if let cook = recipe.totalTimeText { parts.append("\(cook) cook") }
        return parts.joined(separator: " · ")
    }

    private var portionPicker: some View {
        HStack(spacing: 4) {
            portionChip("Per serving", on: !whole) { whole = false }
            portionChip("Whole recipe", on: whole) { whole = true }
        }
        .padding(4)
        .background(AppTheme.accentSoft, in: Capsule())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("nutrition")) } action: {
            portionPickerFrame = $0
        }
    }

    private func portionChip(_ title: String, on: Bool, tap: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            withAnimation(AppMotion.snappy) { tap() }
        } label: {
            Text(title)
                .font(AppFont.body(14, weight: .semibold))
                .foregroundStyle(on ? AppTheme.onAccent : AppTheme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(on ? AppTheme.accent : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var ringCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(alignment: .center, spacing: AppSpacing.md) {
                mealDonut
                    .frame(width: 156, height: 156)
                VStack(alignment: .leading, spacing: 14) {
                    legend(proteinColor, "Protein", grams: shown.proteinG, share: nutrition.proteinPercent)
                    legend(carbsColor, "Carbs", grams: shown.carbsG, share: nutrition.carbsPercent)
                    legend(fatColor, "Fat", grams: shown.fatG, share: nutrition.fatPercent)
                }
                Spacer(minLength: 0)
            }
            if nutrition.estimated {
                Text(whole ? "Estimated · \(servings) servings" : "Estimated · per serving")
                    .font(AppFont.body(12))
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
        .padding(AppSpacing.md)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
    }

    /// One circle. Each slice is that macro's share of this meal, so the three percents add up to 100.
    private var mealDonut: some View {
        ZStack {
            ForEach(Array(mealSlices.enumerated()), id: \.offset) { _, slice in
                Circle()
                    .inset(by: 9)
                    .trim(from: slice.start, to: slice.end)
                    .stroke(slice.color, style: StrokeStyle(lineWidth: 18, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) {
                Text("\(shown.kcal)")
                    .font(AppFont.display(34, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text("kcal")
                    .font(AppFont.body(13, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .frame(width: 78)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(shown.kcal) kilocalories, \(whole ? "whole recipe" : "per serving")")
    }

    private var mealSlices: [(start: Double, end: Double, color: Color)] {
        let raw = [
            (Double(nutrition.proteinPercent), proteinColor),
            (Double(nutrition.carbsPercent), carbsColor),
            (Double(nutrition.fatPercent), fatColor)
        ].filter { $0.0 > 0 }
        let sum = raw.map(\.0).reduce(0, +)
        guard sum > 0 else { return [] }
        let gap = 0.012
        var cursor = 0.0
        return raw.map { value, color in
            let span = value / sum
            let start = cursor + gap / 2
            let end = cursor + span - gap / 2
            cursor += span
            return (min(start, 1), min(max(end, start), 1), color)
        }
    }

    private func legend(_ color: Color, _ name: String, grams: Int, share: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(AppFont.body(15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("\(grams) g · \(share)%")
                    .font(AppFont.body(14))
                    .foregroundStyle(AppTheme.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
    }

    private func dayWords(_ mark: (fill: Double, percent: Int, over: Bool)) -> String {
        mark.over ? "a full day" : "\(mark.percent)% of a day"
    }

    private var macros: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Macronutrients")
                    .font(AppFont.body(17, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text("% Daily Value")
                    .font(AppFont.body(12, weight: .medium))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 6)
            // "% of your day" uses the user's own Daily targets (Profile → Health & diet).
            let targets = environment.healthProfile.targets
            macroRow(.protein, grams: shown.proteinG, reference: Double(targets.proteinGrams), color: proteinColor)
            macroRow(.carbs, grams: shown.carbsG, reference: Double(targets.carbsGrams), color: carbsColor)
            macroRow(.fat, grams: shown.fatG, reference: Double(targets.fatGrams), color: fatColor)
        }
        .padding(AppSpacing.md)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
    }

    private func macroRow(_ kind: MacroKind, grams: Int, reference: Double, color: Color) -> some View {
        let mark = RecipeNutrition.dayMark(amount: Double(grams), reference: reference)
        let sources = nutrition.contributions(for: kind)
        let visible = sources.filter { $0.percent >= 15 }
        let rows = visible.isEmpty ? sources : visible
        let hidSmall = !visible.isEmpty && visible.count < sources.count
        let open = openMacro == kind
        let usedGrams = open ? ingredientGrams : [:]
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                guard !sources.isEmpty else { return }
                Haptics.tap()
                withAnimation(AppMotion.snappy) { openMacro = open ? nil : kind }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Circle().fill(color).frame(width: 8, height: 8)
                        Text(kind.title)
                            .font(AppFont.body(15, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer(minLength: 8)
                        Text("\(grams) g")
                            .font(AppFont.body(17, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .monospacedDigit()
                        Text(mark.over ? "Full" : "\(mark.percent)%")
                            .font(AppFont.body(15, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                        if !sources.isEmpty {
                            Image(systemName: open ? "chevron.up" : "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                    }
                    shareBar(percent: mark.percent, color: color)
                }
            }
            .buttonStyle(.plain)
            .disabled(sources.isEmpty)
            .accessibilityLabel("\(kind.title), \(grams) grams, \(dayWords(mark))")
            if open {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Top sources")
                            .font(AppFont.label(11, weight: .bold)).tracking(0.6)
                            .foregroundStyle(AppTheme.textTertiary)
                        Spacer()
                        Text("% of your \(kind.title.lowercased())")
                            .font(AppFont.body(11))
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                    ForEach(rows, id: \.item.name) { row in
                        let gramsShown = Int((row.item.value(for: kind) * scale).rounded())
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(row.item.name)
                                        .font(AppFont.body(14, weight: .semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    // "from 120 g": the ingredient's own weight, so "12 g" beside it
                                    // reads as protein in the flour, not 12 g of flour.
                                    if let used = usedGrams[row.item.name], used >= 1 {
                                        Text("from \(Int(used.rounded())) g")
                                            .font(AppFont.body(12))
                                            .foregroundStyle(AppTheme.textTertiary)
                                            .monospacedDigit()
                                    }
                                }
                                Spacer()
                                Text("\(gramsShown) g \(kind.title.lowercased())")
                                    .font(AppFont.body(14, weight: .semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .monospacedDigit()
                                Text("\(row.percent)%")
                                    .font(AppFont.body(13))
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .monospacedDigit()
                                    .frame(width: 40, alignment: .trailing)
                            }
                            shareBar(percent: row.percent, color: color)
                        }
                    }
                    if hidSmall {
                        Text("Ingredients under 15% aren't shown.")
                            .font(AppFont.body(12))
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                }
                .padding(12)
                .background(AppTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .padding(.vertical, 8)
    }

    /// Says which ingredients the numbers leave out, so a low figure is never a silent mistake.
    @ViewBuilder private var uncountedNote: some View {
        if let left = nutrition.uncounted, !left.isEmpty {
            Label("Not counted (no clear amount, or a food we don't know yet): \(left.joined(separator: ", ")).", systemImage: "info.circle")
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func shareBar(percent: Int, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.16))
                Capsule().fill(color)
                    .frame(width: geo.size.width * min(Double(max(percent, 0)) / 100, 1))
            }
        }
        .frame(height: 6)
        .animation(AppMotion.snappy, value: whole)
    }

}

/// The recipe-page card that opens nutrition. Per serving only; the full page has the whole-recipe switch.
struct NutritionSummaryCard: View {
    let recipe: Recipe
    var onOpen: () -> Void

    private let proteinColor = Color(hex: "E0A02E")
    private let carbsColor = Color(hex: "E25B4C")
    private let fatColor = Color(hex: "4C8FE8")

    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        // Looked up once per draw, so the number, the bar and the label all come from the same values.
        let found = environment.shownNutrition(for: recipe)
        let nutrition = found ?? recipe.nutritionOrEstimate
        let shown = nutrition.shown(servings: max(recipe.servings ?? 1, 1), whole: false)
        let mark = RecipeNutrition.dayMark(amount: Double(shown.kcal), reference: Double(environment.healthProfile.targets.calories))
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "chart.pie.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(carbsColor)
                    Text("Nutrition")
                        .font(AppFont.body(17, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer(minLength: 8)
                    Text("Per serving")
                        .font(AppFont.body(15, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textTertiary)
                }
                if found != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(shown.kcal)")
                            .font(AppFont.display(40, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .monospacedDigit()
                        Text(mark.over ? "kcal · a full day" : "kcal · \(mark.percent)% of daily goal")
                            .font(AppFont.body(15, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    macroBar(nutrition)
                } else {
                    HStack(spacing: AppSpacing.sm) {
                        ProgressView().controlSize(.small)
                        Text("Calculating nutrition…")
                            .font(AppFont.body(14, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
            }
            .padding(AppSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(found == nil
            ? "Nutrition estimate calculating"
            : "Nutrition, \(shown.kcal) kilocalories per serving, \(mark.over ? "a full day" : "\(mark.percent) percent of the daily goal")")
    }

    private func macroBar(_ nutrition: RecipeNutrition) -> some View {
        let parts = [
            (nutrition.proteinPercent, proteinColor),
            (nutrition.carbsPercent, carbsColor),
            (nutrition.fatPercent, fatColor)
        ].filter { $0.0 > 0 }
        let sum = parts.map(\.0).reduce(0, +)
        return GeometryReader { geo in
            let gap: CGFloat = 4
            let usable = geo.size.width - gap * CGFloat(max(parts.count - 1, 0))
            HStack(spacing: gap) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    Capsule()
                        .fill(part.1)
                        .frame(width: sum > 0 ? usable * CGFloat(part.0) / CGFloat(sum) : 0)
                }
            }
        }
        .frame(height: 8)
    }
}
