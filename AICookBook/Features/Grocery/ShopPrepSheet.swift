//
//  ShopPrepSheet.swift
//  CraveCircle (AICookBook)
//
//  "Before we fill your cart": one short question before the Swiggy cart is built. How to shop
//  (save money or best quality) and, from a recipe, how many people you're cooking for. The
//  choice is remembered; the cart has a switch to change it later.
//

import SwiftUI

struct ShopPrepSheet: View {
    /// Shown only when ordering from a recipe; the grocery list is already scaled.
    var servings: Int?
    let onContinue: (ShopMode, Int?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var mode: ShopMode = ShopMode.saved ?? .value
    @State private var people = 2

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Before we fill your cart")
                    .font(AppFont.display(22, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text(servings == nil
                     ? "We'll pick every ingredient for you on Swiggy."
                     : "We'll add it to your grocery list and fill your Swiggy cart in the background.")
                    .fixedSize(horizontal: false, vertical: true)
                    .font(AppFont.body(14))
                    .foregroundStyle(AppTheme.textSecondary)
            }

            if servings != nil {
                HStack {
                    Label("Cooking for", systemImage: "person.2.fill")
                        .font(AppFont.body(16, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Stepper(value: $people, in: 1...20) {
                        Text(people == 1 ? "1 person" : "\(people) people")
                            .font(AppFont.body(16, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .contentTransition(.numericText())
                    }
                    .fixedSize()
                    .accessibilityLabel("Cooking for \(people) people")
                }
                .padding(AppSpacing.sm)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
            }

            Text("How should we shop?")
                .font(AppFont.body(13, weight: .bold))
                .foregroundStyle(AppTheme.textSecondary)
                .textCase(.uppercase)

            ForEach(ShopMode.allCases) { option in
                modeCard(option)
            }

            Button {
                Haptics.tap()
                ShopMode.saved = mode
                onContinue(mode, servings == nil ? nil : people)
                dismiss()
            } label: {
                Text(servings == nil ? "Fill my cart" : "Add to list & fill cart")
                    .font(AppFont.body(17, weight: .bold))
                    .foregroundStyle(AppTheme.onBrand)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(AppTheme.brand, in: RoundedRectangle(cornerRadius: AppRadius.card))
            }
            .buttonStyle(PressableStyle())
        }
        .padding(AppSpacing.md)
        .padding(.top, AppSpacing.sm)
        .background(AppTheme.background)
        .onAppear { if let servings { people = servings } }
        .presentationDetents([.height(servings == nil ? 400 : 490)])
        .presentationDragIndicator(.visible)
    }

    private func modeCard(_ option: ShopMode) -> some View {
        let selected = option == mode
        return Button {
            Haptics.select()
            withAnimation(AppMotion.snappy) { mode = option }
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: option.icon)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(AppTheme.brand)
                    .frame(width: 40, height: 40)
                    .background(AppTheme.brand.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(AppFont.body(16, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(option.detail)
                        .font(AppFont.body(13))
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(selected ? AppTheme.brand : AppTheme.textTertiary)
            }
            .padding(AppSpacing.sm)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.card)
                .stroke(selected ? AppTheme.brand : AppTheme.hairline, lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
