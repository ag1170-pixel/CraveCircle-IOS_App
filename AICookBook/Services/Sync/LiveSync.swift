//
//  LiveSync.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Instant updates across a person's devices (owner call 2026-12-26: "we cannot ask people to
//  refresh"). How it works, in four steps:
//   1. You tap a heart (or save). The phone shows it at once and writes it to the database.
//   2. A database trigger bumps your own row in cravecircle.user_sync
//      (supabase/20261226_user_sync.sql). Nobody else can read that row.
//   3. Supabase Realtime (the homelab's supabase-realtime, over one WebSocket) tells every device
//      signed in as you that the row changed. The official library does the connection,
//      heartbeats and reconnects (supabase-swift 2.56, module Realtime).
//   4. Each device re-reads its likes and saves from the database, which stays the source of
//      truth (hydrateLikesAndSavesFromServer). The event is only a nudge.
//  Started after sign-in, stopped at sign-out, handed the new pass when the pass is renewed.
//

import Foundation
import Realtime

@MainActor
final class LiveSync {
    static let shared = LiveSync()

    private var client: RealtimeClientV2?
    private var channel: RealtimeChannelV2?
    private var listening: Task<Void, Never>?
    private var nudge: Task<Void, Never>?
    private var userId: String?

    /// Listen for changes to this account's likes and saves. Calling again for the same account
    /// keeps the connection that's there.
    func start(userId: String, supabaseURL: URL, anonKey: String,
               token: @escaping @Sendable () async -> String?,
               onChange: @escaping @MainActor () async -> Void) async {
        guard userId != self.userId || channel == nil else { return }
        await stop()
        self.userId = userId

        let client = RealtimeClientV2(
            url: supabaseURL.appending(path: "realtime/v1"),
            options: RealtimeClientOptions(headers: ["apikey": anonKey], accessToken: token))
        let channel = client.channel("cc-sync-\(userId)")
        // Set up what to listen to before joining, as the library asks.
        let changes = channel.postgresChange(UpdateAction.self, schema: "cravecircle", table: "user_sync",
                                             filter: .eq("user_id", value: userId))
        self.client = client
        self.channel = channel
        listening = Task { [weak self] in
            for await _ in changes {
                self?.changed(onChange)
            }
        }
        await channel.subscribe()
    }

    func stop() async {
        listening?.cancel()
        listening = nil
        nudge?.cancel()
        nudge = nil
        if let channel, let client { await client.removeChannel(channel) }
        channel = nil
        client = nil
        userId = nil
    }

    /// The database pass was renewed: hand the new one to the open connection.
    func passRenewed() async {
        await client?.setAuth()
    }

    /// Several changes in a row (a double tap, a save and a like) re-read once.
    private func changed(_ onChange: @escaping @MainActor () async -> Void) {
        nudge?.cancel()
        nudge = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await onChange()
        }
    }
}
