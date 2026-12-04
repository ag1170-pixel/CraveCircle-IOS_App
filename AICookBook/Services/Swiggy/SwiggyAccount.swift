//
//  SwiggyAccount.swift
//  CraveCircle (AICookBook)
//
//  Each person fills the cart in their OWN Swiggy account. Before anything is added to a cart
//  they sign in on Swiggy's page (phone + OTP, typed by them; we never see it), in a web sign-in
//  sheet. Swiggy hands them back to our bridge, which keeps that person's Swiggy sign-in and
//  sends them back to the app (cravecircle://swiggy/connected).
//
//  How the bridge knows who is asking: this device keeps a random secret in the Keychain and
//  sends it as X-Swiggy-User. The bridge only stores a hash of it. Nothing here is the user's
//  Swiggy password or token.
//

import AuthenticationServices
import Foundation
import Observation
import Security
import SwiftUI
import UIKit

@MainActor
@Observable
final class SwiggyAccount {
    static let shared = SwiggyAccount()

    /// Last known answer, kept so the UI is right at launch before the bridge replies.
    private(set) var isConnected: Bool = UserDefaults.standard.bool(forKey: connectedKey)
    /// Local trial user bypasses Swiggy OTP login and fills a preview cart for testing handoff.
    private(set) var isTrialMode: Bool = UserDefaults.standard.bool(forKey: trialKey)
    private static let connectedKey = "swiggy_connected"
    private static let trialKey = "swiggy_trial_mode"

    private init() {}

    /// The device secret sent as X-Swiggy-User, made on first use.
    nonisolated static func deviceSecret() -> String {
        if let existing = Keychain.read() { return existing }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let secret = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        Keychain.save(secret)
        return secret
    }

    /// Ask the bridge whether this device's Swiggy sign-in is still there.
    func refresh() async {
        guard !isTrialMode else { return }
        if let connected = try? await SwiggyBridgeClient.connectionStatus() {
            setConnected(connected)
        }
    }

    /// Enable local trial mode so the cart preview and app-switch animation can be tested without Swiggy login.
    func startTrialUser() {
        setTrialMode(true)
        setConnected(true)
        SwiggyCartSync.shared.reset()
    }

    /// Open Swiggy's sign-in in a web sheet and wait until the user is back in the app.
    /// Throws `CancellationError` if they close the sheet.
    func connect(with session: WebAuthenticationSession) async throws {
        let loginURL = try await SwiggyBridgeClient.connectURL()
        // Swiggy returns to http://localhost:8787 (until it whitelists our public callback). On a
        // phone that's the phone itself: listen there while the sheet is open.
        #if targetEnvironment(simulator)
        let loopback: SwiggyLoopbackCallback? = nil
        #else
        let loopback = SwiggyLoopbackCallback(bridgeBase: SwiggyBridgeClient.baseURL)
        #endif
        defer { loopback?.stop() }
        let returned = try await session.authenticate(
            using: loginURL,
            callback: .customScheme("cravecircle"),
            preferredBrowserSession: .ephemeral,      // a fresh sign-in, no shared Safari cookies
            additionalHeaderFields: [:]
        )
        let error = URLComponents(url: returned, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "error" }?.value
        if error == "cancelled" { throw CancellationError() }
        if error != nil { throw ConnectError.failed }
        setTrialMode(false)
        setConnected(true)
    }

    /// Forget this device's Swiggy sign-in on the bridge.
    func disconnect() async {
        if !isTrialMode {
            try? await SwiggyBridgeClient.disconnect()
        }
        setTrialMode(false)
        setConnected(false)
        SwiggyCartSync.shared.reset()
    }

    /// Signing out of CraveCircle: drop the Swiggy sign-in and the device secret too, so the
    /// next person on this phone starts clean.
    func forgetDevice() async {
        await disconnect()
        Keychain.delete()
    }

    /// The bridge said this device isn't connected (sign-in expired or was removed).
    func markDisconnected() {
        setConnected(false)
    }

    private func setConnected(_ value: Bool) {
        isConnected = value
        UserDefaults.standard.set(value, forKey: Self.connectedKey)
    }

    private func setTrialMode(_ value: Bool) {
        isTrialMode = value
        UserDefaults.standard.set(value, forKey: Self.trialKey)
    }

    enum ConnectError: LocalizedError {
        case failed
        var errorDescription: String? { "Swiggy sign-in didn't finish. Please try again." }
    }

    // MARK: Keychain

    private enum Keychain {
        static let service = "com.cravecircle.swiggy"
        static let account = "device-secret"

        static func save(_ value: String) {
            delete()
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                kSecValueData as String: Data(value.utf8),
            ]
            SecItemAdd(query as CFDictionary, nil)
        }

        static func read() -> String? {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
                  let data = item as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }

        static func delete() {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            SecItemDelete(query as CFDictionary)
        }
    }
}

/// Opens Swiggy on the Instamart cart. Swiggy's iOS app claims `swiggy.com/instamart/*`
/// universal links, so with Swiggy installed this opens the Swiggy app directly; without the
/// app it falls back to `swiggy.com` in Safari.
@MainActor
enum SwiggyHandoff {
    static let instamartCart = URL(string: "https://www.swiggy.com/instamart/cart")!

    @discardableResult
    static func openInstamartCart() async -> Bool {
        if await UIApplication.shared.open(instamartCart, options: [.universalLinksOnly: true]) {
            return true
        }
        return await UIApplication.shared.open(instamartCart)
    }
}
