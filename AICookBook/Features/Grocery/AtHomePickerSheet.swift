//
//  AtHomePickerSheet.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  The grocery list's "At home" button: every food on the list, one row each, in a plain iOS
//  checklist. Tick what you already have; add anything else you always keep. Done marks the
//  ticked foods at home (they come ticked on every list, keep their "At home" tag, and never go
//  in a cart) and unmarks the ones you unticked.
//

import SwiftUI

struct AtHomePickerSheet: View {
    let items: [GroceryItem]
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<String> = []
    @State private var added: [String] = []
    @State private var newName = ""

    private var foods: [(core: String, items: [GroceryItem])] { AtHomeList.foods(items) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(foods, id: \.core) { food in
                        row(core: food.core, title: Self.name(food.items[0]), staple: PantryStaples.isStaple(food.core))
                    }
                } header: {
                    Text("On your list")
                } footer: {
                    Text("Ticked items stay ticked on every list and never go in your cart.")
                }
                Section("Something else you always have") {
                    ForEach(added, id: \.self) { core in
                        row(core: core, title: IndianIngredientNames.shown(core).capitalizedFirst, staple: false)
                    }
                    HStack(spacing: AppSpacing.sm) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(AppTheme.accent)
                            .accessibilityHidden(true)
                        TextField("Add one, like jeera", text: $newName)
                            .font(AppFont.body(16))
                            .submitLabel(.done)
                            .autocorrectionDisabled()
                            .onSubmit(addTyped)
                    }
                    .frame(minHeight: 44)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("What's at home?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: save).fontWeight(.semibold)
                }
            }
            .onAppear {
                picked = Set(foods.map(\.core).filter { environment.alwaysAtHome.contains($0) })
            }
        }
        .tint(AppTheme.accentInk)
    }

    private func row(core: String, title: String, staple: Bool) -> some View {
        let on = picked.contains(core)
        return Button {
            Haptics.select()
            if on { picked.remove(core) } else { picked.insert(core) }
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(on ? AppTheme.accent : AppTheme.textTertiary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(AppFont.body(17))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer(minLength: 8)
                if staple && !on {
                    Text("Usually at home")
                        .font(AppFont.body(13))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func addTyped() {
        let core = AtHomeList.core(ofTyped: newName)
        newName = ""
        guard !core.isEmpty else { return }
        Haptics.select()
        if !foods.contains(where: { $0.core == core }) && !added.contains(core) { added.append(core) }
        picked.insert(core)
    }

    /// Mark what's ticked, unmark list foods that were unticked. Foods not on this list and not
    /// typed here are left as they were.
    private func save() {
        Haptics.success()
        let shown = Set(foods.map(\.core)).union(added)
        withAnimation(AppMotion.snappy) {
            for core in shown {
                let want = picked.contains(core)
                if want != environment.alwaysAtHome.contains(core) {
                    environment.setAlwaysAtHome(core: core, want)
                }
            }
        }
        dismiss()
    }

    static func name(_ item: GroceryItem) -> String {
        IndianIngredientNames.shown(IngredientListFormat.displayParts(item.ingredientName).name).capitalizedFirst
    }
}
