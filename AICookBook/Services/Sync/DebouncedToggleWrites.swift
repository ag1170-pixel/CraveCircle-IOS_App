//
//  DebouncedToggleWrites.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  One rule for every on/off button that writes to the server (follow, like, save):
//  1. The button flips on the phone right away.
//  2. Taps are allowed to settle (400 ms); then the FINAL state is sent once. Rapid taps can't
//     race each other.
//  3. If the server says no (offline, error), the phone goes back to what the server has, so the
//     two never silently disagree. A newer tap always wins over an older reply.
//  4. While a write is waiting, a server refresh must not overwrite that item (`pendingKeys`).
//

import Foundation

@MainActor
final class DebouncedToggleWrites {
    private var pending: [String: UUID] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private let delay: Duration

    init(delay: Duration = .milliseconds(400)) {
        self.delay = delay
    }

    /// Items with a write still waiting or on its way. A server refresh leaves these alone.
    var pendingKeys: Set<String> { Set(pending.keys) }

    /// Call after flipping the local state for `key`.
    /// - current: reads the local state now (on/off).
    /// - send: writes that state to the server; true when the server accepted it.
    /// - revert: puts the local state back to the given value after a failed write.
    func schedule(
        _ key: String,
        current: @escaping @MainActor () -> Bool,
        send: @escaping @MainActor (Bool) async -> Bool,
        revert: @escaping @MainActor (Bool) -> Void
    ) {
        tasks[key]?.cancel()
        let token = UUID()
        pending[key] = token
        let delay = self.delay
        tasks[key] = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let value = current()
            let accepted = await send(value)
            guard let self, self.pending[key] == token else { return }   // a newer tap took over
            self.pending[key] = nil
            self.tasks[key] = nil
            if !accepted, current() == value { revert(!value) }
        }
    }
}

/// Merge of an on/off set (likes, saves) from the server with the phone's copy.
enum ToggleSetMerge {
    /// - Returns: the set to keep, and the ids the server is missing (to send again).
    ///   Ids with a write still waiting keep their phone value: the write will settle them.
    static func merge(local: Set<String>, server: Set<String>, pending: Set<String>)
        -> (merged: Set<String>, resend: Set<String>) {
        // The server decides (owner report 2026-12-26: an unlike on the Simulator never reached the
        // phone, and the phone even sent the like back). Only a tap still on its way keeps the
        // phone's value; everything else is what the server says. A failed tap is undone by
        // DebouncedToggleWrites, so there is nothing to send again.
        let settledServer = server.subtracting(pending)
        let merged = settledServer.union(local.intersection(pending))
        return (merged, [])
    }
}
