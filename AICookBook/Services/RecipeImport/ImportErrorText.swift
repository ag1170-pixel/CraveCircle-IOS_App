//
//  ImportErrorText.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  What the import server says, in words for a cook. Pure, tested.
//

import Foundation

enum ImportErrorText {
    /// The server's answer when the app's key (IMPORT_API_KEY in Config/Local.xcconfig) is missing or old.
    static let badKey = "invalid api key"

    /// The server's own reason when it is written for people; plain words when it is a tool's log line.
    static func shown(_ message: String) -> String {
        if message == badKey {
            return "This version of CraveCircle can't import links. Update the app, or import a video from your phone instead."
        }
        if message.contains("ERROR:") {
            return "We couldn't download that video. Try again in a moment, or import a video from your phone instead."
        }
        return message
    }
}
