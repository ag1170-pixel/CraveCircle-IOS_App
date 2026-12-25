//
//  SessionKeeper.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  The database sign-in pass (JWT) lasts an hour. It was renewed in only two places, so after an
//  hour every like, save, feed and community call was refused and failed silently: likes undid
//  themselves and feeds came back empty (found 2026-12-25; no like had reached the server since
//  17 Nov). Every SupabaseData call now goes through SupabaseData.send: renew a minute before the
//  pass runs out, and on a 401 renew once and retry. Renewals share one in-flight request, because
//  a refresh token works once: two renewals at the same moment could sign the person out.
//  Guardrail G30: SupabaseData talks to the network only through send.
//

import Foundation

/// When a pass needs renewing. Plain rules, tested.
enum SessionClock {
    /// Seconds before expiry at which a pass is renewed.
    static let margin: TimeInterval = 60

    /// The pass's expiry (JWT `exp`), nil when it can't be read.
    static func expiry(of token: String?) -> Date? {
        guard let token, !token.isEmpty else { return nil }
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var p = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while p.count % 4 != 0 { p += "=" }
        guard let d = Data(base64Encoded: p),
              let claims = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let exp = claims["exp"] as? Double else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    /// True when the pass is gone or within `margin` of running out.
    static func needsRenewal(_ token: String?, now: Date = Date()) -> Bool {
        guard let exp = expiry(of: token) else { return false }      // not a JWT we can read: leave it
        return exp.timeIntervalSince(now) < margin
    }
}

/// One renewal at a time, shared by everyone who asks while it runs.
actor SessionRefresher {
    static let shared = SessionRefresher()
    private var running: Task<Bool, Never>?

    func renew(_ work: @escaping @Sendable () async -> Bool) async -> Bool {
        if let running { return await running.value }
        let task = Task { await work() }
        running = task
        let ok = await task.value
        running = nil
        return ok
    }
}
