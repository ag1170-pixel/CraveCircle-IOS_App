//
//  ActivityFeed.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Rules for the rows on the Notifications page, kept out of AppEnvironment so they can be tested:
//  - Likes made close together share one row: "You liked 'Dal' and 2 others".
//  - Unliking takes the dish out of that row (and drops the row when nothing is left).
//  - A row the person has already seen is never brought back to "unread": a new like starts a new row.
//  - Rows are matched by `kind`, never by their title text.
//  - The bell's dot: unread rows, or a follow request the person hasn't seen yet.
//

import Foundation

enum ActivityFeed {
    static let likeKind = "like-bundle"
    /// Likes within this long of the last one join the same row.
    static let likeWindow: TimeInterval = 30 * 60

    static func isLikeRow(_ item: CircleNotificationItem) -> Bool {
        if item.kind == likeKind { return true }
        // Rows saved before `kind` existed.
        return item.kind == nil && item.title == "Liked Recipe" && item.symbol == "heart.fill"
    }

    /// The dishes in a like row, oldest first, most recent last.
    static func likedIds(_ item: CircleNotificationItem) -> [String] {
        if let csv = item.bundledRecipeIdsCSV, !csv.isEmpty {
            return csv.split(separator: ",").map(String.init)
        }
        if let id = item.recipeId, !id.isEmpty { return [id] }
        return []
    }

    static func likeMessage(latestTitle: String, others: Int) -> String {
        others > 0
            ? "You liked '\(latestTitle)' and \(others) other\(others == 1 ? "" : "s")"
            : "You liked '\(latestTitle)'"
    }

    /// The feed after liking `recipeId`.
    static func liking(_ recipeId: String, title: String, in items: [CircleNotificationItem],
                       now: Date = Date()) -> [CircleNotificationItem] {
        var items = items
        if let idx = items.firstIndex(where: isLikeRow),
           !items[idx].isRead,
           let when = items[idx].createdAt,
           now.timeIntervalSince(when) < likeWindow {
            var row = items.remove(at: idx)
            let ids = likedIds(row).filter { $0 != recipeId } + [recipeId]
            row.kind = likeKind
            row.bundledRecipeIdsCSV = ids.joined(separator: ",")
            row.recipeId = recipeId          // tapping opens the latest one
            row.message = likeMessage(latestTitle: title, others: ids.count - 1)
            row.createdAt = now
            row.timeAgo = "Just now"
            items.insert(row, at: 0)
            return items
        }
        var row = CircleNotificationItem(title: "Liked Recipe", message: likeMessage(latestTitle: title, others: 0),
                                         timeAgo: "Just now", symbol: "heart.fill", isRead: false,
                                         recipeId: recipeId, createdAt: now)
        row.kind = likeKind
        row.bundledRecipeIdsCSV = recipeId
        items.insert(row, at: 0)
        return items
    }

    /// The feed after unliking `recipeId`: every like row stops naming it. `title` looks up the
    /// dish a row should now lead with.
    static func unliking(_ recipeId: String, in items: [CircleNotificationItem],
                         title: (String) -> String?) -> [CircleNotificationItem] {
        items.compactMap { item in
            guard isLikeRow(item) else { return item }
            let before = likedIds(item)
            guard before.contains(recipeId) else { return item }
            let ids = before.filter { $0 != recipeId }
            guard let latest = ids.last else { return nil }
            var row = item
            row.kind = likeKind
            row.bundledRecipeIdsCSV = ids.joined(separator: ",")
            row.recipeId = latest
            row.message = likeMessage(latestTitle: title(latest) ?? "a recipe", others: ids.count - 1)
            return row
        }
    }

    /// "Just now", "5 min ago", "2 hr ago"… from the row's real time. Older rows without a time
    /// keep the text they were saved with.
    static func timeLabel(_ item: CircleNotificationItem, now: Date = Date()) -> String {
        guard let when = item.createdAt else { return item.timeAgo }
        if now.timeIntervalSince(when) < 60 { return "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: when, relativeTo: now)
    }

    // MARK: Bell dot

    /// Lit for an unread row, or for a follow request the person hasn't seen on the page yet.
    /// A request they've seen but not answered no longer keeps the dot on forever.
    static func bellIsLit(hasUnread: Bool, incomingRequestIds: [UUID], seenRequestIds: Set<String>) -> Bool {
        hasUnread || incomingRequestIds.contains { !seenRequestIds.contains($0.uuidString) }
    }

    /// Stored form of the requests seen so far (only those still waiting, so it stays small).
    static func seenRequestsValue(incomingRequestIds: [UUID]) -> String {
        incomingRequestIds.map(\.uuidString).sorted().joined(separator: ",")
    }

    static func seenRequestIds(_ stored: String) -> Set<String> {
        Set(stored.split(separator: ",").map(String.init))
    }
}
