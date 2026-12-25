//
//  CommunitySafety.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Keeps the community safe from the reader's side (App Store guideline 1.2): people you block
//  disappear from your feeds and comments, a comment you report disappears for you at once, and
//  the community rules are agreed to before the first post. Blocks live on this phone and are
//  mirrored to the server (`cravecircle.blocks`) so they follow the account; if the server can't
//  be reached the block still holds here. Reports go to `cravecircle.reports` for the team.
//

import Foundation
import Observation

/// Why someone reports a comment, recipe or person. `code` is what the reports table stores.
enum CommunityReportReason: String, CaseIterable, Identifiable {
    case spam, abusive, notFood, other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .spam: "Spam or ads"
        case .abusive: "Hurtful or abusive"
        case .notFood: "Not about food"
        case .other: "Something else"
        }
    }
    var code: String {
        switch self {
        case .spam: "spam"
        case .abusive: "harassment"
        case .notFood: "off_topic"
        case .other: "other"
        }
    }
}

@MainActor
@Observable
final class CommunitySafety {
    static let shared = CommunitySafety()

    /// Blocked handles, lowercased without "@", and the user id behind each when known.
    private(set) var blocked: [String: String] = [:]
    private(set) var hiddenCommentIds: Set<UUID> = []
    private(set) var acceptedRules: Bool

    private let defaults: UserDefaults
    /// Whose blocks these are: each account keeps its own (a friend signing in on the same phone
    /// doesn't inherit them). Set by AppEnvironment when an account's data loads.
    private var account = "guest"
    private var blockedKey: String { AccountScope.defaultsKey(userId: account, key: "community_blocked") }
    private var hiddenKey: String { AccountScope.defaultsKey(userId: account, key: "community_hidden_comments") }
    private var rulesKey: String { AccountScope.defaultsKey(userId: account, key: "community_rules_accepted") }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        acceptedRules = false
        reload()
    }

    /// Switch to an account's own blocks, hidden comments and rules agreement.
    func load(for userId: String) {
        account = userId.isEmpty ? "guest" : userId
        reload()
    }

    private func reload() {
        blocked = defaults.dictionary(forKey: blockedKey) as? [String: String] ?? [:]
        hiddenCommentIds = Set((defaults.stringArray(forKey: hiddenKey) ?? []).compactMap(UUID.init(uuidString:)))
        acceptedRules = defaults.bool(forKey: rulesKey)
    }

    // MARK: Rules everything else reads

    /// "@Chef_Amy" and "chef_amy" are the same person.
    nonisolated static func key(_ handle: String?) -> String {
        (handle ?? "").trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "@")).lowercased()
    }

    func isBlocked(_ handle: String?) -> Bool {
        let k = Self.key(handle)
        return !k.isEmpty && blocked[k] != nil
    }

    func hides(_ comment: RecipeComment) -> Bool {
        hiddenCommentIds.contains(comment.id) || isBlocked(comment.authorUsername)
    }

    func hides(_ recipe: Recipe) -> Bool { isBlocked(recipe.ownerUsername) }

    var blockedHandles: [String] { blocked.keys.sorted() }

    // MARK: Changes

    func hideComment(_ id: UUID) {
        hiddenCommentIds.insert(id)
        defaults.set(hiddenCommentIds.map(\.uuidString), forKey: hiddenKey)
    }

    func acceptRules() {
        acceptedRules = true
        defaults.set(true, forKey: rulesKey)
    }

    /// Block on this phone at once; then look up who it is, save it on the server, and tell the
    /// team (a 'user' report). Returns false only when the server part failed (the block holds).
    @discardableResult
    func block(_ handle: String, environment: AppEnvironment) async -> Bool {
        let k = Self.key(handle)
        guard !k.isEmpty, k != Self.key(environment.currentUser?.username) else { return false }
        setBlocked(k, id: blocked[k] ?? "")
        guard !environment.isGuest, let profile = await environment.fetchPublicProfile(username: k) else { return false }
        setBlocked(k, id: profile.id)
        let saved = await environment.saveBlockOnServer(userId: profile.id)
        _ = await environment.submitReport(targetType: .user, targetId: profile.id, reason: "blocked")
        return saved
    }

    func unblock(_ handle: String, environment: AppEnvironment) async {
        let k = Self.key(handle)
        let id = blocked[k]
        blocked[k] = nil
        defaults.set(blocked, forKey: blockedKey)
        if let id, !id.isEmpty, !environment.isGuest { _ = await environment.removeBlockOnServer(userId: id) }
    }

    /// At app open, signed in: add blocks saved on the server from another phone, and save any
    /// block made here that didn't reach the server (offline, or before the account existed).
    /// Never removes a block on this phone.
    func syncWithServer(_ environment: AppEnvironment) async {
        guard !environment.isGuest, let ids = await environment.blockedUserIdsOnServer() else { return }
        let onServer = Set(ids)
        let known = Set(blocked.values)
        for id in ids where !known.contains(id) {
            if let profile = await environment.fetchPublicProfileById(id), let name = profile.username {
                setBlocked(Self.key(name), id: id)
            }
        }
        for (handle, id) in blocked where id.isEmpty || !onServer.contains(id) {
            guard let profile = await environment.fetchPublicProfile(username: handle) else { continue }
            setBlocked(handle, id: profile.id)
            _ = await environment.saveBlockOnServer(userId: profile.id)
        }
    }

    private func setBlocked(_ key: String, id: String) {
        blocked[key] = id
        defaults.set(blocked, forKey: blockedKey)
    }
}
