//
//  AtHomeSettingsScreen.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  "Things I keep at home": every food marked at home, in a plain iOS list. Swipe a row to
//  remove it (it goes back on shopping lists), type a name to add one. Opened from the grocery
//  list's ⋯ menu and from Profile > Grocery.
//

import SwiftUI

struct AtHomeSettingsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var newName = ""
    @FocusState private var typing: Bool

    private var names: [String] { environment.alwaysAtHome.sorted() }

    var body: some View {
        List {
            Section {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(AppTheme.accent)
                        .accessibilityHidden(true)
                    TextField("Add something you always have", text: $newName)
                        .font(AppFont.body(16))
                        .focused($typing)
                        .submitLabel(.done)
                        .autocorrectionDisabled()
                        .onSubmit(add)
                }
                .frame(minHeight: 44)
            } footer: {
                Text("These come ticked on every grocery list and never go in a cart. You can still buy one any time.")
            }

            Section {
                if names.isEmpty {
                    Text("Nothing yet. Salt, oil and your everyday masalas are good to add.")
                        .font(AppFont.body(15))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(minHeight: 44, alignment: .leading)
                } else {
                    ForEach(names, id: \.self) { name in
                        Label(IndianIngredientNames.shown(name).capitalizedFirst, systemImage: "house.fill")
                            .font(AppFont.body(16))
                            .foregroundStyle(AppTheme.textPrimary)
                            .frame(minHeight: 44, alignment: .leading)
                    }
                    .onDelete(perform: remove)
                }
            } header: {
                Text(names.isEmpty ? "At home" : "At home · \(names.count)")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .doodleScreenBackground()
        .navigationTitle("Things I keep at home")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !names.isEmpty { EditButton() } }
        .tint(AppTheme.accentInk)
    }

    private func add() {
        let core = AtHomeList.core(ofTyped: newName)
        guard !core.isEmpty else { return }
        Haptics.select()
        withAnimation(AppMotion.snappy) { environment.setAlwaysAtHome(core: core, true) }
        newName = ""
        typing = true
    }

    private func remove(at offsets: IndexSet) {
        let current = names
        Haptics.select()
        withAnimation(AppMotion.snappy) {
            for i in offsets where current.indices.contains(i) {
                environment.setAlwaysAtHome(core: current[i], false)
            }
        }
    }
}
