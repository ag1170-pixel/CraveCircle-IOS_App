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

    /// The line people would recognise the reel by: the caption's first line that isn't only
    /// hashtags or @mentions, else the site title when it names the dish ("Video by …" doesn't).
    /// At most `limit` characters, cut at a word.
    nonisolated static func tagline(caption: String?, siteTitle: String?, limit: Int = 70) -> String? {
        let lines = (caption ?? "").components(separatedBy: .newlines)
        for raw in lines {
            let line = ReelCaption.withoutHashtags(raw)
                .replacingOccurrences(of: #"@[\w.]+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.contains(where: \.isLetter) else { continue }
            return shortened(line, to: limit)
        }
        return ReelCaption.dishTitle(siteTitle).map { shortened($0, to: limit) }
    }

    nonisolated private static func shortened(_ text: String, to limit: Int) -> String {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.count > limit else { return collapsed }
        let cut = collapsed.prefix(limit)
        let atWord = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return atWord.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }
}
