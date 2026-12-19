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
#if XTOOL_WSL
import _AuthenticationServices_SwiftUI // Xcode loads this overlay itself
#endif
import Foundation
import Observation
import Security
import SwiftUI

@MainActor
@Observable
final class SwiggyAccount {
    static let shared = SwiggyAccount()

    /// Last known answer, kept so the UI is right at launch before the bridge replies.
    private(set) var isConnected: Bool = UserDefaults.standard.bool(forKey: connectedKey)
    private static let connectedKey = "swiggy_connected"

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
        if let connected = try? await SwiggyBridgeClient.connectionStatus() {
            setConnected(connected)
        }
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
        setConnected(true)
    }

    /// Forget this device's Swiggy sign-in on the bridge.
    func disconnect() async {
        try? await SwiggyBridgeClient.disconnect()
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
