//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: AppConfig.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Centralized runtime configuration for backend endpoints, API keys, and environment toggles.
//
// 2. ARCHITECTURAL ROLE:
//    Defines base URLs for the homelab video-processing relay, Supabase REST and Auth endpoints, and feature flags.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "AppConfig isolates all server endpoints and environment keys into a single struct. This allows us to switch seamlessly between our Mac LAN relay during local development and our production cloud backend."
//
// ==============================================================================
//

import Foundation

struct AppConfig {
    let apiBaseURL: URL
    let supabaseURL: URL
    let supabaseAnonKey: String
    let isServiceRoleKeyConfigured: Bool
    /// Public Cloudflare tunnel to the import backend (no Tailscale needed).
    static let defaultAPIBaseURL = "https://import.cravecircle.cc"

    /// Stand-in servers, tried in order only when the main one (homelab) doesn't answer: Aditya's Mac
    /// (and any other replica) behind backup.cravecircle.cc. Info.plist API_BACKUP_URLS (comma
    /// separated) overrides it.
    static var backupAPIBaseURLs: [URL] {
        let raw = (Bundle.main.infoDictionary?["API_BACKUP_URLS"] as? String) ?? "https://backup.cravecircle.cc"
        return raw.split(separator: ",").compactMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }
    }

    /// Shared key for the import server (`import.cravecircle.cc`), sent as `X-Api-Key`.
    /// Nil when this build has none (dev server without a key). Same pattern as the
    /// Swiggy bridge key: build-time substitution into Info.plist, never a literal.
    let importAPIKey: String?
    static let privacyPolicyURL = URL(string: "https://cravecircle.cc/privacy")!
    static let termsOfServiceURL = URL(string: "https://cravecircle.cc/terms")!
    static let supportURL = URL(string: "https://cravecircle.cc/support")!

    /// Page that opens the app. cravecircle.cc/recipe currently sends people to the marketing site.
    static func recipeWebLink(_ id: String) -> String {
        "https://import.cravecircle.cc/recipe/\(id)"
    }

    static func shareHandle(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        return bare.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var current: AppConfig {
        let dict = Bundle.main.infoDictionary ?? [:]
        let env = ProcessInfo.processInfo.environment

        // Public Cloudflare tunnel to the import backend so users don't need Tailscale.
        let defaultHost = Self.defaultAPIBaseURL
        // A stale "Kitchen Server" pick (Homelab Tailscale IP, a LAN IP, or api.cravecircle.cc which
        // has no /reels endpoints) is unreachable for a normal phone and breaks imports with
        // "can't reach the recipe server". Ignore any such host and fall back to the public default.
        let rawCustom = UserDefaults.standard.string(forKey: "custom_api_url")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let customAPI: String? = {
            guard let c = rawCustom, !c.isEmpty, let host = URL(string: c)?.host else { return nil }
            return Self.isReachablePublicly(host) || Self.isSimulatorDevServer(host) ? c : nil
        }()
        let apiBaseRaw = (customAPI != nil && !customAPI!.isEmpty) ? customAPI! : ((dict["API_BASE_URL"] as? String) ?? env["API_BASE_URL"] ?? defaultHost)
        let supabaseURLRaw = (dict["SUPABASE_URL"] as? String) ?? env["SUPABASE_URL"] ?? defaultSupabaseURL
        let anonRaw = ((dict["SUPABASE_ANON_KEY"] as? String) ?? env["SUPABASE_ANON_KEY"] ?? defaultAnonKey)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let apiURL = URL(string: apiBaseRaw) ?? URL(string: defaultHost)!
        let supabaseURL = URL(string: supabaseURLRaw) ?? URL(string: defaultSupabaseURL)!
        let serviceRoleDetected = jwtRole(from: anonRaw) == "service_role"
        let safeAnonKey = serviceRoleDetected ? "" : anonRaw

        return AppConfig(
            apiBaseURL: apiURL,
            supabaseURL: supabaseURL,
            supabaseAnonKey: safeAnonKey,
            isServiceRoleKeyConfigured: serviceRoleDetected,
            importAPIKey: Self.importKey(dict: dict, env: env)
        )
    }

    // Homelab self-hosted Supabase, schema `cravecircle` (not GGSApple `public`), reached over public
    // HTTPS via the Cloudflare named tunnel `crave_circle_backend` → the isolated `cravecircle-gateway`
    // (a cravecircle-only PostgREST + shared GoTrue). No Tailscale required, and only the cravecircle
    // schema is exposed — the other schemas on the shared instance stay private.
    // Anon key is public by design (RLS-gated). Never ship service_role.
    private static let defaultSupabaseURL = "https://db.cravecircle.cc"
    private static let defaultAnonKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoiYW5vbiIsImlzcyI6InN1cGFiYXNlIiwiaWF0IjoxNzg0MzIzMjk1LCJleHAiOjIwOTk2ODMyOTV9.rfoxjE7PA4mov-tN7nebaT_BbdN5fLiiDCJDrE_kJeM"

    /// False for hosts a normal phone can't reach: loopback, LAN, Tailscale CGNAT (100.64–100.127),
    /// and api.cravecircle.cc (the go-api, which has no /reels import endpoints). Public hostnames pass.
    /// Development only: a Simulator build may use a server running on this Mac (the backup
    /// server, `tools/backup-server`) to test a real import end to end. Never on a phone or in a
    /// release build, where localhost would be the phone itself.
    static func isSimulatorDevServer(_ host: String) -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        return host == "127.0.0.1" || host == "localhost"
        #else
        return false
        #endif
    }

    static func isReachablePublicly(_ host: String) -> Bool {
        if host == "localhost" || host == "api.cravecircle.cc" { return false }
        let o = host.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4 else { return true }   // a real hostname (not a bare IP) → assume public
        switch (o[0], o[1]) {
        case (127, _), (10, _), (192, 168), (169, 254): return false
        case (172, 16...31): return false
        case (100, 64...127): return false         // Tailscale / CGNAT
        default: return true
        }
    }

    /// Import-server key: `IMPORT_API_KEY` env (dev) wins, else the Info.plist value
    /// substituted at build time. An unsubstituted `$(IMPORT_API_KEY)` (Xcode build
    /// with no Local.xcconfig entry) counts as missing, like the Swiggy bridge key.
    private static func importKey(dict: [String: Any], env: [String: String]) -> String? {
        if let fromEnv = env["IMPORT_API_KEY"]?.trimmingCharacters(in: .whitespaces), !fromEnv.isEmpty {
            return fromEnv
        }
        guard let value = dict["ImportAPIKey"] as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.hasPrefix("$(") ? nil : trimmed
    }

    private static func jwtRole(from token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload.append("=") }
        guard
            let data = Data(base64Encoded: payload),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        return json["role"] as? String
    }
}
