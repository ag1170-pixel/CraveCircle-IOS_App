//
//  GuestImportAllowance.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Owner call (2026-12-19): a guest may import 5 recipes (reel, link, web page, photo or video).
//  The 6th asks them to sign in. Signed-in accounts have no limit. Counted on this phone, once
//  per finished import, so a failed import doesn't use one up.
//

import Foundation

enum GuestImportAllowance {
    static let limit = 5
    static let storageKey = "guest_imports_used"

    static func canImport(used: Int) -> Bool { used < limit }

    static func remaining(used: Int) -> Int { max(0, limit - used) }

    static var used: Int { UserDefaults.standard.integer(forKey: storageKey) }

    static func recordImport() {
        UserDefaults.standard.set(used + 1, forKey: storageKey)
    }
}
