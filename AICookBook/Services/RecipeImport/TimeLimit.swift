//
//  TimeLimit.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  A slow download must not hold an import. On a bad connection the reel's video came at 24 KB/s and
//  "Getting the reel…" stayed for minutes, only for a cover photo (2026-12-21).
//

import Foundation

enum TimeLimit {
    /// The video is needed: the recipe is written on the screen.
    static let video = Duration.seconds(120)
    /// Only the cover: the reel's own poster is there if this takes too long.
    static let cover = Duration.seconds(20)

    /// The answer, or nil when `work` fails or isn't done in time. Late work is cancelled.
    @concurrent
    static func run<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { try? await work() }
            group.addTask { try? await Task.sleep(for: limit); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
