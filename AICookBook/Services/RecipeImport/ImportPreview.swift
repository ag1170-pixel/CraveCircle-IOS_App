//
//  ImportPreview.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  What the Library's glowing "importing" card shows while a reel turns into a recipe: the reel's
//  own tagline from Instagram and its cover, once the server has fetched the reel. No status
//  text, by design: the glow says "working", the tagline says which reel. Kept out of
//  AppEnvironment (which only calls `show` and `clear`).
//

import Foundation
import Observation

@MainActor
@Observable
final class ImportPreview {
    static let shared = ImportPreview()

    /// The reel's first real line ("S'mores cookie bars! 🍪"), nil until the reel is fetched.
    private(set) var tagline: String?
    /// The reel's cover, nil until known.
    private(set) var coverURL: URL?

    func show(caption: String?, siteTitle: String?, cover: String?) {
        tagline = Self.tagline(caption: caption, siteTitle: siteTitle)
        coverURL = cover.flatMap(URL.init(string:))
    }

    func clear() {
        tagline = nil
        coverURL = nil
    }

    /// The line people would recognise the reel by: the video's title when it names the dish
    /// (YouTube: "paneer bhurji recipe | how to make…" -> "Paneer Bhurji"), else the
    /// caption's first real line. Links, hashtags and @names are never shown, and a line that is
    /// mostly a link ("Written recipe: http://…") is skipped. At most `limit` characters.
    nonisolated static func tagline(caption: String?, siteTitle: String?, limit: Int = 70) -> String? {
        if let name = ReelCaption.dishName(siteTitle), let clean = readable(name) {
            return shortened(clean, to: limit)
        }
        for raw in (caption ?? "").components(separatedBy: .newlines) {
            if raw.range(of: #"https?://|www\."#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            if let clean = readable(raw) { return shortened(clean, to: limit) }
        }
        return nil
    }

    /// The words people would read: no links, hashtags or @names; nil when too little is left.
    nonisolated private static func readable(_ text: String) -> String? {
        let clean = ReelCaption.withoutHashtags(text)
            .replacingOccurrences(of: #"https?://\S+|www\.\S+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"@[\w.]+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard clean.filter(\.isLetter).count >= 3 else { return nil }
        return clean.prefix(1).uppercased() + clean.dropFirst()
    }

    nonisolated private static func shortened(_ text: String, to limit: Int) -> String {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.count > limit else { return collapsed }
        let cut = collapsed.prefix(limit)
        let atWord = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return atWord.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }
}
