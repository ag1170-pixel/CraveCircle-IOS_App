//
//  SpokenLanguage.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Which language to listen in. Reading the caption's language loads a small AI model the first time;
//  that ran on the main thread and froze the screen right after a link was shared (2026-12-21).
//

import Foundation
import NaturalLanguage

enum SpokenLanguage {
    /// Best-guess speech-recognition locale for a reel, inferred from its caption/title language
    /// (captions usually match the spoken audio). Only returns a locale the on-device recognizer
    /// actually supports; otherwise en-US — the most common cooking-reel language and most robust
    /// recognizer. This picks the language to LISTEN in; the recipe's output language is separate.
    @concurrent
    static func speechLocale(forHint hint: String) async -> String {
        let fallback = "en-US"
        let text = hint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 12 else { return fallback }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let code = recognizer.dominantLanguage?.rawValue else { return fallback }
        // NL language codes ("en","ta","hi"…) → a speech locale with a region.
        let map: [String: String] = [
            "en": "en-US", "ta": "ta-IN", "hi": "hi-IN", "te": "te-IN", "bn": "bn-IN",
            "mr": "mr-IN", "kn": "kn-IN", "ml": "ml-IN", "gu": "gu-IN", "pa": "pa-IN",
            "es": "es-ES", "fr": "fr-FR", "it": "it-IT", "pt": "pt-BR", "de": "de-DE",
            "ar": "ar-SA", "ja": "ja-JP", "ko": "ko-KR", "zh": "zh-CN", "ru": "ru-RU",
        ]
        let candidate = map[code] ?? fallback
        if candidate != fallback, await OnDeviceTranscriber.isSupported(localeID: candidate) {
            return candidate
        }
        return fallback
    }
}
