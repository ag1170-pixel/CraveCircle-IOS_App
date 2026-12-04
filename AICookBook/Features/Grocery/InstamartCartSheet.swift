//
//  InstamartCartSheet.swift
//  CraveCircle (AICookBook)
//
//  "Order on Instamart": turns the unchecked grocery list into a real Swiggy Instamart cart via
//  the Swiggy MCP bridge (search_products -> update_cart -> get_cart). Laid out like Swiggy's
//  own cart: address, savings, delivery time, items with -/+ steppers, bill details, and
//  "Open Swiggy cart", which plays the edge glow and opens that cart in the Swiggy app, where
//  the user checks out and pays. CraveCircle fills the cart; it never takes the payment.
//  Only what Swiggy MCP returns is shown: no invented coupons, tips or fees.
//

import SwiftUI

struct InstamartCartSheet: View {
    /// Clean product names to search (e.g. "olive oil", not "2 tbsp extra virgin olive oil"),
    /// each with how much the recipe needs.
    let items: [SwiggyBridgeClient.WantedItem]
    /// Where the items came from, for the first step: "Your list" or "This recipe".
    var source = "Your list"
    /// What's to buy right now, read again after "Add more items" puts something on the list.
    var currentItems: (() -> [SwiggyBridgeClient.WantedItem])? = nil
    private let mode: ShopMode = ShopMode.saved ?? .value

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppEnvironment.self) private var environment
    @State private var wanted: [SwiggyBridgeClient.WantedItem]?   // nil: still `items`
    @State private var addingMore = false
    @State private var newItem = ""
    @State private var addedName: String?           // shown while the cart takes the new item
    @FocusState private var addFieldFocused: Bool
    @State private var cart: SwiggyBridgeClient.InstamartCart?
    @State private var errorText: String?
    @State private var needsAddress = false
    @State private var showSwiggyConnect = false
    @State private var updateError: String?
    @State private var loading = true
    @State private var lastTried: Date?             // shown under an error, so a retry visibly ran
    @State private var updatingLine: String?        // spinId whose stepper is waiting on Swiggy
    @State private var handingOff = false
    @State private var itemsPopped = false
    @State private var exitStage: CartExitStage = .resting

    private static let savingsGreen = Color(hex: "1BA672")

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        if let cart, cart.savings > 0 {
                            savingsStrip(cart.savings)
                                .modifier(CartSlotModifier(index: 0, appeared: itemsPopped,
                                                           exitStage: exitStage, reduceMotion: reduceMotion))
                        }
                        VStack(alignment: .leading, spacing: AppSpacing.md) {
                            if loading {
                                loadingState
                            } else if let errorText {
                                errorState(errorText)
                            } else if let cart {
                                cartContent(cart)
                            }
                        }
                        .padding(AppSpacing.md)
                        .padding(.bottom, AppSpacing.xl)
                    }
                }
                .background(AppTheme.background)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let cart, !cart.lines.isEmpty {
                        payBar(cart) { withAnimation(AppMotion.smooth) { proxy.scrollTo("bill", anchor: .top) } }
                            .modifier(CartSlotModifier(index: cart.lines.count + 5, appeared: itemsPopped,
                                                       exitStage: exitStage, reduceMotion: reduceMotion))
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .principal) { addressTitle }
            }
        }
        .task { await build() }
        .onChange(of: cart != nil, initial: true) { _, hasCart in
            guard hasCart else { itemsPopped = false; return }
            triggerItemsPop()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, !handingOff, exitStage != .resting else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82)) {
                exitStage = .resting
            }
        }
        // Swiggy was busy and the background sync tried again on its own: show that cart.
        .onChange(of: SwiggyCartSync.shared.phase) { _, phase in
            let sync = SwiggyCartSync.shared
            guard phase == .ready, sync.isReady(for: toBuy, mode: mode), let ready = sync.cart else { return }
            withAnimation(AppMotion.smooth) {
                cart = ready
                errorText = nil
                updateError = nil
                loading = false
            }
        }
        .swiggyConnectSheet(isPresented: $showSwiggyConnect) { Task { await build() } }
    }

    // MARK: Header

    private var addressTitle: some View {
        VStack(spacing: 1) {
            HStack(spacing: 5) {            // not a Label: toolbars show a Label as its icon only
                Image(systemName: "house.fill").font(.system(size: 12, weight: .bold))
                Text("Your cart")
            }
            .font(AppFont.body(14, weight: .bold))
            .foregroundStyle(AppTheme.textPrimary)
            if let address = cart?.address, !address.isEmpty {
                Text(address)
                    .font(AppFont.body(11))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: 260)
        .accessibilityElement(children: .combine)
    }

    private func savingsStrip(_ amount: Double) -> some View {
        Text("\(Self.rupees(amount)) saved on this order")
            .font(AppFont.body(14, weight: .bold))
            .foregroundStyle(Self.savingsGreen)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(Self.savingsGreen.opacity(0.14))
    }

    /// The whole idea in one row: your list went into your Swiggy cart; you check out in Swiggy.
    /// CraveCircle never takes the payment.
    private var handoffSteps: some View {
        HStack(spacing: 6) {
            step(source, done: true)
            stepJoin
            step("Added to cart", done: true)
            stepJoin
            step("Check out in Swiggy", number: 3)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(source) is in your cart. Next, check out in Swiggy.")
    }

    /// Which way the cart was filled. Not a switch: the choice is asked once and lives in Profile.
    private var modeLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: mode.icon).foregroundStyle(AppTheme.brand)
            Text(mode.title).foregroundStyle(AppTheme.textPrimary)
            Text("· change in Profile").foregroundStyle(AppTheme.textTertiary)
        }
        .font(AppFont.body(13, weight: .semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func step(_ title: String, done: Bool = false, number: Int = 0) -> some View {
        HStack(spacing: 5) {
            ZStack {
                Circle().fill(done ? Self.savingsGreen : AppTheme.brand)
                if done {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy))
                } else {
                    Text("\(number)").font(AppFont.body(11, weight: .bold))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 18, height: 18)
            Text(title)
                .font(AppFont.body(12, weight: done ? .semibold : .bold))
                .foregroundStyle(done ? AppTheme.textSecondary : AppTheme.textPrimary)
                .lineLimit(1)
        }
        .fixedSize()
    }

    private var stepJoin: some View {
        Capsule().fill(AppTheme.hairline).frame(height: 2).frame(minWidth: 8, maxWidth: 22)
    }

    // MARK: States

    private var loadingState: some View {
        VStack(spacing: AppSpacing.sm) {
            ProgressView()
            Text("Filling your cart…")
                .font(AppFont.body(15, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
            Text(toBuy.count == 1 ? "Finding it in stock near you, so you don't have to search."
                                  : "Finding all \(toBuy.count) ingredients in stock near you, so you don't have to search.")
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, AppSpacing.xxl)
    }

    private func errorState(_ text: String) -> some View {
        VStack(spacing: AppSpacing.sm) {
            Image(systemName: needsAddress ? "mappin.and.ellipse" : "wifi.exclamationmark")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
            Text(text)
                .font(AppFont.body(15))
                .foregroundStyle(AppTheme.textPrimary)
                .multilineTextAlignment(.center)
            if let lastTried {
                Text("Last tried at \(lastTried.formatted(date: .omitted, time: .shortened))")
                    .font(AppFont.body(12))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            if needsAddress {
                // Swiggy asks for an address on its cart page; back here, Try again fills the cart.
                Button("Open Swiggy") { Task { await SwiggyHandoff.openInstamartCart() } }
                    .font(AppFont.body(15, weight: .bold))
                    .padding(.top, AppSpacing.xs)
                Button("Try again") { Task { await build() } }
                    .font(AppFont.body(14, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
            } else if SwiggyAccount.shared.isConnected {
                Button("Try again") { Task { await build() } }
                    .font(AppFont.body(15, weight: .bold))
                    .padding(.top, AppSpacing.xs)
            } else {
                Button("Connect Swiggy") { showSwiggyConnect = true }
                    .font(AppFont.body(15, weight: .bold))
                    .padding(.top, AppSpacing.xs)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, AppSpacing.xxl)
    }

    // MARK: Cart

    @ViewBuilder
    private func cartContent(_ cart: SwiggyBridgeClient.InstamartCart) -> some View {
        let baseAfterItems = cart.lines.count + 2
        if cart.isDemo {
            Label("Sample prices. Sign in to Swiggy on the bridge for your real cart.", systemImage: "info.circle")
                .font(AppFont.body(13, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(AppSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.accentSoft, in: RoundedRectangle(cornerRadius: AppRadius.sm))
                .modifier(CartSlotModifier(index: 0, appeared: itemsPopped,
                                           exitStage: exitStage, reduceMotion: reduceMotion))
        }

        if !cart.lines.isEmpty {
            handoffSteps
                .modifier(CartSlotModifier(index: 1, appeared: itemsPopped,
                                           exitStage: exitStage, reduceMotion: reduceMotion))
            modeLabel
                .modifier(CartSlotModifier(index: 1, appeared: itemsPopped,
                                           exitStage: exitStage, reduceMotion: reduceMotion))
        }

        if cart.lines.isEmpty {
            Text(cart.warnings.first ?? "Your cart is empty.")
                .font(AppFont.body(15))
                .foregroundStyle(AppTheme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, AppSpacing.xl)
        } else {
            itemsCard(cart)
                .modifier(CartSlotModifier(index: baseAfterItems, appeared: itemsPopped,
                                           exitStage: exitStage, reduceMotion: reduceMotion))
        }

        if let updateError {
            Label(updateError, systemImage: "exclamationmark.triangle")
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.destructive)
        }

        if !cart.notFound.isEmpty {
            infoCard(title: "Not on Instamart right now", body: cart.notFound.joined(separator: ", "))
                .modifier(CartSlotModifier(index: baseAfterItems + 1, appeared: itemsPopped,
                                           exitStage: exitStage, reduceMotion: reduceMotion))
        }
        if let skipped = cart.skipped, !skipped.isEmpty {
            infoCard(title: "Add these in Swiggy", body: skipped.joined(separator: ", "))
                .modifier(CartSlotModifier(index: baseAfterItems + 1, appeared: itemsPopped,
                                           exitStage: exitStage, reduceMotion: reduceMotion))
        }

        if !cart.bill.isEmpty {
            billCard(cart)
                .id("bill")
                .modifier(CartSlotModifier(index: baseAfterItems + 2, appeared: itemsPopped,
                                           exitStage: exitStage, reduceMotion: reduceMotion))
        }

        ForEach(cart.warnings.filter { !$0.hasPrefix("Demo") && !cart.lines.isEmpty }, id: \.self) { warning in
            Label(warning, systemImage: "exclamationmark.triangle")
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.textSecondary)
                .modifier(CartSlotModifier(index: baseAfterItems + 3, appeared: itemsPopped,
                                           exitStage: exitStage, reduceMotion: reduceMotion))
        }

        if !cart.lines.isEmpty {
            (Text("Note: ").foregroundStyle(AppTheme.destructive).bold()
                + Text("Swiggy orders can't be cancelled once they're packed for delivery."))
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(AppSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
                .modifier(CartSlotModifier(index: baseAfterItems + 3, appeared: itemsPopped,
                                           exitStage: exitStage, reduceMotion: reduceMotion))
        }
    }

    private func itemsCard(_ cart: SwiggyBridgeClient.InstamartCart) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: AppSpacing.xs) {
                if let eta = cart.eta {
                    Text(eta.capitalized)
                        .font(AppFont.display(18, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Label("Superfast", systemImage: "bolt.fill")
                        .font(AppFont.body(11, weight: .bold))
                        .foregroundStyle(Self.savingsGreen)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Self.savingsGreen.opacity(0.12), in: Capsule())
                }
                Spacer()
                Text(cart.lines.count == 1 ? "1 item" : "\(cart.lines.count) items")
                    .font(AppFont.body(13))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.top, AppSpacing.md)
            .padding(.bottom, AppSpacing.xs)

            ForEach(Array(cart.lines.enumerated()), id: \.element.id) { index, line in
                lineRow(line, in: cart)
                    .modifier(CartSlotModifier(index: index + 2, appeared: itemsPopped,
                                               exitStage: exitStage, reduceMotion: reduceMotion))
            }

            addMoreRow
        }
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.card).stroke(AppTheme.hairline, lineWidth: 1))
    }

    /// "Forgot something? Add more items" opens a field right here: what you type goes on your
    /// grocery list and into this cart, without leaving the sheet.
    @ViewBuilder
    private var addMoreRow: some View {
        if addingMore {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack(spacing: AppSpacing.xs) {
                    TextField("", text: $newItem)
                        .accessibilityLabel("Add an item")
                        .font(AppFont.body(15))
                        .foregroundStyle(AppTheme.textPrimary)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($addFieldFocused)
                        .onSubmit(addMore)
                        .padding(.horizontal, AppSpacing.md)
                        .frame(height: 44)
                        .background(AppTheme.background, in: Capsule())
                        .overlay(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
                        .overlay(alignment: .leading) {
                            if newItem.isEmpty {   // same rotating hint as the grocery list
                                CyclingPlaceholder(prefix: "Add ", phrases: GroceryScreen.addHints,
                                                   font: AppFont.body(15))
                                    .padding(.leading, AppSpacing.md)
                                    .allowsHitTesting(false)
                            }
                        }
                    Button(action: addMore) {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(AppTheme.onBrand)
                            .frame(width: 44, height: 44)
                            .background(AppTheme.brand, in: Circle())
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(newItem.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("Add to list and cart")
                }
                if let addedName {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Adding \(addedName) to your cart…")
                    }
                    .font(AppFont.body(12, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                } else {
                    Text("It goes on your grocery list too.")
                        .font(AppFont.body(12))
                        .foregroundStyle(AppTheme.textTertiary)
                }
            }
            .padding(AppSpacing.md)
            .transition(.opacity)
        } else {
            Button {
                withAnimation(AppMotion.snappy) { addingMore = true }
                addFieldFocused = true
            } label: {
                (Text("Forgot something? ").foregroundStyle(AppTheme.textSecondary)
                    + Text("Add more items").foregroundStyle(AppTheme.textPrimary).bold())
                    .font(AppFont.body(14))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, AppSpacing.md)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Type an item to add it to your list and this cart")
        }
    }

    private var toBuy: [SwiggyBridgeClient.WantedItem] { wanted ?? items }

    private func addMore() {
        let name = newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Haptics.tap()
        environment.addCustomGroceryItem(name: name)
        newItem = ""
        // Same items the list now shows to buy; a dish-filtered cart keeps its dish and adds this.
        var next = currentItems?() ?? toBuy
        for extra in GrocerySort.cartItems([name]) where !next.contains(where: { $0.name == extra.name }) {
            next.append(extra)
        }
        wanted = next
        addedName = name
        Task {
            await build()
            addedName = nil
        }
    }

    private func lineRow(_ line: SwiggyBridgeClient.CartLine, in cart: SwiggyBridgeClient.InstamartCart) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            AsyncImage(url: line.imageUrl.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: "basket")
                    .font(.system(size: 20))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .frame(width: 56, height: 56)
            .background(AppTheme.accentSoft, in: RoundedRectangle(cornerRadius: AppRadius.tile))
            // Swiggy's own offer on this pack (MRP vs today's price), the way Instamart tags it.
            .overlay(alignment: .topLeading) {
                if let off = Self.percentOff(line) {
                    Text("\(off)% OFF")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(Self.savingsGreen, in: UnevenRoundedRectangle(
                            topLeadingRadius: AppRadius.tile, bottomTrailingRadius: 6))
                        .fixedSize()
                }
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(line.name)
                    .font(AppFont.body(15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)
                // What the dish needs, then what this many packs give you, compared.
                if let need = line.need, !need.isEmpty {
                    Text("Need \(Self.needLabel(need))")
                        .font(AppFont.body(13, weight: .bold))
                        .foregroundStyle(Self.savingsGreen)
                }
                if let fit = Self.packFit(line) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: fit.covers ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(fit.covers ? Self.savingsGreen : Self.shortAmber)
                        Text(fit.text)
                            .foregroundStyle(fit.covers ? AppTheme.textSecondary : Self.shortAmber)
                    }
                    .font(AppFont.body(12, weight: .semibold))
                    .contentTransition(.numericText())
                    .accessibilityElement(children: .combine)
                } else if let pack = Self.packText(line) {
                    Text(pack)
                        .font(AppFont.body(12))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                if let note = line.stockNote {
                    Text(note)
                        .font(AppFont.body(12, weight: .semibold))
                        .foregroundStyle(Self.shortAmber)
                }
                if !line.name.lowercased().contains(line.query.lowercased()) {
                    Text("for \(line.query)")
                        .font(AppFont.body(12))
                        .foregroundStyle(AppTheme.textTertiary)
                }
            }
            Spacer(minLength: AppSpacing.xs)
            VStack(alignment: .trailing, spacing: 6) {
                stepper(line, in: cart)
                HStack(spacing: 4) {
                    if line.mrp > line.price {
                        Text(Self.rupees(line.mrp * Double(line.quantity)))
                            .font(AppFont.body(12))
                            .strikethrough()
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                    Text(Self.rupees(line.price * Double(line.quantity)))
                        .font(AppFont.body(15, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Self.priceLabel(line))
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 10)
    }

    /// Whole-percent discount Swiggy gives on this pack; nil when there is none (or under 1%).
    static func percentOff(_ line: SwiggyBridgeClient.CartLine) -> Int? {
        guard line.mrp > 0, line.mrp > line.price else { return nil }
        let off = Int(((line.mrp - line.price) / line.mrp * 100).rounded())
        return off >= 1 ? off : nil
    }

    private static func priceLabel(_ line: SwiggyBridgeClient.CartLine) -> String {
        let now = rupees(line.price * Double(line.quantity))
        guard let off = percentOff(line) else { return now }
        return "\(now), \(off) percent off \(rupees(line.mrp * Double(line.quantity)))"
    }

    private func stepper(_ line: SwiggyBridgeClient.CartLine, in cart: SwiggyBridgeClient.InstamartCart) -> some View {
        let atMax = line.maxQuantity.map { line.quantity >= $0 } ?? false
        let busy = updatingLine != nil
        return HStack(spacing: 0) {
            Button { Task { await change(line, by: -1, in: cart) } } label: {
                Image(systemName: "minus").frame(width: 32, height: 34)
            }
            .accessibilityLabel(line.quantity == 1 ? "Remove \(line.name)" : "One less \(line.name)")
            ZStack {
                if updatingLine == line.spinId {
                    ProgressView().controlSize(.small)
                } else {
                    Text("\(line.quantity)").font(AppFont.body(15, weight: .bold))
                }
            }
            .frame(width: 26)
            .accessibilityLabel("Quantity \(line.quantity)")
            Button { Task { await change(line, by: 1, in: cart) } } label: {
                Image(systemName: "plus").frame(width: 32, height: 34)
            }
            .disabled(atMax)
            .accessibilityLabel("One more \(line.name)")
        }
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(Self.savingsGreen)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.sm))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.sm).stroke(AppTheme.hairline, lineWidth: 1))
        .disabled(busy)
        .opacity(busy && updatingLine != line.spinId ? 0.5 : 1)
        .buttonStyle(.plain)
    }

    private func infoCard(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(AppFont.body(14, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
            Text(body)
                .font(AppFont.body(14))
                .foregroundStyle(AppTheme.textSecondary)
        }
        .padding(AppSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
    }

    private func billCard(_ cart: SwiggyBridgeClient.InstamartCart) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Text("BILL DETAILS")
                .font(AppFont.body(13, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(AppTheme.textSecondary)
            ForEach(cart.bill, id: \.self) { line in
                HStack {
                    Text(line.label)
                    Spacer()
                    Text(line.value)
                        .foregroundStyle(line.value.uppercased() == "FREE" ? Self.savingsGreen : AppTheme.textPrimary)
                }
                .font(AppFont.body(14))
                .foregroundStyle(AppTheme.textPrimary)
            }
            DashedLine()
                .stroke(AppTheme.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .frame(height: 1)
            if let toPay = cart.toPay {
                HStack {
                    Text("To Pay")
                    Spacer()
                    Text(toPay)
                }
                .font(AppFont.body(16, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
            }
        }
        .padding(AppSpacing.md)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.card).stroke(AppTheme.hairline, lineWidth: 1))
    }

    private func payBar(_ cart: SwiggyBridgeClient.InstamartCart, viewBill: @escaping () -> Void) -> some View {
        VStack(spacing: 6) {
            // Only true on a live cart: the demo basket never reaches Swiggy.
            if !cart.isDemo {
                Label(cart.lines.count == 1 ? "Your item is already in your Swiggy cart"
                                            : "All \(cart.lines.count) items are already in your Swiggy cart",
                      systemImage: "checkmark.circle.fill")
                    .font(AppFont.body(12, weight: .semibold))
                    .foregroundStyle(Self.savingsGreen)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            payRow(cart, viewBill: viewBill)
            Text("You check out and pay in Swiggy. CraveCircle never sees your payment.")
                .font(AppFont.body(11))
                .foregroundStyle(AppTheme.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.top, AppSpacing.sm)
        .padding(.bottom, AppSpacing.xs)
        .background(AppTheme.surface.shadow(.drop(color: .black.opacity(0.08), radius: 8, y: -2)))
    }

    private func payRow(_ cart: SwiggyBridgeClient.InstamartCart, viewBill: @escaping () -> Void) -> some View {
        HStack(spacing: AppSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(cart.toPay ?? Self.rupees(cart.itemTotal))
                    .font(AppFont.display(20, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Button("VIEW DETAILED BILL", action: viewBill)
                    .font(AppFont.body(11, weight: .bold))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            Button {
                Task { await proceedToPay() }
            } label: {
                HStack(spacing: 6) {
                    Text("Open Swiggy cart")
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 13, weight: .heavy))
                }
                    .font(AppFont.body(17, weight: .bold))
                    .foregroundStyle(AppTheme.onBrand)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(AppTheme.brand, in: RoundedRectangle(cornerRadius: AppRadius.card))
            }
            .buttonStyle(PressableStyle())
            .disabled(handingOff || updatingLine != nil)
            .accessibilityHint("Opens your Swiggy cart. You check out and pay in Swiggy.")
        }
    }

    // MARK: Work

    /// Usually instant: the cart was filled in the background when the list changed
    /// (SwiggyCartSync). Otherwise this joins that build, or starts one (a recipe's items).
    private func build() async {
        errorText = nil
        needsAddress = false
        let sync = SwiggyCartSync.shared
        if sync.isReady(for: toBuy, mode: mode), let ready = sync.cart {
            cart = ready
            loading = false
            return
        }
        loading = cart == nil          // adding one more item keeps the cart on screen
        let started = ContinuousClock.now
        // A newer build (the list changed while we waited) cancels the one we joined: join again.
        for _ in 0..<3 {
            do {
                cart = try await sync.cart(for: toBuy, mode: mode)
                Haptics.success()
                break
            } catch is CancellationError {
                if Task.isCancelled { break }        // the sheet itself went away
                continue
            } catch {
                // With a cart already on screen (adding one more item), keep it and say so below.
                if case .noAddress? = error as? SwiggyBridgeClient.BridgeError { needsAddress = true }
                if cart == nil {
                    // A fast failure would only flash the spinner; hold it long enough to see.
                    try? await Task.sleep(until: started + .milliseconds(900))
                    errorText = error.localizedDescription
                    lastTried = .now
                    Haptics.warning()
                } else {
                    updateError = error.localizedDescription
                }
                break
            }
        }
        loading = false
    }

    /// -/+ : send the whole cart with the new quantity; Swiggy answers with the new bill.
    private func change(_ line: SwiggyBridgeClient.CartLine, by delta: Int,
                        in cart: SwiggyBridgeClient.InstamartCart) async {
        guard updatingLine == nil else { return }
        Haptics.select()
        var lines = cart.lines
        guard let index = lines.firstIndex(where: { $0.spinId == line.spinId }) else { return }
        lines[index].quantity = max(0, line.quantity + delta)
        if lines[index].quantity == 0 { lines.remove(at: index) }
        updatingLine = line.spinId
        updateError = nil
        do {
            let updated = SwiggyAccount.shared.isTrialMode
                ? SwiggyBridgeClient.updateTrialCart(lines)
                : try await SwiggyBridgeClient.updateCart(lines)
            withAnimation(AppMotion.snappy) { self.cart = updated }
            SwiggyCartSync.shared.remember(updated)
        } catch {
            updateError = error.localizedDescription
        }
        updatingLine = nil
    }

    private func triggerItemsPop() {
        itemsPopped = false
        if reduceMotion {
            itemsPopped = true
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                itemsPopped = true
            }
        }
    }

    /// Pops each card/item out of its slot and eases them rightward one by one toward Swiggy.
    private func proceedToPay() async {
        guard !handingOff else { return }
        handingOff = true
        Haptics.success()
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.18)) { exitStage = .fallingDown }
            try? await Task.sleep(for: .milliseconds(200))
        } else {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.68)) {
                exitStage = .poppingOut
            }
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(.timingCurve(0.42, 0.0, 0.85, 0.35, duration: 0.50)) {
                exitStage = .fallingDown
            }
            let cascadeTail = min(Double((cart?.lines.count ?? 0) + 5) * 65, 500)
            try? await Task.sleep(for: .milliseconds(Int(460 + cascadeTail)))
        }
        await SwiggyHandoff.openInstamartCart()
        // If handoff kept us in-app (e.g. simulator/cancelled), pop cards back into their slots.
        try? await Task.sleep(for: .milliseconds(350))
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84)) {
            exitStage = .resting
        }
        handingOff = false
    }

    /// "5" -> "5 pcs", "1" -> "1 pc"; amounts with a unit ("300g", "2 cups") stay as they are.
    private static func needLabel(_ need: String) -> String {
        guard let count = Double(need.trimmingCharacters(in: .whitespaces)) else { return need }
        return count == 1 ? "\(need) pc" : "\(need) pcs"
    }

    private static let shortAmber = Color(hex: "E8A23A")

    /// Swiggy's pack size as it names it: "Pack: 160 g × 2". Nil when Swiggy gave none (demo).
    private static func packText(_ line: SwiggyBridgeClient.CartLine) -> String? {
        guard let variant = line.variant?.trimmingCharacters(in: .whitespaces), !variant.isEmpty else { return nil }
        return "Pack: " + variant.replacingOccurrences(of: " x ", with: " × ")
    }

    /// What the packs in the cart add up to against what the recipe needs:
    /// "You get 400 g" (covers it) or "You get 200 g · 100 g short". Nil when either amount
    /// can't be read (counts like "5 pcs", or a pack Swiggy names without a weight).
    static func packFit(_ line: SwiggyBridgeClient.CartLine) -> (text: String, covers: Bool)? {
        guard let pack = line.packAmount, pack > 0, let need = line.needAmount, need > 0 else { return nil }
        let unit = line.packUnit ?? "g"
        let total = pack * Double(line.quantity)
        let get = line.quantity > 1 ? "You get \(amount(total, unit)) (\(line.quantity) × \(amount(pack, unit)))"
                                    : "You get \(amount(total, unit))"
        if total >= need * 0.98 { return (get, true) }
        return ("\(get) · \(amount(need - total, unit)) short", false)
    }

    /// 400 -> "400 g", 1500 -> "1.5 kg", 250 ml -> "250 ml", 1000 ml -> "1 L".
    static func amount(_ value: Double, _ unit: String) -> String {
        let big = unit == "ml" ? "L" : "kg"
        func trim(_ v: Double) -> String {
            v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v).replacingOccurrences(of: ".0", with: "")
        }
        return value >= 1000 ? "\(trim(value / 1000)) \(big)" : "\(trim(value.rounded())) \(unit)"
    }

    private static func rupees(_ value: Double) -> String {
        value == value.rounded() ? "₹\(Int(value))" : String(format: "₹%.2f", value)
    }
}

