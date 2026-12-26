//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: APIClient.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Thread-safe HTTP network client implemented as a Swift Actor.
//
// 2. ARCHITECTURAL ROLE:
//    Handles REST communication with backend services for grocery sync, profile management, and recipe endpoints.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "APIClient is built as a Swift actor to guarantee thread safety. Because multiple concurrent tasks can initiate network requests, the actor prevents race conditions by ensuring only one request touches internal state at a time."
//
// ==============================================================================
//

import Foundation

// MARK: - Thread-Safe Actor (Protects concurrent state from data races)
actor APIClient {
    private let config: AppConfig
    private let tokenStore: TokenStore

    init(config: AppConfig, tokenStore: TokenStore) {
        self.config = config
        self.tokenStore = tokenStore
    }

    // MARK: Which server

    /// The main server (homelab) first, then the stand-ins. A server that doesn't answer is skipped
    /// for a minute. A path a stand-in doesn't have just fails there, as it would have anyway.
    private var servers: [URL] { [config.apiBaseURL] + AppConfig.backupAPIBaseURLs.filter { $0 != config.apiBaseURL } }
    private var downUntil: [URL: Date] = [:]
    private var activeBaseURL: URL?

    /// The server that answered last: media it hands out (a reel's audio) is fetched from it.
    func currentBaseURL() -> URL { activeBaseURL ?? config.apiBaseURL }

    /// True when any server answers /health (and remembers which).
    func serverReachable() async -> Bool {
        for base in servers {
            var request = URLRequest(url: base.appending(path: "health"))
            request.timeoutInterval = 8
            if let (_, response) = try? await AppNetwork.session.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200 {
                activeBaseURL = base
                downUntil[base] = nil
                return true
            }
            downUntil[base] = Date().addingTimeInterval(60)
        }
        return false
    }

    /// No server answered (phone offline, homelab or tunnel down), as opposed to a request the
    /// server refused. Gateway and tunnel errors count; other server errors don't.
    nonisolated static func serverUnreachable(_ error: Error) -> Bool {
        var inner = error
        if case APIError.networkError(let wrapped) = error { inner = wrapped }
        if let urlError = inner as? URLError {
            let down: Set<URLError.Code> = [.notConnectedToInternet, .timedOut, .cannotConnectToHost, .cannotFindHost,
                                            .networkConnectionLost, .dnsLookupFailed, .badServerResponse]
            return down.contains(urlError.code)
        }
        if case APIError.serverError(let message) = error, let code = Int(message.filter(\.isNumber)) {
            return [502, 503, 504].contains(code) || (520...530).contains(code)
        }
        return false
    }

    func fetchGroceryList() async throws -> [GroceryItem] {
        return try await request(path: "grocery-list")
    }

    func toggleGroceryItem(id: String, checked: Bool) async throws -> GroceryItem {
        let payload = ["checked": checked]
        return try await request(path: "grocery-list/\(id)", method: "PATCH", body: payload)
    }

    func fetchProfile() async throws -> UserProfile {
        try await request(path: "profile")
    }

    func addRecipeToGroceryList(recipeId: String) async throws -> [GroceryItem] {
        let url = config.apiBaseURL.appending(path: "grocery-list/\(recipeId)")
        return try await request(url: url, method: "POST")
    }

    func fetchRecipes(limit: Int, offset: Int) async throws -> [Recipe] {
        var components = URLComponents(url: config.apiBaseURL.appending(path: "recipes"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "limit", value: "\(limit)"),
            URLQueryItem(name: "offset", value: "\(offset)")
        ]
        guard let url = components?.url else { throw APIError.serverError("Invalid recipes URL") }
        return try await request(url: url)
    }

    func fetchRecipe(id: String) async throws -> Recipe {
        let url = config.apiBaseURL.appending(path: "recipes/\(id)")
        return try await requestSingle(url: url)
    }

    struct ReelDownloadResult: Decodable {
        let mediaId: String
        let title: String?
        let caption: String?
        let author: String?
        let thumbnail: String?
        let downloadUrl: String
    }

    /// `audioOnly` fetches the reel's audio for on-device listening. Pass false only when the
    /// phone still needs picture (on-screen OCR or a cover frame).
    func downloadReel(url: String, audioOnly: Bool = true) async throws -> ReelDownloadResult {
        struct Body: Encodable {
            let url: String
            let audio_only: Bool
        }
        // The server downloads the reel inline (metadata + media, no job), so this gets a
        // longer budget than a normal API call — its own yt-dlp timeout is 45s.
        return try await request(path: "reels/download", method: "POST", body: Body(url: url, audio_only: audioOnly), timeout: 90)
    }

    struct TranslateTextResult: Decodable { let texts: [String] }
    /// Translate a list of strings into the user's language (used to bring an on-device-extracted
    /// recipe into the chosen language). Returns the originals on any failure.
    func translateTexts(_ texts: [String], target: String) async throws -> [String] {
        struct Body: Encodable {
            let texts: [String]
            let target_language: String
        }
        let resp: TranslateTextResult = try await request(
            path: "translate-text", method: "POST", body: Body(texts: texts, target_language: target))
        return resp.texts
    }

    func deleteRecipe(id: String) async throws {
        let _: [String: String] = try await request(path: "recipes/\(id)", method: "DELETE", body: nil as String?)
    }

    func submitFeedback(type: String, content: String, email: String? = nil, handle: String? = nil) async throws {
        let payload: [String: String] = [
            "type": type,
            "content": content,
            "email": email ?? "",
            "user_handle": handle ?? ""
        ]
        let _: [String: String] = try await request(path: "feedback", method: "POST", body: payload)
    }

    /// Admin inbox. Recipe reports use type `recipe_report`; `content` is the user's note plus the recipe.
    func fetchFeedback() async throws -> [AdminFeedback] {
        try await request(path: "admin/feedback")
    }

    func submitImport(url: String, targetLanguage: String) async throws -> ImportSubmitResponse {
        // target_language: the user's preferred recipe language — the pipeline transcribes
        // the reel, detects the source language, and translates into this before storing.
        let payload = ["url": url, "target_language": targetLanguage]
        return try await request(path: "reels/import", method: "POST", body: payload)
    }

    func fetchImportJob(jobId: String) async throws -> ImportJob {
        let url = config.apiBaseURL.appending(path: "reels/import/\(jobId)")
        return try await requestSingle(url: url)
    }

    /// Register this device's APNs token with the server so it can push "your recipe is ready" when
    /// a background (share-extension) import finishes. Authenticated request → the server ties the
    /// token to the current user. No-op server-side until APNs is configured (paid Apple account).
    func registerDevice(apnsToken: String, environment: String) async throws {
        struct Body: Encodable {
            let apns_token: String
            let platform: String
            let environment: String   // "sandbox" (dev) or "production"
        }
        let _: [String: String] = try await request(
            path: "devices", method: "POST",
            body: Body(apns_token: apnsToken, platform: "ios", environment: environment))
    }

    private func request<T: Decodable>(path: String, method: String = "GET", body: Encodable? = nil, timeout: TimeInterval = 20) async throws -> T {
        let now = Date()
        let up = servers.filter { (downUntil[$0] ?? .distantPast) <= now }
        var lastError: Error = APIError.serverError("Server error (503)")
        for base in up.isEmpty ? servers : up {
            do {
                let value: T = try await request(url: base.appending(path: path), method: method, body: body, timeout: timeout)
                activeBaseURL = base
                downUntil[base] = nil
                return value
            } catch where Self.serverUnreachable(error) {
                downUntil[base] = Date().addingTimeInterval(60)   // try the next server
                lastError = error
            }
        }
        throw lastError
    }

    private func requestSingle<T: Decodable>(url: URL) async throws -> T {
        let data = try await requestData(url: url, method: "GET", body: nil)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decodeSingle(data, decoder: decoder)
    }

    private func request<T: Decodable>(url: URL, method: String = "GET", body: Encodable? = nil, timeout: TimeInterval = 20) async throws -> T {
        let data = try await requestData(url: url, method: method, body: body, timeout: timeout)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decodingError(error)
        }
    }

    /// The import server returns user-facing reasons as `{"detail": "..."}` (its 400s
    /// from yt-dlp failures). Surface that text instead of a bare status code, so a
    /// private/login-walled reel explains itself instead of a generic import failure.
    private static func serverDetail(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let detail = obj["detail"] as? String,
              !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return detail
    }

    private func requestData(url: URL, method: String, body: Encodable?, timeout: TimeInterval = 20, didRetryAfterRefresh: Bool = false) async throws -> Data {
        let token = tokenStore.readAccessToken()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let key = config.importAPIKey, !key.isEmpty {
            request.setValue(key, forHTTPHeaderField: "X-Api-Key")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            request.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }

        do {
            let (data, response) = try await AppNetwork.session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw APIError.serverError("Invalid response") }
            guard (200..<300).contains(http.statusCode) else {
                switch http.statusCode {
                case 401:
                    // The app's own key was refused, not the person's sign-in. Refreshing the session
                    // can't help, and a failed refresh would sign them out.
                    if Self.serverDetail(from: data) == ImportErrorText.badKey {
                        throw APIError.serverError(ImportErrorText.badKey)
                    }
                    guard !didRetryAfterRefresh else { throw APIError.unauthorized }
                    let refreshed = try await refreshAccessTokenIfNeeded()
                    guard refreshed else { throw APIError.unauthorized }
                    return try await requestData(url: url, method: method, body: body, timeout: timeout, didRetryAfterRefresh: true)
                case 403: throw APIError.forbidden
                case 404: throw APIError.notFound
                default: throw APIError.serverError(Self.serverDetail(from: data) ?? "Server error (\(http.statusCode))")
                }
            }
            return data
        } catch let api as APIError {
            throw api
        } catch {
            throw APIError.networkError(error)
        }
    }

    private func refreshAccessTokenIfNeeded() async throws -> Bool {
        guard
            let refreshToken = tokenStore.readRefreshToken(),
            !refreshToken.isEmpty,
            !config.supabaseAnonKey.isEmpty,
            !config.isServiceRoleKeyConfigured
        else {
            tokenStore.clearSession()
            return false
        }

        let endpoint = config.supabaseURL.appending(path: "auth/v1/token")
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "grant_type", value: "refresh_token")]
        guard let url = components?.url else {
            tokenStore.clearSession()
            return false
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["refresh_token": refreshToken])

        do {
            let (data, response) = try await AppNetwork.session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                tokenStore.clearSession()
                return false
            }
            let decoder = JSONDecoder()
            let session = try decoder.decode(AuthSession.self, from: data)
            tokenStore.saveSession(accessToken: session.accessToken, refreshToken: session.refreshToken)
            return true
        } catch {
            tokenStore.clearSession()
            return false
        }
    }
}

struct AdminFeedback: Decodable, Identifiable, Hashable {
    let id: Int
    let type: String
    let userHandle: String?
    let content: String?
    let email: String?
    let createdAt: String?
}

private struct AnyEncodable: Encodable {
    private let encodeImpl: (Encoder) throws -> Void

    init(_ wrapped: Encodable) {
        self.encodeImpl = wrapped.encode
    }

    func encode(to encoder: Encoder) throws {
        try encodeImpl(encoder)
    }
}

private func decodeSingle<T: Decodable>(_ data: Data, decoder: JSONDecoder) throws -> T {
    if let obj = try? decoder.decode(T.self, from: data) {
        return obj
    }
    let arr = try decoder.decode([T].self, from: data)
    guard let first = arr.first else {
        throw APIError.serverError("Expected non-empty response array")
    }
    return first
}
