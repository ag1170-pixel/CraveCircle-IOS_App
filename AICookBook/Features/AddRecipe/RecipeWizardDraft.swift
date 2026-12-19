//
//  RecipeWizardDraft.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  "Write from scratch" keeps an on-phone copy of what you've typed, so closing it by accident
//  (or the app being closed) doesn't lose the recipe. One draft per account; cleared on Save or
//  when you choose Discard.
//

import Foundation

struct RecipeWizardDraft: Codable, Equatable {
    var recipe: Recipe
    var ingredientRows: [String]
    var directionRows: [String]
    var step: Int
    /// Saved cover photo file name (in the app's local store), if one was picked.
    var photoFile: String?

    /// Nothing typed or picked yet: not worth keeping.
    var isBlank: Bool {
        let blank: (String) -> Bool = { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return blank(recipe.title)
            && blank(recipe.description ?? "")
            && ingredientRows.allSatisfy(blank)
            && directionRows.allSatisfy(blank)
            && photoFile == nil
    }

    static func fileName(userId: String) -> String { "wizard_draft_\(userId).json" }
    static func photoName(userId: String) -> String { "wizard_draft_\(userId).jpg" }

    static func load(userId: String) -> RecipeWizardDraft? {
        guard let draft = LocalStore.load(RecipeWizardDraft.self, from: fileName(userId: userId)),
              !draft.isBlank else { return nil }
        return draft
    }

    /// Keeps the draft, or removes the stored copy when there is nothing in it.
    static func store(_ draft: RecipeWizardDraft, userId: String) {
        if draft.isBlank { clear(userId: userId) } else { LocalStore.save(draft, to: fileName(userId: userId)) }
    }

    static func clear(userId: String) {
        LocalStore.removeIncludingPendingWrites(fileName(userId: userId))
        LocalStore.removeIncludingPendingWrites(photoName(userId: userId))
    }
}
