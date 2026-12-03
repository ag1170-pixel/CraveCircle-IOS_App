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

    @Environment(\.dismiss) private var dismiss
    @State private var cart: SwiggyBridgeClient.InstamartCart?
    @State private var errorText: String?
    @State private var updateError: String?
    @State private var loading = true
    @State private var updatingLine: String?        // spinId whose stepper is waiting on Swiggy
    @State private var handingOff = false
    @State private var payButtonFrame: CGRect?     // window coordinates; the glow grows from here

    private static let savingsGreen = Color(hex: "1BA672")

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        if let cart, cart.savings > 0 { savingsStrip(cart.savings) }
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
            Text(items.count == 1 ? "Finding it in stock near you, so you don't have to search."
                                  : "Finding all \(items.count) ingredients in stock near you, so you don't have to search.")
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, AppSpacing.xxl)
    }

    private func errorState(_ text: String) -> some View {
        VStack(spacing: AppSpacing.sm) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
            Text(text)
                .font(AppFont.body(15))
                .foregroundStyle(AppTheme.textPrimary)
                .multilineTextAlignment(.center)
            Button("Try again") { Task { await build() } }
                .font(AppFont.body(15, weight: .bold))
                .padding(.top, AppSpacing.xs)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, AppSpacing.xxl)
    }

    // MARK: Cart

    @ViewBuilder
    private func cartContent(_ cart: SwiggyBridgeClient.InstamartCart) -> some View {
        if cart.isDemo {
            Label("Sample prices. Sign in to Swiggy on the bridge for your real cart.", systemImage: "info.circle")
                .font(AppFont.body(13, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(AppSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.accentSoft, in: RoundedRectangle(cornerRadius: AppRadius.sm))
        }

        if !cart.lines.isEmpty { handoffSteps }

        if cart.lines.isEmpty {
            Text(cart.warnings.first ?? "Your cart is empty.")
                .font(AppFont.body(15))
                .foregroundStyle(AppTheme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, AppSpacing.xl)
        } else {
            itemsCard(cart)
        }

        if let updateError {
            Label(updateError, systemImage: "exclamationmark.triangle")
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.destructive)
        }

        if !cart.notFound.isEmpty {
            infoCard(title: "Not on Instamart right now", body: cart.notFound.joined(separator: ", "))
        }
        if let skipped = cart.skipped, !skipped.isEmpty {
            infoCard(title: "Add these in Swiggy", body: skipped.joined(separator: ", "))
        }

        if !cart.bill.isEmpty { billCard(cart).id("bill") }

        ForEach(cart.warnings.filter { !$0.hasPrefix("Demo") && !cart.lines.isEmpty }, id: \.self) { warning in
            Label(warning, systemImage: "exclamationmark.triangle")
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.textSecondary)
        }

        if !cart.lines.isEmpty {
            (Text("Note: ").foregroundStyle(AppTheme.destructive).bold()
                + Text("Swiggy orders can't be cancelled once they're packed for delivery."))
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(AppSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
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

            ForEach(cart.lines) { line in
                lineRow(line, in: cart)
            }

            Button { dismiss() } label: {
                (Text("Forgot something? ").foregroundStyle(AppTheme.textSecondary)
                    + Text("Add more items").foregroundStyle(AppTheme.textPrimary).bold())
                    .font(AppFont.body(14))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, AppSpacing.md)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Goes back to your grocery list")
        }
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.card).stroke(AppTheme.hairline, lineWidth: 1))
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
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(line.name)
                    .font(AppFont.body(15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)
                // What the dish needs, then the pack Swiggy sells ("Need 300g · 200 g pack").
                if let need = line.need, !need.isEmpty {
                    let needText = Text("Need \(Self.needLabel(need))").foregroundStyle(Self.savingsGreen).bold()
                    let packSuffix = Text(packText(line).map { " · \($0)" } ?? "").foregroundStyle(AppTheme.textSecondary)
                    Text("\(needText)\(packSuffix)")
                        .font(AppFont.body(13))
                } else if let pack = packText(line) {
                    Text(pack)
                        .font(AppFont.body(13))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                if line.name.lowercased() != line.query.lowercased() {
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
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 10)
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
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { payButtonFrame = $0 }
            .disabled(handingOff || updatingLine != nil)
            .accessibilityHint("Opens your Swiggy cart. You check out and pay in Swiggy.")
        }
    }

    // MARK: Work

    private func build() async {
        loading = true
        errorText = nil
        do {
            cart = try await SwiggyBridgeClient.instamartCart(for: items)
            Haptics.success()
        } catch {
            errorText = error.localizedDescription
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
            let updated = try await SwiggyBridgeClient.updateCart(lines)
            withAnimation(AppMotion.snappy) { self.cart = updated }
        } catch {
            updateError = error.localizedDescription
        }
        updatingLine = nil
    }

    /// The glow grows out of the button to the screen edges, then Swiggy opens on this cart (the app if installed, else the website).
    private func proceedToPay() async {
        guard !handingOff else { return }
        handingOff = true
        Haptics.success()
        await EdgeGlow.play(from: payButtonFrame, originCornerRadius: AppRadius.card)
        await SwiggyHandoff.openInstamartCart()
        await EdgeGlow.dismiss()
        handingOff = false
    }

    /// "5" -> "5 pcs", "1" -> "1 pc"; amounts with a unit ("300g", "2 cups") stay as they are.
    private static func needLabel(_ need: String) -> String {
        guard let count = Double(need.trimmingCharacters(in: .whitespaces)) else { return need }
        return count == 1 ? "\(need) pc" : "\(need) pcs"
    }

    /// Swiggy's pack size, e.g. "200 g pack". Nil when Swiggy gave none (and in demo).
    private func packText(_ line: SwiggyBridgeClient.CartLine) -> String? {
        guard let variant = line.variant?.trimmingCharacters(in: .whitespaces), !variant.isEmpty else { return nil }
        return variant.lowercased().contains("pack") ? variant : "\(variant) pack"
    }

    private static func rupees(_ value: Double) -> String {
        value == value.rounded() ? "₹\(Int(value))" : String(format: "₹%.2f", value)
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
