//
//  LaunchProfile.swift
//  CraveCircle
//
//  Created by CraveCircle team.
//
//  The signed-in profile, saved on the phone so the app opens straight to Home from what it
//  already has (owner report 2026-12-26: "whenever I open the app, it hangs"). Before this,
//  Home waited for a profile call to the server, and on a slow network that took up to
//  20 s (renewing the sign-in) + 15 s (the profile). The server check now runs after Home shows.
//

import Foundation

enum LaunchProfile {
    static let file = "last_profile.json"

    /// The saved profile, only for the account the saved sign-in belongs to.
    static func saved(for signedInId: String?) -> UserProfile? {
        pick(LocalStore.load(UserProfile.self, from: file), signedInId: signedInId)
    }

    /// Keep a real account's profile (never a guest, never another account's).
    static func remember(_ profile: UserProfile?, signedInId: String?) {
        guard let profile = pick(profile, signedInId: signedInId) else { return }
        LocalStore.save(profile, to: file)
    }

    static func forget() {
        LocalStore.delete(file)
    }

    /// Plain rule, tested: a saved profile is used only when it matches the signed-in account.
    static func pick(_ profile: UserProfile?, signedInId: String?) -> UserProfile? {
        guard let profile, let id = signedInId, !id.isEmpty,
              profile.id == id, !id.hasPrefix("guest_") else { return nil }
        return profile
    }
}
