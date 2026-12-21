//
//  DishSpelling.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Indian dish names have no single English spelling: biryani, briyani, biriyani. Searching "briyani"
//  said "We don't have it yet" right above our Dum Biryani (2026-12-21). Pure, tested.
//

import Foundation
import os

enum DishSpelling {
    /// Two spellings of one word, or a small typing mistake.
    static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard min(a.count, b.count) >= 3, abs(a.count - b.count) <= 4 else { return false }
        let x = sound(a), y = sound(b)
        if x == y { return true }
        let shorter = min(x.count, y.count)
        // Short words one letter apart are different foods (idli, imli).
        guard shorter >= 5, x.first == y.first else { return false }
        return distance(x, y) <= (shorter >= 8 ? 2 : 1)
    }

    /// How a word sounds, so that spellings of the same dish meet: double letters count once
    /// ("panner", "daal", "tikka"), ee/i, oo/u, y/i, w/v, and the soft h ("bhindi", "kheema").
    static func sound(_ word: String) -> String {
        if let known = sounds.withLock({ $0[word] }) { return known }
        let made = readSound(word)
        sounds.withLock {
            if $0.count >= 5_000 { $0.removeAll(keepingCapacity: true) }
            $0[word] = made
        }
        return made
    }

    /// Search runs on every letter typed, over the same titles: each word is worked out once.
    private static let sounds = OSAllocatedUnfairLock(initialState: [String: String]())

    private static func readSound(_ word: String) -> String {
        var s = word.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        for (from, to) in [("ee", "i"), ("oo", "u"), ("ou", "u"), ("ck", "k"), ("ph", "f"), ("w", "v"), ("y", "i"), ("z", "j"), ("q", "k")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        var out = ""
        for c in s {
            if c == out.last { continue }
            if c == "h", let last = out.last, "bdgjkt".contains(last) { continue }
            out.append(c)
        }
        return out
    }

    /// Letters added, dropped, changed, or two neighbours swapped ("briani" for "biriani"): one each.
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty || y.isEmpty { return max(x.count, y.count) }
        var d = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count {
            for j in 1...y.count {
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[x.count][y.count]
    }
}
