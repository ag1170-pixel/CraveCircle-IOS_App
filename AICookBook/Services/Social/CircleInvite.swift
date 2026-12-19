//
//  CircleInvite.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Matching address-book names to people on CraveCircle, and the invite text. Pure, tested.
//

import Foundation

enum ContactMatch {
    /// Same person only when the whole name matches ("Priya Sharma" = "priya  sharma"), or the
    /// first and last names match ("Priya K Sharma" = "Priya Sharma"). A contact called "Mom"
    /// no longer matches every creator with "mom" somewhere in their name.
    static func isSamePerson(contactName: String, creatorName: String) -> Bool {
        let contact = words(contactName), creator = words(creatorName)
        guard !contact.isEmpty, !creator.isEmpty else { return false }
        if contact == creator { return true }
        guard contact.count >= 2, creator.count >= 2 else { return false }
        return contact.first == creator.first && contact.last == creator.last
    }

    private static func words(_ name: String) -> [String] {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace || $0 == "." })
            .map(String.init)
    }
}

enum CircleInvite {
    static let link = URL(string: "https://cravecircle.cc") ?? URL(fileURLWithPath: "/")

    /// The invite says who sent it, so the friend can find the inviter after installing.
    static func message(inviterUsername: String?) -> String {
        let base = "Cook with me on CraveCircle — my living cookbook."
        let handle = (inviterUsername ?? "").trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "@", with: "")
        guard !handle.isEmpty, handle.lowercased() != "guest" else { return base }
        return base + " Add me in the app: @\(handle)"
    }
}
