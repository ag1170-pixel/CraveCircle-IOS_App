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
    /// One waiting reel as its card on Home shows it.
    struct Waiting: Identifiable, Equatable {
        let link: String
        /// "Up next", "3rd in line", or "Waiting for connection" (saved while no server answered).
        let status: String
        /// "Instagram reel", "YouTube video"…, the card's bottom line until the reel is fetched.
        let source: String
        var id: String { link }
    }

    /// Every reel waiting behind the one importing now, in the order they'll run, each once:
    /// the queue first, then the ones saved for when a server is back.
    static func waiting(queue: [String], offline: [String]) -> [Waiting] {
        var seen = Set<String>(), out: [Waiting] = []
        for link in queue + offline {
            let key = ReelURL.canonicalKey(link) ?? link.trimmingCharacters(in: .whitespacesAndNewlines)
            guard seen.insert(key).inserted else { continue }
            let inQueue = queue.contains(link)
            let position = out.filter { $0.status != offlineStatus }.count + 2   // the running one is 1st
            out.append(Waiting(link: link, status: inQueue ? place(position) : offlineStatus, source: source(of: link)))
        }
        return out
    }

    static let offlineStatus = "Waiting for connection"

    static func place(_ n: Int) -> String {
        if n == 2 { return "Up next" }
        let suffix: String
        switch (n % 100, n % 10) {
        case (11...13, _): suffix = "th"
        case (_, 1): suffix = "st"
        case (_, 2): suffix = "nd"
        case (_, 3): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix) in line"
    }

    static func source(of link: String) -> String {
        let l = link.lowercased()
        if l.contains("instagram.com") { return "Instagram reel" }
        if l.contains("youtube.com") || l.contains("youtu.be") { return "YouTube video" }
        if l.contains("tiktok.com") { return "TikTok video" }
        if l.contains("facebook.com") || l.contains("fb.watch") { return "Facebook video" }
        return "Recipe link"
    }

    /// `links` without any other copy of `link` (same reel by canonical key, else same text).
    static func without(_ link: String, in links: [String]) -> [String] {
        let key = ReelURL.canonicalKey(link) ?? link.trimmingCharacters(in: .whitespacesAndNewlines)
        return links.filter { (ReelURL.canonicalKey($0) ?? $0.trimmingCharacters(in: .whitespacesAndNewlines)) != key }
    }
}
