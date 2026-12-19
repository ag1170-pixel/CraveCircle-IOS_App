//
//  GroceryShoppingSettingsScreen.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Profile → Preferences → Grocery & Swiggy: how the cart is filled, and the person's own
//  Swiggy account. Swiggy branch only (feat/swiggy-fft); main has no Swiggy code.
//

import SwiftUI

struct GroceryShoppingSettingsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @AppStorage(ShopMode.storageKey) private var shopModeRaw = ""   // save money / best quality; "" = not asked yet
    @State private var showSwiggyConnect = false
    @State private var confirmSwiggyDisconnect = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.xl) {
                SettingsGroup(title: "Cart", footer: "Change it here any time.") {
                    groceryShoppingRow
                }
                SettingsGroup(title: "Account", footer: "Items go into your own Swiggy cart. You check out and pay in Swiggy.") {
                    swiggyAccountRow
                }
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.top, AppSpacing.md)
            .padding(.bottom, AppSpacing.xl)
        }
        .doodleScreenBackground()
        .scrollIndicators(.hidden)
        .navigationTitle("Grocery & Swiggy")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .tint(AppTheme.accentInk)
    }

    /// The person's own Swiggy account, which their cart is filled in. Connect or disconnect.
    private var swiggyAccountRow: some View {
        let connected = SwiggyAccount.shared.isConnected
        return SettingRow(icon: "bag.fill", title: "Swiggy account",
                          detail: connected ? "Connected" : "Not connected", tint: Color(hex: "FC8019")) {
            if connected { confirmSwiggyDisconnect = true } else { showSwiggyConnect = true }
        }
        .swiggyConnectSheet(isPresented: $showSwiggyConnect) {}
        .confirmationDialog("Disconnect your Swiggy account?", isPresented: $confirmSwiggyDisconnect,
                            titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                Task { await SwiggyAccount.shared.disconnect() }
            }
        } message: {
            Text("We'll stop filling your Swiggy cart. Your list stays. Connect again any time.")
        }
    }

    /// How the grocery cart is filled. Asked once, at the first order; changed only here.
    private var groceryShoppingRow: some View {
        let current = ShopMode(rawValue: shopModeRaw)
        return Menu {
            Picker("Grocery shopping", selection: $shopModeRaw) {
                ForEach(ShopMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.icon).tag(mode.rawValue)
                }
            }
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: "cart.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(AppTheme.brand, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Grocery shopping")
                        .font(AppFont.body(16, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(current?.detail ?? "We'll ask the first time you order.")
                        .font(AppFont.body(12))
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: AppSpacing.xs)
                Text(current?.title ?? "Not set")
                    .font(AppFont.body(14, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onChange(of: shopModeRaw) { _, _ in
            Haptics.select()
            // Refill the cart the new way.
            SwiggyCartSync.shared.follow(environment.groceryItems, baseServings: environment.groceryBaseServings)
        }
        .accessibilityLabel("Grocery shopping, \(current?.title ?? "not set")")
    }
}