private enum CartExitStage: Equatable {
    case resting
    case poppingOut
    case fallingDown
}

private struct CartSlotModifier: ViewModifier {
    let index: Int
    let appeared: Bool
    let exitStage: CartExitStage
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let appearStagger = min(Double(index) * 0.035, 0.24)
        let exitStagger = min(Double(index) * 0.065, 0.50)

        if reduceMotion {
            content.opacity(appeared && exitStage == .resting ? 1 : 0)
        } else {
            let scale: CGFloat = switch exitStage {
            case .resting:     appeared ? 1.0 : 0.90
            case .poppingOut:  1.04
            case .fallingDown: 0.90
            }
            let xOffset: CGFloat = switch exitStage {
            case .resting:     0
            case .poppingOut:  -6
            case .fallingDown: 440
            }
            let yOffset: CGFloat = switch exitStage {
            case .resting:     appeared ? 0 : 16
            case .poppingOut:  -8
            case .fallingDown: 110
            }
            let tilt: Double = switch exitStage {
            case .resting:     0
            case .poppingOut:  -1.6
            case .fallingDown: 5.5
            }
            let opacity: Double = switch exitStage {
            case .resting:     appeared ? 1 : 0
            case .poppingOut:  1
            case .fallingDown: 0
            }
            let exitAnimation: Animation = exitStage == .poppingOut
                ? .spring(response: 0.34, dampingFraction: 0.68).delay(exitStagger * 0.5)
                : .timingCurve(0.42, 0.0, 0.85, 0.35, duration: 0.50).delay(exitStagger)

            content
                .scaleEffect(scale)
                .rotationEffect(.degrees(tilt))
                .offset(x: xOffset, y: yOffset)
                .shadow(
                    color: .black.opacity(exitStage == .poppingOut ? 0.14 : 0),
                    radius: exitStage == .poppingOut ? 12 : 0,
                    y: exitStage == .poppingOut ? 6 : 0
                )
                .opacity(opacity)
                .animation(exitAnimation, value: exitStage)
                .animation(
                    .spring(response: 0.42, dampingFraction: 0.78).delay(appearStagger),
                    value: appeared
                )
        }
    }
}

private struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
