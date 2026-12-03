//
//  InstamartCartSheet.swift
//  CraveCircle (AICookBook)
//
//  "Order on Instamart": turns the unchecked grocery list into a real Swiggy Instamart cart via
//  the Swiggy MCP bridge (search_products -> update_cart -> get_cart). Shows what was matched,
//  what wasn't, and the bill. Paying happens in the Swiggy app, where the same cart is waiting.
//

import SwiftUI

struct InstamartCartSheet: View {
    /// Clean product names to search (e.g. "olive oil", not "2 tbsp extra virgin olive oil").
    let names: [String]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var cart: SwiggyBridgeClient.InstamartCart?
    @State private var errorText: String?
    @State private var loading = true

    /// Swiggy's Instamart page. On a phone with Swiggy installed this opens the app's cart.
    private static let swiggyInstamart = URL(string: "https://www.swiggy.com/instamart")!

    var body: some View {
        NavigationStack {
            ScrollView {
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
            .background(AppTheme.background)
            .navigationTitle("Instamart cart")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let cart, !cart.lines.isEmpty { payBar(cart) }
            }
        }
        .task { await build() }
    }

    // MARK: States

    private var loadingState: some View {
        VStack(spacing: AppSpacing.sm) {
            ProgressView()
            Text("Finding \(names.count == 1 ? "1 item" : "\(names.count) items") on Instamart")
                .font(AppFont.body(15, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("Matching each ingredient to a product in stock near you.")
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

        VStack(alignment: .leading, spacing: 2) {
            Text(cart.lines.count == 1 ? "1 item in your cart" : "\(cart.lines.count) items in your cart")
                .font(AppFont.display(20, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
            if !cart.address.isEmpty {
                Label(cart.address, systemImage: "mappin.and.ellipse")
                    .font(AppFont.body(13))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(2)
            }
        }

        VStack(spacing: 0) {
            ForEach(Array(cart.lines.enumerated()), id: \.element.id) { index, line in
                lineRow(line)
                if index < cart.lines.count - 1 { Divider().padding(.leading, 64) }
            }
        }
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.card).stroke(AppTheme.hairline, lineWidth: 1))

        if !cart.notFound.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Not on Instamart right now")
                    .font(AppFont.body(14, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text(cart.notFound.joined(separator: ", "))
                    .font(AppFont.body(14))
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }

        if let skipped = cart.skipped, !skipped.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add these in Swiggy")
                    .font(AppFont.body(14, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text(skipped.joined(separator: ", "))
                    .font(AppFont.body(14))
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }

        if !cart.bill.isEmpty {
            VStack(spacing: AppSpacing.xs) {
                ForEach(cart.bill, id: \.self) { line in
                    HStack {
                        Text(line.label)
                        Spacer()
                        Text(line.value)
                    }
                    .font(AppFont.body(14))
                    .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .padding(AppSpacing.md)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.card).stroke(AppTheme.hairline, lineWidth: 1))
        }

        ForEach(cart.warnings.filter { !cart.isDemo || !$0.hasPrefix("Demo") }, id: \.self) { warning in
            Label(warning, systemImage: "exclamationmark.triangle")
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.textSecondary)
        }
    }

    private func lineRow(_ line: SwiggyBridgeClient.CartLine) -> some View {
        HStack(spacing: AppSpacing.sm) {
            AsyncImage(url: line.imageUrl.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: "basket")
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .frame(width: 40, height: 40)
            .background(AppTheme.accentSoft, in: RoundedRectangle(cornerRadius: AppRadius.sm))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(line.name)
                    .font(AppFont.body(15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)
                let forQuery = line.name.lowercased() == line.query.lowercased() ? "" : "for \(line.query)"
                Text([line.variant ?? "", forQuery].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(AppFont.body(12))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: AppSpacing.xs)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Self.rupees(line.price))
                    .font(AppFont.body(15, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                if line.mrp > line.price {
                    Text(Self.rupees(line.mrp))
                        .font(AppFont.body(12))
                        .strikethrough()
                        .foregroundStyle(AppTheme.textTertiary)
                }
            }
        }
        .padding(.horizontal, AppSpacing.sm)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func payBar(_ cart: SwiggyBridgeClient.InstamartCart) -> some View {
        Button {
            Haptics.success()
            openURL(Self.swiggyInstamart)
        } label: {
            HStack {
                Text("Pay on Swiggy")
                    .font(AppFont.body(16, weight: .bold))
                Spacer()
                if let toPay = cart.toPay { Text(toPay).font(AppFont.body(16, weight: .bold)) }
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(AppTheme.onBrand)
            .padding(.horizontal, AppSpacing.lg)
            .frame(height: 54)
            .background(AppTheme.brand, in: Capsule())
        }
        .buttonStyle(PressableStyle())
        .padding(.horizontal, AppSpacing.md)
        .padding(.bottom, AppSpacing.xs)
        .accessibilityHint("Opens Swiggy, where this cart is ready to check out")
    }

    // MARK: Work

    private func build() async {
        loading = true
        errorText = nil
        do {
            cart = try await SwiggyBridgeClient.instamartCart(for: names)
            Haptics.success()
        } catch {
            errorText = error.localizedDescription
        }
        loading = false
    }

    private static func rupees(_ value: Double) -> String {
        value == value.rounded() ? "₹\(Int(value))" : String(format: "₹%.2f", value)
    }
}
