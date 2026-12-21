//
//  ImportLiveActivity.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  The "recipe cooking" card on the Lock Screen and in the Dynamic Island. Starting one asks another
//  process and waits for its answer. That ran on the main thread each time an import moved on, so a
//  shared link froze the screen (2026-12-21). Here it waits in the background, one change at a time.
//

import ActivityKit
import Foundation

actor ImportLiveActivity {
    static let shared = ImportLiveActivity()

    typealias Content = CookingImportAttributes.ContentState
    private var activity: Activity<CookingImportAttributes>?

    /// The card for this step of the import. Nil takes every card away.
    func show(_ content: Content?) async {
        #if !targetEnvironment(macCatalyst)
        guard let content else {
            activity = nil
            for old in Activity<CookingImportAttributes>.activities { await old.end(nil, dismissalPolicy: .immediate) }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let finished = content.stage == .done || content.stage == .failed
        let card = ActivityContent(state: content, staleDate: nil)
        if let current = activity ?? Activity<CookingImportAttributes>.activities.first {
            activity = finished ? nil : current
            if finished {
                // Up long enough to tap, then it goes by itself.
                await current.end(card, dismissalPolicy: .after(.now + (content.stage == .done ? 180 : 8)))
            } else {
                await current.update(card)
            }
        } else if !finished {
            activity = try? Activity.request(attributes: CookingImportAttributes(startedAt: Date()), content: card)
        }
        #endif
    }
}
