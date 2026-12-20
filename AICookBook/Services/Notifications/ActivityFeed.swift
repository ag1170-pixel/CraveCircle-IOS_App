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
    static let shareReceivedKind = "share-received"
    /// Likes within this long of the last one join the same row.
    static let likeWindow: TimeInterval = 30 * 60
    /// Two identical shares from the same sender to the same recipient within this window are treated
    /// as an accidental double-tap / sync echo and collapsed into one entry.
    static let shareBurstWindow: TimeInterval = 60

    static func isLikeRow(_ item: CircleNotificationItem) -> Bool {
        if item.kind == likeKind { return true }
        // Rows saved before `kind` existed.
        return item.kind == nil && item.title == "Liked Recipe" && item.symbol == "heart.fill"
    }

    static func isShareReceivedRow(_ item: CircleNotificationItem) -> Bool {
        if item.kind == shareReceivedKind { return true }
        // Legacy received-share notifications saved before `kind` / `shareId` existed.
        return item.kind == nil && item.symbol == "tray.and.arrow.down.fill"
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
        return timeLabel(for: when, now: now)
    }

    static func timeLabel(for when: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(when) < 60 { return "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: when, relativeTo: now)
    }

    // MARK: Share deduplication & timeline reconciliation

    /// Deduplicates share records by ID (case-insensitive) and collapses rapid accidental double-taps
    /// (<60s apart for the same sender, recipient, and recipe) while preserving deliberate re-shares later.
    /// Result is always sorted newest-first.
    static func dedupedShares(_ records: [SharedRecipeRecord]) -> [SharedRecipeRecord] {
        var byId: [String: SharedRecipeRecord] = [:]
        for rec in records {
            let key = rec.id.lowercased()
            if var existing = byId[key] {
                existing.fromName = existing.fromName ?? rec.fromName
                existing.fromUsername = existing.fromUsername ?? rec.fromUsername
                existing.toName = existing.toName ?? rec.toName
                existing.toUsername = existing.toUsername ?? rec.toUsername
                existing.recipeTitle = existing.recipeTitle ?? rec.recipeTitle
                existing.recipeThumbnail = existing.recipeThumbnail ?? rec.recipeThumbnail
                byId[key] = existing
            } else {
                byId[key] = rec
            }
        }
        let sorted = byId.values.sorted { a, b in
            if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            return a.id.lowercased() > b.id.lowercased()
        }
        var out: [SharedRecipeRecord] = []
        for rec in sorted {
            if let lastIdx = out.lastIndex(where: {
                $0.fromUserId.caseInsensitiveCompare(rec.fromUserId) == .orderedSame
                    && $0.toUserId.caseInsensitiveCompare(rec.toUserId) == .orderedSame
                    && $0.recipeId == rec.recipeId
                    && abs($0.createdAt.timeIntervalSince(rec.createdAt)) <= shareBurstWindow
            }) {
                out[lastIdx].fromName = out[lastIdx].fromName ?? rec.fromName
                out[lastIdx].fromUsername = out[lastIdx].fromUsername ?? rec.fromUsername
                out[lastIdx].toName = out[lastIdx].toName ?? rec.toName
                out[lastIdx].toUsername = out[lastIdx].toUsername ?? rec.toUsername
                out[lastIdx].recipeTitle = out[lastIdx].recipeTitle ?? rec.recipeTitle
                out[lastIdx].recipeThumbnail = out[lastIdx].recipeThumbnail ?? rec.recipeThumbnail
                continue
            }
            out.append(rec)
        }
        return out
    }

    /// Reconciles incoming share notifications against `sharedLog`:
    /// - Restores real `rec.createdAt` timestamps so older shares never appear under Today as "Just now".
    /// - Deduplicates concurrent/repeat sync rows and legacy pre-`shareId` cached duplicates.
    /// - Updates sender attribution ("Someone shared..." -> "Name (@handle) shared...").
    /// - Only inserts notifications for `newlyReceivedIds` (preserving "Clear all" / manual deletes).
    static func reconcilingShareNotifications(
        shares: [SharedRecipeRecord],
        newlyReceivedIds: Set<String>,
        in existing: [CircleNotificationItem],
        recipientId: String?,
        titleForRecipe: (String) -> String?,
        now: Date = Date()
    ) -> [CircleNotificationItem] {
        let canonicalShares = dedupedShares(shares).filter { rec in
            guard let recipientId, !recipientId.isEmpty else { return true }
            return rec.toUserId == recipientId || rec.toUserId == "me"
        }
        let shareById: [String: SharedRecipeRecord] = Dictionary(
            canonicalShares.map { ($0.id.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let incomingNewLower = Set(newlyReceivedIds.map { $0.lowercased() })

        func formattedMessage(for rec: SharedRecipeRecord) -> String {
            let title = rec.recipeTitle ?? titleForRecipe(rec.recipeId) ?? "a recipe"
            if let sender = rec.senderDisplay {
                return "\(sender) shared '\(title)' with you"
            }
            return "Someone shared '\(title)' with you"
        }

        var others: [CircleNotificationItem] = []
        var shareByKey: [String: CircleNotificationItem] = [:]
        var unmatchedLegacy: [CircleNotificationItem] = []

        for var item in existing {
            guard isShareReceivedRow(item) else {
                others.append(item)
                continue
            }
            let matchedRecord: SharedRecipeRecord? = {
                if let sid = item.shareId?.lowercased(), let exact = shareById[sid] {
                    return exact
                }
                if let rid = item.recipeId {
                    return canonicalShares.first {
                        $0.recipeId == rid && !incomingNewLower.contains($0.id.lowercased())
                    } ?? canonicalShares.first { $0.recipeId == rid }
                }
                return nil
            }()

            if let rec = matchedRecord {
                let key = rec.id.lowercased()
                item.kind = shareReceivedKind
                item.shareId = rec.id
                item.recipeId = rec.recipeId
                item.title = "Recipe shared with you"
                item.message = formattedMessage(for: rec)
                item.createdAt = rec.createdAt
                item.timeAgo = timeLabel(for: rec.createdAt, now: now)
                if let prev = shareByKey[key] {
                    item.isRead = prev.isRead || item.isRead
                }
                shareByKey[key] = item
            } else {
                unmatchedLegacy.append(item)
            }
        }

        for rec in canonicalShares {
            let key = rec.id.lowercased()
            guard incomingNewLower.contains(key), shareByKey[key] == nil else { continue }
            var notif = CircleNotificationItem(
                title: "Recipe shared with you",
                message: formattedMessage(for: rec),
                timeAgo: timeLabel(for: rec.createdAt, now: now),
                symbol: "tray.and.arrow.down.fill",
                isRead: false,
                recipeId: rec.recipeId,
                createdAt: rec.createdAt
            )
            notif.kind = shareReceivedKind
            notif.shareId = rec.id
            shareByKey[key] = notif
        }

        let combined = others + Array(shareByKey.values) + unmatchedLegacy
        return combined.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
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
