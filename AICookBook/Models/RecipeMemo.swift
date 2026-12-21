//
//  RecipeMemo.swift
//  CraveCircle (AICookBook)
//
//  Answers worked out from a recipe's words (which meals it suits, which cuisines it is) are
//  slow: each is dozens of word searches over the title, description and every ingredient.
//  Home asked for them for every recipe on every redraw, on the main thread, which froze the
//  app for up to 1.2 s (device hang reports, 3 Dec 2026). They only change when the recipe's
//  words change, so each answer is kept here, keyed by the recipe and a hash of those words.
//

import Foundation

enum RecipeMemo {
    /// The recipe plus a hash of the words the answers are read from. An edited recipe gets a
    /// new key, so its answers are worked out again.
    struct Key: Hashable {
        let id: String
        let content: Int
    }

    static func key(for r: Recipe) -> Key {
        var h = Hasher()
        h.combine(r.title)
        h.combine(r.description)
        h.combine(r.mealTypes)
        h.combine(r.ownerUsername)   // part of the suggestion words
        h.combine(r.linesForChecks)
        return Key(id: r.id, content: h.finalize())
    }

    /// A small thread-safe table. Cleared when it grows past `limit`, which only happens after
    /// thousands of distinct recipe versions; it then refills on demand.
    final class Table<Value>: @unchecked Sendable {
        private var values: [Key: Value] = [:]
        private let lock = NSLock()
        private let limit: Int

        init(limit: Int = 5000) { self.limit = limit }

        func value(for key: Key, make: () -> Value) -> Value {
            lock.lock()
            if let hit = values[key] { lock.unlock(); return hit }
            lock.unlock()
            let made = make()   // worked out outside the lock; a rare double compute is harmless
            lock.lock()
            if values.count >= limit { values.removeAll(keepingCapacity: true) }
            values[key] = made
            lock.unlock()
            return made
        }
    }

    static let mealSlots = Table<Set<MealSlot>>()
    static let cuisineIds = Table<[String]>()
    static let courses = Table<MealCourse?>()
    static let tokens = Table<Set<String>>()

    /// Work the answers out in the background as soon as recipes arrive, so the first Home draw
    /// finds them ready instead of computing all of them on the main thread. Recipes already
    /// known cost one hash each.
    static func prewarm(_ list: [Recipe]) {
        guard !list.isEmpty else { return }
        Task.detached(priority: .utility) {
            for r in list {
                _ = r.mealSlots
                _ = RecommendationEngine.cuisineIds(for: r)
                _ = MealCourse.classify(r)
                RecommendationEngine.warmTokens(for: r)
            }
        }
    }
}
