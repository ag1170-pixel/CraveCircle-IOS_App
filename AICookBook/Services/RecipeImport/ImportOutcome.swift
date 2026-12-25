//
//  ImportOutcome.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  How a finished import is told, the iOS way (owner call 2026-12-25: the custom "Recipe
//  Plated! · View Recipe" capsule at the top looked off). Ready: the system notification
//  "Recipe Ready" (already sent; it shows even while the app is open), a success tap, and a
//  number badge on the Home tab. While it runs: the glowing card on Home and the Live Activity.
//  Same reel again: its saved recipe opens. A problem: a standard alert.
//

import SwiftUI

enum ImportOutcome: Equatable {
    case none
    case ready(recipeId: String)
    case alreadySaved(recipeId: String)
    case savedForLater
    case noRecipe(String)
    case failed(String)

    static func of(_ state: ImportFlowState, duplicate: Bool, savedForLater: Bool) -> ImportOutcome {
        switch state {
        case .done(let id):
            return duplicate ? .alreadySaved(recipeId: id) : .ready(recipeId: id)
        case .failed(let message):
            if savedForLater { return .savedForLater }
            return noContent(message) ? .noRecipe(message) : .failed(message)
        case .idle, .submitting, .polling:
            return .none
        }
    }

    /// A calm "couldn't read a recipe" outcome vs. a real error (music/caption-less reels).
    static func noContent(_ message: String) -> Bool {
        let l = message.lowercased()
        return l.contains("couldn't find") || l.contains("no spoken") || l.contains("no recipe")
            || l.contains("readable") || l.contains("on-screen text") || l.contains("narrat")
            || l.contains("list the recipe") || l.contains("cooking video") || l.contains("enough for us to read")
    }

    var alertTitle: String? {
        switch self {
        case .savedForLater: "Saved for later"
        case .noRecipe: "No recipe found"
        case .failed: "Import didn't finish"
        case .none, .ready, .alreadySaved: nil
        }
    }

    var alertMessage: String {
        switch self {
        case .savedForLater: "We couldn't reach the kitchen. This reel will import on its own when it's back."
        case .noRecipe(let m), .failed(let m): m
        case .none, .ready, .alreadySaved: ""
        }
    }
}

extension View {
    /// Shows a finished import's problem as a standard alert, opens a reel you already saved,
    /// and clears a ready import once its notification is out.
    func importOutcome(_ environment: AppEnvironment) -> some View {
        modifier(ImportOutcomeModifier(environment: environment))
    }
}

private struct ImportOutcomeModifier: ViewModifier {
    let environment: AppEnvironment

    private var outcome: ImportOutcome {
        ImportOutcome.of(environment.importState,
                         duplicate: environment.lastImportWasDuplicate,
                         savedForLater: environment.lastImportSavedForLater)
    }

    private var alertShown: Binding<Bool> {
        Binding(get: { outcome.alertTitle != nil },
                set: { if !$0, outcome.alertTitle != nil { environment.cancelImport() } })
    }

    func body(content: Content) -> some View {
        content
            .alert(outcome.alertTitle ?? "", isPresented: alertShown) {
                Button("OK", role: .cancel) { environment.cancelImport() }
            } message: {
                Text(outcome.alertMessage)
            }
            .onChange(of: outcome) { _, now in
                switch now {
                case .ready:
                    Haptics.success()
                    // The card on Home has become the recipe and the notification is out: clear it,
                    // so the next queued reel starts.
                    environment.cancelImport()
                case .alreadySaved(let id):
                    if let recipe = environment.recipes.first(where: { $0.id == id }) {
                        environment.selectRecipe(recipe)
                    } else {
                        environment.openRecipe(id: id)
                    }
                    environment.cancelImport()
                case .failed, .noRecipe, .savedForLater:
                    Haptics.warning()
                case .none:
                    break
                }
            }
    }
}

/// The feedback sheet ("your feedback helps us make recipes better") waits until someone knows
/// the app: it was popping up on the very first imported recipe (owner call 2026-12-25).
enum ImportFeedbackRule {
    static let recipesOpenedFirst = 5

    static func mayAsk(recipesOpened: Int, importedRecently: Bool, asksInWindow: Int, maxPerWindow: Int) -> Bool {
        importedRecently && recipesOpened >= recipesOpenedFirst && asksInWindow < maxPerWindow
    }
}
