//
//  SwiggyConnectSheet.swift
//  CraveCircle (AICookBook)
//
//  Shown once, before the first thing goes into a cart: each person connects their own Swiggy
//  account. They sign in on Swiggy's own page (phone number + OTP) in a web sign-in sheet;
//  CraveCircle never sees the OTP or any payment detail. Afterwards it's remembered, and
//  Profile > Swiggy account can disconnect it.
//

import AuthenticationServices
import SwiftUI

struct SwiggyConnectSheet: View {
    /// Called after the sheet closes, once the account is connected.
    let onConnected: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var working = false
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Connect your Swiggy account")
                    .font(AppFont.display(22, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("One time. Then your grocery list fills your own cart.")
                    .font(AppFont.body(14))
                    .foregroundStyle(AppTheme.textSecondary)
            }

            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                point("cart.fill", "Items go into your own Swiggy cart, at your saved address.")
                point("lock.fill", "You sign in on Swiggy with your phone number. We never see your OTP.")
                point("creditcard.fill", "You check out and pay in Swiggy. We never see your payment.")
            }
            .padding(AppSpacing.sm)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))

            if let errorText {
                Text(errorText)
                    .font(AppFont.body(13, weight: .medium))
                    .foregroundStyle(Color(hex: "D9480F"))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                Task { await connect() }
            } label: {
                HStack(spacing: 8) {
                    if working {
                        ProgressView().tint(AppTheme.onBrand)
                    }
                    Text(working ? "Waiting for Swiggy…" : "Sign in with Swiggy")
                        .font(AppFont.body(17, weight: .bold))
                }
                .foregroundStyle(AppTheme.onBrand)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(AppTheme.brand, in: RoundedRectangle(cornerRadius: AppRadius.card))
            }
            .buttonStyle(PressableStyle())
            .disabled(working)

            Button {
                startTrialUser()
            } label: {
                Text("Continue as Trial User")
                    .font(AppFont.body(15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card))
                    .overlay(RoundedRectangle(cornerRadius: AppRadius.card).stroke(AppTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(PressableStyle())
            .disabled(working)
        }
        .padding(AppSpacing.md)
        .padding(.top, AppSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AppTheme.background.ignoresSafeArea())
        .presentationDetents([.height(errorText == nil ? 454 : 494)])
        .presentationDragIndicator(.visible)
    }

    private func point(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(AppTheme.brand)
                .frame(width: 22)
            Text(text)
                .font(AppFont.body(14))
                .foregroundStyle(AppTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func startTrialUser() {
        SwiggyAccount.shared.startTrialUser()
        Haptics.success()
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            onConnected()
        }
    }

    private func connect() async {
        working = true
        errorText = nil
        defer { working = false }
        do {
            try await SwiggyAccount.shared.connect(with: webAuthenticationSession)
            Haptics.success()
            dismiss()
            Task { @MainActor in                      // let this sheet go before the next one opens
                try? await Task.sleep(for: .milliseconds(400))
                onConnected()
            }
        } catch is CancellationError {
            // closed the sign-in sheet: stay here, nothing to say
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // same, from the system sheet
        } catch {
            errorText = error.localizedDescription
        }
    }
}

/// A view modifier for "connected? go on : connect first, then go on".
extension View {
    func swiggyConnectSheet(isPresented: Binding<Bool>, onConnected: @escaping () -> Void) -> some View {
        sheet(isPresented: isPresented) {
            SwiggyConnectSheet(onConnected: onConnected)
        }
    }
}
