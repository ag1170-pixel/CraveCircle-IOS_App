//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: GroceryScreen.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Interactive smart grocery list with aisle-based category grouping and cross-recipe item merging.
//
// 2. ARCHITECTURAL ROLE:
//    List view supporting item check-off, quantity sorting, custom additions, and real-time synchronization.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "GroceryScreen is our smart shopping companion. When users add multiple recipes, ingredients are automatically de-duplicated and sorted by supermarket aisle (Produce, Dairy, Pantry, Meat, Spices) using our GrocerySort engine."
//
// ==============================================================================
//

//
//  GroceryScreen.swift
//  CraveCircle (AICookBook)
//
//  Grocery list — matched to the web `grocery` page: a progress ring, checkable items,
//  add-your-own field, and a "Finish run" action. Kitchen-friendly rows, coral accent.
//  Uses the live grocery list when signed in; falls back to local demo items otherwise.
//

import SwiftUI

// MARK: - SwiftUI View Component
struct GroceryScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var newItem = ""
    @State private var catHeld = false          // true while dragging the grocery cat → freeze scroll
    @State private var selectedDish: String? = nil   // nil = All; else show only that dish's ingredients
    @State private var listHeight: CGFloat = 0
    /// Set when Finish is tapped; holds the dish (or nil for the whole list) waiting on a yes.
    @State private var finishConfirm: FinishTarget? = nil
    @State private var instamartNames: InstamartOrder? = nil   // set -> Instamart cart sheet opens
    @State private var showShopPrep = false                    // first order: save money or best quality?
    @State private var showSwiggyConnect = false               // first order: sign in to your own Swiggy
    @State private var homeOffer: GroceryItem? = nil           // "Always have salt at home?" after a tick
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct InstamartOrder: Identifiable {
        let id = UUID()
        let items: [SwiggyBridgeClient.WantedItem]
    }

    private struct FinishTarget: Identifiable {
        let dish: String?
        var id: String { dish ?? "__all__" }
    }
    @AppStorage("grocery_sort_mode") private var sortModeRaw = GrocerySortMode.recipe.rawValue
    @AppStorage(IndianIngredientNames.key) private var indianNames = false   // redraws when Profile switch changes

    private var sortMode: GrocerySortMode { GrocerySortMode(rawValue: sortModeRaw) ?? .recipe }

    // Swiggy-style rotating terms — only the quoted word cycles ("Add 'milk'"). The everyday
    // Indian quick-commerce basket, most-ordered first: dairy, bread and eggs, the onion-tomato
    // base, fruit, atta. Shared with the cart's "Add an item" field.
    static let addHints = ["milk", "curd", "bread", "eggs", "onions", "tomatoes", "bananas", "atta"]

    private var validGroceryItems: [GroceryItem] {
        environment.groceryItems.filter { IngredientListFormat.isDisplayableIngredient($0.ingredientName) }
    }

    private var groups: [(dish: String, items: [GroceryItem])] { GrocerySort.groupedByDish(validGroceryItems) }
    private var visibleGroups: [(dish: String, items: [GroceryItem])] {
        guard let d = selectedDish else { return groups }
        return groups.filter { $0.dish == d }
    }
    private var shownItems: [GroceryItem] {
        if sortMode == .recipe { return visibleGroups.flatMap(\.items) }
        // Aisle mode: still honor the dish filter so you can focus one recipe's items.
        guard let d = selectedDish else { return validGroceryItems }
        return validGroceryItems.filter { ($0.recipeName ?? GrocerySort.handAddedLabel) == d }
    }

    // Progress reflects the CURRENT view — cooking just the burger shows the burger's progress.
    private var total: Int { shownItems.count }
    private var checked: Int { shownItems.filter(\.checked).count }
    private var progress: Double { total == 0 ? 0 : Double(checked) / Double(total) }
    private var progressLine: String {
        if total == 0 { return "Nothing to shop yet" }
        if let dish = selectedDish { return "\(checked) of \(total) · \(dish)" }
        return "\(checked) of \(total) picked up"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    header
                    if validGroceryItems.isEmpty {
                        GroceryEmptyState()
                    } else {
                        sortBar
                        if groups.count > 1 { dishFilter }   // filter by recipe in BOTH modes
                        if !toBuyNames.isEmpty { orderCard }
                        checklist
                    }
                    addRow
                }
                .padding(.horizontal, AppSpacing.md)
                .padding(.top, AppSpacing.xs)
                .padding(.bottom, AppSpacing.xl)
            }
            .doodleScreenBackground()   // static wallpaper behind text/gaps; item boxes stay opaque
            .overlayPreferenceValue(GRowKey.self) { rows in
                GroceryCat(rows: rows, catHeld: $catHeld)   // fishes the list; draggable like the Home cat
            }
            .overlay(alignment: .bottom) {
                if let item = homeOffer { homeOfferPill(item) }
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(catHeld)          // don't let the page scroll (and cancel the drag) while held
            .preference(key: TabSwipeLockKey.self, value: catHeld)   // dragging the cat never flips tabs
            .sheet(isPresented: $showShopPrep) {
                ShopPrepSheet { _, _ in
                    // Give the prep sheet a moment to leave before the cart comes up.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(350))
                        instamartNames = InstamartOrder(items: toBuy)
                    }
                }
            }
            .swiggyConnectSheet(isPresented: $showSwiggyConnect) { startOrder() }
            .sheet(item: $instamartNames) { order in
                InstamartCartSheet(items: order.items, source: "Your list", currentItems: { toBuy })
            }
            .navigationTitle("Grocery")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                if validGroceryItems.isEmpty {
                    await environment.loadGroceryList()
                }
            }
            .onChange(of: environment.groceryItems) { _, items in
                // If the focused dish is fully cleared, fall back to All.
                if let d = selectedDish, !GrocerySort.groupedByDish(items).contains(where: { $0.dish == d }) {
                    selectedDish = nil
                }
            }
            // When switching to By Aisle, the per-dish filter no longer applies — reset to All.
            .onChange(of: sortModeRaw) { _, mode in
                listHeight = 0
                if mode == GrocerySortMode.aisle.rawValue { selectedDish = nil }
            }
            .onChange(of: selectedDish) { _, _ in listHeight = 0 }
        }
        .tint(AppTheme.accentInk)
    }

    // MARK: Sort bar (By Recipe / By Aisle — Osta-style ⇅ toggle)

    private var sortBar: some View {
        HStack(spacing: 8) {
            Picker("Sort by", selection: sortModeBinding) {
                ForEach(GrocerySortMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .tint(AppTheme.textSecondary)
            .fixedSize()                    // keep "By Recipe" on one line beside Order + Finish
            .accessibilityLabel("Sort list")
            Spacer(minLength: 8)
            Button {
                Haptics.tap()
                finishConfirm = FinishTarget(dish: selectedDish)
            } label: {
                Text("Finish")
                    .font(AppFont.body(14, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(AppTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(selectedDish == nil ? "Finish the whole list" : "Finish \(selectedDish ?? "this recipe")")
            .confirmationDialog(finishTitle, isPresented: finishDialogShown, titleVisibility: .visible,
                                presenting: finishConfirm) { target in
                Button(target.dish == nil ? "Clear the whole list" : "Clear \(target.dish ?? "this recipe")",
                       role: .destructive) {
                    Haptics.success()
                    withAnimation(AppMotion.snappy) {
                        environment.finishGrocery(dish: target.dish)
                        selectedDish = nil
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { target in
                Text(finishMessage(for: target))
            }
        }
    }

    private var finishDialogShown: Binding<Bool> {
        Binding(get: { finishConfirm != nil }, set: { if !$0 { finishConfirm = nil } })
    }

    private var finishTitle: String {
        finishConfirm?.dish == nil ? "Finish your list?" : "Finish this recipe?"
    }

    private func finishMessage(for target: FinishTarget) -> String {
        let count = target.dish == nil
            ? validGroceryItems.count
            : validGroceryItems.filter { GrocerySort.dishName($0) == target.dish }.count
        let things = count == 1 ? "1 item" : "\(count) items"
        return target.dish == nil
            ? "This removes \(things) from your grocery list. You can't undo this."
            : "This removes \(things) for \(target.dish ?? "this recipe") from your list. You can't undo this."
    }

    private var sortModeBinding: Binding<GrocerySortMode> {
        Binding(get: { sortMode },
                set: { newMode in withAnimation(AppMotion.smooth) { sortModeRaw = newMode.rawValue } })
    }

    // MARK: Order (Instamart cart via Swiggy MCP prototype)

    /// What's still to buy in the current view, as clean product names with the amount the
    /// recipes need, merged across recipes: "2 tbsp olive oil" + "1 tbsp olive oil" -> one
    /// "olive oil", needing "3 tbsp".
    private var toBuy: [SwiggyBridgeClient.WantedItem] {
        GrocerySort.cartItems(shownItems.filter { !$0.checked }, baseServings: environment.groceryBaseServings)
    }

    private var toBuyNames: [String] { toBuy.map(\.name) }

    /// "Get all 25 items in minutes": the invitation to order what's left. No brand name on it;
    /// the cart it opens says where it comes from.
    /// First time: connect your own Swiggy account, then say how to shop (asked once).
    /// After that, straight to the (usually ready) cart.
    private func startOrder() {
        if !SwiggyAccount.shared.isConnected {
            showSwiggyConnect = true
        } else if ShopMode.saved == nil {
            showShopPrep = true
        } else {
            instamartNames = InstamartOrder(items: toBuy)
        }
    }

    private var orderCard: some View {
        let count = toBuyNames.count
        let headline = count == 1 ? "Get it in minutes"
            : selectedDish == nil ? "Get all \(count) items in minutes" : "Get these \(count) items in minutes"
        return HStack(spacing: AppSpacing.sm) {
            if servingsTargets.isEmpty {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(AppTheme.brand)
                    .frame(width: 40, height: 40)
                    .background(AppTheme.brand.opacity(0.16), in: Circle())
            } else {
                servingsMenu
            }
            Button {
                Haptics.tap()
                startOrder()
            } label: {
            HStack(spacing: AppSpacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline)
                        .font(AppFont.body(16, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .contentTransition(.numericText())
                    if let mix = servingsMix {
                        Label(mix, systemImage: "person.2.fill")
                            .font(AppFont.body(12, weight: .semibold))
                            .foregroundStyle(AppTheme.brand)
                    }
                    // Filled in the background as the list changes (SwiggyCartSync).
                    Group {
                        if SwiggyCartSync.shared.isReady(for: toBuy, mode: ShopMode.saved ?? .value) {
                            Label("Ready in your cart. Just check out.", systemImage: "checkmark.circle.fill")
                        } else if SwiggyCartSync.shared.isSyncing(toBuy, mode: ShopMode.saved ?? .value) {
                            Label("Filling your cart…", systemImage: "arrow.triangle.2.circlepath")
                        } else if !SwiggyAccount.shared.isConnected {
                            Text("Sign in once. We fill your cart.")
                        } else {
                            Text("We fill your cart. You just check out.")
                        }
                    }
                    .font(AppFont.body(13))
                    .foregroundStyle(AppTheme.textSecondary)
                    .contentTransition(.opacity)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    Text("Order")
                        .font(AppFont.body(14, weight: .bold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .heavy))
                }
                .foregroundStyle(AppTheme.onBrand)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(AppTheme.brand, in: Capsule())
            }
            .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(headline). \(servingsMix.map { "\($0). " } ?? "")We fill your cart, you just check out.")
            .accessibilityHint("Opens a cart with the items you haven't checked off")
        }
        .padding(.horizontal, AppSpacing.sm)
        .padding(.vertical, AppSpacing.sm)
        .background(
            LinearGradient(colors: [AppTheme.brand.opacity(0.14), AppTheme.surface],
                           startPoint: .leading, endPoint: .trailing),
            in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .stroke(AppTheme.brand.opacity(0.35), lineWidth: 1)
        )
        .animation(AppMotion.snappy, value: count)
    }

    // MARK: Header + progress ring

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your list")
                    .font(AppFont.display(22, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text(progressLine)
                    .font(AppFont.body(14))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            Spacer()
            if total > 0 {
                ProgressRing(progress: progress, checked: checked, total: total)
                    .frame(width: 52, height: 52)
                listMenu
            }
        }
    }

    // Osta-style "Share & collaborate" menu (replaces the old Finish button).
    private var listMenu: some View {
        Menu {
            ShareLink(item: shareText) {
                Label("Invite friend", systemImage: "person.badge.plus")
            }
            Button {
                Haptics.tap(); UIPasteboard.general.string = shareText
            } label: {
                Label("Copy to clipboard", systemImage: "doc.on.doc")
            }
            Button {
                Haptics.select()
                withAnimation(AppMotion.snappy) { environment.markAllGroceryComplete(dish: selectedDish) }
            } label: {
                Label("Mark all as complete", systemImage: "checkmark.circle")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
                .frame(width: 36, height: 36)
                .background(AppTheme.surface, in: Circle())
                .overlay(Circle().stroke(AppTheme.hairline, lineWidth: 1))
                // HIG: 44×44 minimum hit target.
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("List options")
    }

    /// Plain-text snapshot of the list — shared via "Invite friend" and "Copy to clipboard".
    private var shareText: String {
        let lines = validGroceryItems.map { "• \(IndianIngredientNames.shown($0.ingredientName))" }
        return "My CraveCircle grocery list:\n" + lines.joined(separator: "\n")
    }

    // MARK: Dish filter (focus one dish to cook)

    private var dishFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                dishChip(title: "All", active: selectedDish == nil) { selectedDish = nil }
                ForEach(groups, id: \.dish) { g in
                    dishChip(title: g.dish, active: selectedDish == g.dish) { selectedDish = g.dish }
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollClipDisabled()
        // Report this horizontal strip so the tab-switch swipe ignores it (a sideways swipe on the
        // dish chips should scroll them, not flip to the next tab).
        .background(GeometryReader { geo in
            Color.clear.preference(key: HorizontalScrollFrameKey.self, value: [geo.frame(in: .global)])
        })
    }

    private func dishChip(title: String, active: Bool, _ tap: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { tap() }
        } label: {
            Text(title == "All" ? title : GrocerySort.shortDishName(title))
                .font(AppFont.body(14, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 190)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(active ? AppTheme.onAccent : AppTheme.textPrimary)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(active ? AppTheme.accent : AppTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(active ? Color.clear : AppTheme.hairline, lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(title)
    }

    // MARK: Checklist (inset grouped — recipe groups or aisle groups)

    private var checklist: some View {
        List {
            if sortMode == .recipe {
                ForEach(visibleGroups, id: \.dish) { section in
                    grocerySection(title: section.dish,
                                   icon: section.dish == GrocerySort.handAddedLabel ? "pencil" : "fork.knife",
                                   items: section.items,
                                   showRecipe: false)
                }
            } else {
                ForEach(GrocerySort.groupedMerged(shownItems), id: \.aisle) { section in
                    Section {
                        ForEach(section.rows) { mergedRow($0) }
                    } header: {
                        HStack {
                            Label(section.aisle.label, systemImage: section.aisle.icon)
                            Spacer()
                            Text("\(section.rows.filter(\.checked).count)/\(section.rows.count)")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollDisabled(true)
        .frame(height: listHeight > 1 ? listHeight : estimatedListHeight)
        .padding(.horizontal, -AppSpacing.md)
    }

    private var estimatedListHeight: CGFloat {
        let sections = sortMode == .recipe ? visibleGroups.count : GrocerySort.groupedMerged(shownItems).count
        let rows = sortMode == .recipe ? shownItems.count : GrocerySort.merged(shownItems).count
        return CGFloat(rows) * 60 + CGFloat(max(sections, 1)) * 40 + 12
    }

    @ViewBuilder
    private func grocerySection(title: String, icon: String, items: [GroceryItem], showRecipe: Bool) -> some View {
        Section {
            ForEach(items) { item in
                groceryRow(item, showRecipe: showRecipe)
            }
        } header: {
            HStack {
                Label(GrocerySort.shortDishName(title), systemImage: icon)
                    .lineLimit(1)
                    .accessibilityLabel(title)
                Spacer(minLength: 8)
                Text("\(items.filter(\.checked).count)/\(items.count)")
            }
        }
    }

    // MARK: Servings (cook for N people; amounts and the cart follow)

    /// The recipe a list group came from; nil for hand-added items or a recipe no longer loaded.
    private func recipe(named dish: String) -> Recipe? {
        guard dish != GrocerySort.handAddedLabel else { return nil }
        return environment.recipes.first { $0.title == dish }
    }

    /// The recipes the Cooking-for card scales: the focused dish, or every dish on the list.
    private var servingsTargets: [Recipe] {
        if let dish = selectedDish { return recipe(named: dish).map { [$0] } ?? [] }
        return groups.compactMap { recipe(named: $0.dish) }
    }

    private func servings(of recipe: Recipe) -> Int {
        environment.groceryServings(for: recipe) ?? max(1, recipe.servings ?? 2)
    }

    /// "Rajma 6 · Korma 2": who each dish is cooked for, shown on the order card only when the
    /// dishes differ (the people button then says "Mix"), so nobody orders without seeing it.
    private var servingsMix: String? {
        guard sharedServings == nil, servingsTargets.count > 1 else { return nil }
        return servingsTargets.map { "\(GrocerySort.shortDishName($0.title)) \(servings(of: $0))" }
            .joined(separator: " · ")
    }

    /// The people count shown on the card: shared by every target, or nil when the dishes differ.
    private var sharedServings: Int? {
        let counts = Set(servingsTargets.map(servings(of:)))
        return counts.count == 1 ? counts.first : nil
    }

    private func setServings(_ count: Int, for recipes: [Recipe]) {
        let clamped = max(1, count)
        Haptics.select()
        withAnimation(AppMotion.snappy) {
            for recipe in recipes where servings(of: recipe) != clamped {
                environment.setGroceryServings(recipe: recipe, to: clamped)
            }
        }
    }

    /// Cooking-for menu: sits where the order card's icon was, so it costs no extra space.
    /// Focus a dish chip to set just that dish; on All it sets every dish.
    private var servingsMenu: some View {
        let targets = servingsTargets
        let shared = sharedServings
        let options = Array(1...12) + (shared.map { $0 > 12 ? [$0] : [] } ?? [])
        let scope = targets.count == 1 ? GrocerySort.shortDishName(targets[0].title) : "every dish"
        return Menu {
            Section(targets.count == 1 ? "Cooking \(scope) for" : "Cooking every dish for") {
            Picker("Cooking for", selection: Binding(
                get: { shared ?? 0 },
                set: { setServings($0, for: targets) })) {
                ForEach(options, id: \.self) { n in
                    Text(n == 1 ? "1 person" : "\(n) people").tag(n)
                }
            }
            .pickerStyle(.inline)
            }
        } label: {
            VStack(spacing: 0) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 11, weight: .bold))
                Text(shared.map(String.init) ?? "Mix")
                    .font(AppFont.body(shared == nil ? 11 : 15, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(shared ?? 0)))
            }
            .foregroundStyle(AppTheme.brand)
            .frame(width: 40, height: 40)
            .background(AppTheme.brand.opacity(0.16), in: Circle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel(shared.map { "Cooking for \($0), \(scope)" } ?? "Cooking for, different per dish")
        .accessibilityHint("Changes amounts and your cart")
    }

    private func groceryRow(_ item: GroceryItem, showRecipe: Bool) -> some View {
        let parts = IngredientListFormat.displayParts(item.ingredientName)
        let subtitle: AttributedString? = {
            guard showRecipe, let recipe = item.recipeName, !recipe.isEmpty else { return nil }
            return AttributedString(recipe)
        }()
        return ChecklistRow(
            title: parts.nameDashAmount ? ingredientLine(item.ingredientName, size: 17, capitalizeName: true)
                                        : AttributedString(IndianIngredientNames.shown(parts.name).capitalizedFirst),
            subtitle: subtitle,
            trailing: parts.nameDashAmount ? nil : parts.amount,
            badge: environment.isAlwaysAtHome(item) ? "At home" : nil,
            badgeIcon: "house",
            checked: item.checked
        ) {
            toggle(item)
        }
        .contextMenu { alwaysAtHomeButton(item) }
        .listRowBackground(AppTheme.surface)
        .readChecklistHeight($listHeight)
        .reportsGroceryRow(id: item.id, done: item.checked)
    }

    /// Aisle-view row. The same ingredient from several recipes is one row: a "2 recipes" tag
    /// next to the name, the dishes listed underneath, and one tick for all of them.
    private func mergedRow(_ row: GrocerySort.MergedRow) -> some View {
        let first = row.items[0]
        let parts = IngredientListFormat.displayParts(first.ingredientName)
        let amount = GrocerySort.combinedAmount(row.items.map { IngredientListFormat.displayParts($0.ingredientName).amount })
        let recipes = row.recipes
        return ChecklistRow(
            title: AttributedString(IndianIngredientNames.shown(parts.name).capitalizedFirst),
            subtitle: AttributedString(recipes.joined(separator: " · ")),
            trailing: amount,
            badge: recipes.count > 1 ? "\(recipes.count) recipes" : (environment.isAlwaysAtHome(first) ? "At home" : nil),
            badgeIcon: recipes.count > 1 ? "link" : "house",
            checked: row.checked
        ) {
            toggle(row)
        }
        .contextMenu { alwaysAtHomeButton(first) }
        .listRowBackground(AppTheme.surface)
        .readChecklistHeight($listHeight)
        .reportsGroceryRow(id: first.id, done: row.checked)
    }

    /// Long-press a row: "Always at home" for things like salt and oil. They come ticked in
    /// every dish from then on, so they never go in the cart.
    @ViewBuilder
    private func alwaysAtHomeButton(_ item: GroceryItem) -> some View {
        let on = environment.isAlwaysAtHome(item)
        Button {
            Haptics.select()
            withAnimation(AppMotion.snappy) { environment.setAlwaysAtHome(item, !on) }
        } label: {
            Label(on ? "Not always at home" : "Always at home", systemImage: on ? "house.slash" : "house")
        }
    }

    // MARK: Add row

    // Return adds the typed item; the orange + is the page's only add button.
    private var addRow: some View {
        HStack(spacing: AppSpacing.xs) {
            TextField("", text: $newItem)
                .accessibilityLabel("Add grocery item")
                .font(AppFont.body(16))
                .foregroundStyle(AppTheme.textPrimary)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit(addItem)
                .padding(.horizontal, AppSpacing.md)
                .frame(height: 46)
                .background(AppTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
                .overlay(alignment: .leading) {
                    if newItem.isEmpty {
                        CyclingPlaceholder(prefix: "Add ", phrases: Self.addHints)
                            .padding(.leading, AppSpacing.md)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    // MARK: Actions

    private func toggle(_ item: GroceryItem) {
        Haptics.toggle(!item.checked)
        withAnimation(AppMotion.snappy) {
            environment.toggleGroceryItemLocal(id: item.id)
        }
        Task { await environment.toggleGroceryItem(id: item.id, checked: !item.checked) }
        if !item.checked { offerAlwaysAtHome(item) }
    }

    private func toggle(_ row: GrocerySort.MergedRow) {
        let target = !row.checked
        Haptics.toggle(target)
        let changing = row.items.filter { $0.checked != target }
        withAnimation(AppMotion.snappy) {
            for item in changing { environment.toggleGroceryItemLocal(id: item.id) }
        }
        Task {
            for item in changing { await environment.toggleGroceryItem(id: item.id, checked: target) }
        }
        if target { offerAlwaysAtHome(row.items[0]) }
    }

    /// Right after a tick on salt, oil or a food ticked before: offer to keep it ticked for good.
    /// One small pill, once per food; it leaves on its own after 8 seconds.
    private func offerAlwaysAtHome(_ item: GroceryItem) {
        guard environment.offersAlwaysAtHome(after: item) else { return }
        withAnimation(AppMotion.snappy) { homeOffer = item }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(8))
            if homeOffer?.id == item.id { withAnimation(AppMotion.snappy) { homeOffer = nil } }
        }
    }

    private func homeOfferPill(_ item: GroceryItem) -> some View {
        let name = IndianIngredientNames.shown(IngredientListFormat.displayParts(item.ingredientName).name)
        return HStack(spacing: AppSpacing.xs) {
            Image(systemName: "house").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
            Text("Always have \(name) at home?")
                .font(AppFont.body(14, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Yes") {
                Haptics.select()
                withAnimation(AppMotion.snappy) {
                    environment.setAlwaysAtHome(item, true)
                    homeOffer = nil
                }
            }
            .font(AppFont.body(14, weight: .semibold))
            .foregroundStyle(AppTheme.brand)
            Button {
                withAnimation(AppMotion.snappy) { homeOffer = nil }
            } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Not now")
        }
        .padding(.leading, AppSpacing.md)
        .padding(.trailing, AppSpacing.xs)
        .padding(.vertical, 6)
        .background(AppTheme.surface, in: Capsule())
        .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        .padding(.horizontal, AppSpacing.md)
        .padding(.bottom, 96)   // sits just above the round + button (58 pt, 78 pt up in RootView)
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }

    private func addItem() {
        let name = newItem.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        Haptics.tap()
        withAnimation(AppMotion.snappy) {
            environment.addCustomGroceryItem(name: name)
        }
        newItem = ""
    }
}

// MARK: - Add-item sheet (opened by the context-aware + FAB on the Grocery tab)

/// Osta-style "Add item to your list" bottom sheet: one field + a round send button. Stays open so
/// you can add several items in a row; dismiss by swiping down.
struct AddGroceryItemSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var text = ""
    @FocusState private var focused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            Text("Add item to your list")
                .font(AppFont.display(20, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
            HStack(spacing: AppSpacing.xs) {
                TextField("", text: $text)
                    .accessibilityLabel("Grocery item")
                    .font(AppFont.body(17))
                    .foregroundStyle(AppTheme.textPrimary)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(add)
                    .padding(.horizontal, AppSpacing.md)
                    .frame(height: 50)
                    .background(AppTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
                    .overlay(alignment: .leading) {
                        if text.isEmpty {
                            CyclingPlaceholder(prefix: "Add ", phrases: GroceryScreen.addHints)
                                .padding(.leading, AppSpacing.md)
                                .allowsHitTesting(false)
                        }
                    }
                Button(action: add) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(AppTheme.onAccent)
                        .frame(width: 50, height: 50)
                        .background(AppTheme.accent, in: Circle())
                        .opacity(trimmed.isEmpty ? 0.5 : 1)
                }
                .buttonStyle(PressableStyle())
                .disabled(trimmed.isEmpty)
                .accessibilityLabel("Add item")
            }
        }
        .padding(AppSpacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AppTheme.background)
        .presentationDetents([.height(180)])
        .onAppear { focused = true }
    }

    private func add() {
        guard !trimmed.isEmpty else { return }
        Haptics.tap()
        withAnimation(AppMotion.snappy) { environment.addCustomGroceryItem(name: trimmed) }
        text = ""
        focused = true      // keep the keyboard up for the next item
    }
}

// MARK: - Progress ring

// MARK: - SwiftUI View Component
struct ProgressRing: View {
    let progress: Double
    let checked: Int
    let total: Int

    var body: some View {
        ZStack {
            Circle().stroke(AppTheme.separator, lineWidth: 5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(AppTheme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(AppMotion.smooth, value: progress)
            Text("\(checked)/\(total)")
                .font(AppFont.mono(11, weight: .bold))
                .foregroundStyle(AppTheme.textSecondary)
        }
    }
}

// MARK: - Empty state

// MARK: - SwiftUI View Component
struct GroceryEmptyState: View {
    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            Image(systemName: "basket")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(AppTheme.textTertiary)
            Text("Your grocery list is empty")
                .font(AppFont.body(16, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("Open a recipe and tap \u{201C}Add to Grocery\u{201D} or type an ingredient below.")
                .font(AppFont.body(14))
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, AppSpacing.xxl)
        .padding(.horizontal, AppSpacing.md)
    }
}

// MARK: - Scaffold demo items

extension GroceryItem {
    static let demo: [GroceryItem] = [
        .init(id: "1", ingredientName: "2 chicken breasts (diced)", checked: true),
        .init(id: "2", ingredientName: "200g rigatoni pasta", checked: true),
        .init(id: "3", ingredientName: "1 cup heavy cream", checked: false),
        .init(id: "4", ingredientName: "1 block paneer (cubed)", checked: false),
        .init(id: "5", ingredientName: "3 cloves garlic (minced)", checked: false),
        .init(id: "6", ingredientName: "1 bunch fresh basil", checked: false),
        .init(id: "7", ingredientName: "2 salmon fillets", checked: false),
        .init(id: "8", ingredientName: "1 jar sun-dried tomatoes", checked: false),
        .init(id: "9", ingredientName: "1 tub Greek yogurt", checked: true),
        .init(id: "10", ingredientName: "2 tbsp hot honey", checked: false),
        .init(id: "11", ingredientName: "1 can crushed tomatoes", checked: false),
        .init(id: "12", ingredientName: "1 cup panko breadcrumbs", checked: false)
    ]
}
