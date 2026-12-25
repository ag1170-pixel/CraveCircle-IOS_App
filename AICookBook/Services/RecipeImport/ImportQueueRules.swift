//
//  ImportQueueRules.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  One reel imports once. A link saved for later (no server) and the same link shared again
//  showed "1 more waiting" and imported twice (found 25 Dec 2026). When a link starts, every other
//  copy of that reel leaves the queues, whatever tracking the share added.
//

import Foundation

enum ImportQueueRules {
    /// `links` without any other copy of `link` (same reel by canonical key, else same text).
    static func without(_ link: String, in links: [String]) -> [String] {
        let key = ReelURL.canonicalKey(link) ?? link.trimmingCharacters(in: .whitespacesAndNewlines)
        return links.filter { (ReelURL.canonicalKey($0) ?? $0.trimmingCharacters(in: .whitespacesAndNewlines)) != key }
    }
}
