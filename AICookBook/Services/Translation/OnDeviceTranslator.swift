//
//  OnDeviceTranslator.swift
//  AICookBook
//
//  Created by CraveCircle team.
//

import Foundation
import NaturalLanguage
import Translation

/// Apple's on-device translation, used only when no CraveCircle server answers. It covers English,
/// Hindi, Spanish, French, Italian and Portuguese (not Marathi, Tamil, Telugu or Bengali, checked
/// 17 Dec 2026), and only once the language has been downloaded (Profile asks when it's picked).
/// The server's food glossary isn't here, so results are marked to be redone by the server later.
enum OnDeviceTranslator {
    static let languages: Set<AppLanguage> = [.english, .hindi, .spanish, .french, .italian, .portuguese]

    /// `texts` in `target`, same order and count; nil when the phone can't do it.
    @concurrent
    static func translate(_ texts: [String], to target: AppLanguage) async -> [String]? {
        guard languages.contains(target) else { return nil }
        let sample = texts.filter { !$0.isEmpty }.joined(separator: "\n")
        guard !sample.isEmpty else { return texts }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let detected = recognizer.dominantLanguage?.rawValue else { return nil }
        let sourceCode = String(detected.prefix(2))
        if sourceCode == target.rawValue { return texts }
        guard let source = AppLanguage(rawValue: sourceCode), languages.contains(source) else { return nil }

        let from = Locale.Language(identifier: source.rawValue)
        let to = Locale.Language(identifier: target.rawValue)
        guard await LanguageAvailability().status(from: from, to: to) == .installed else { return nil }
        let session = TranslationSession(installedSource: from, target: to, preferredStrategy: .lowLatency)
        let requests = texts.enumerated()
            .filter { !$0.element.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
        guard let responses = try? await session.translations(from: requests) else { return nil }
        var out = texts
        for response in responses {
            if let id = response.clientIdentifier, let i = Int(id), out.indices.contains(i) {
                out[i] = response.targetText
            }
        }
        return out
    }

    /// For Profile: the pair to download when a language is picked (English to it, and back).
    static func configuration(for target: AppLanguage) -> TranslationSession.Configuration? {
        guard languages.contains(target), target != .english else { return nil }
        return TranslationSession.Configuration(source: Locale.Language(identifier: "en"),
                                                target: Locale.Language(identifier: target.rawValue))
    }
}
