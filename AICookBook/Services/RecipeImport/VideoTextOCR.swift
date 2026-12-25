//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: VideoTextOCR.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Video frame OCR extractor reading on-screen ingredient text from silent cooking reels.
//
// 2. ARCHITECTURAL ROLE:
//    Samples keyframes from video files using AVAssetImageGenerator and runs Vision text recognition across frames.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "VideoTextOCR handles silent or music-only cooking reels. When a reel has no spoken voice, this engine samples video frames and reads on-screen text overlays to recover the recipe."
//
// ==============================================================================
//

//
//  VideoTextOCR.swift
//  CraveCircle (AICookBook)
//
//  Reads ON-SCREEN text from a cooking video, fully on-device with Vision. Many reels put the
//  whole recipe on screen (ingredient overlays, step captions) and have no narration and no
//  description — this rescues those: sample frames, OCR each, de-duplicate the repeated overlays.
//  Free, no server, no model to ship.
//

import Foundation
import AVFoundation
import Vision

enum VideoTextOCR {

    /// How many frames to read: one a second, at most `maxFrames`.
    static func frameCount(duration: Double, maxFrames: Int = 75) -> Int {
        max(1, min(maxFrames, Int(duration.rounded(.up))))
    }

    /// Sample up to `maxFrames` frames evenly across the clip and OCR them.
    /// Returns de-duplicated on-screen lines joined by newlines; "" on failure or no text.
    @concurrent
    static func recognizeText(url: URL, maxFrames: Int = 75) async -> String {
        let asset = AVURLAsset(url: url)
        guard
            let duration = try? await asset.load(.duration)
        else { return "" }
        let total = CMTimeGetSeconds(duration)
        guard total.isFinite, total > 0 else { return "" }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: 1080, height: 1080)

        // One frame a second: each ingredient caption is on screen for 2-3 s, so one frame every
        // ~5 s (14 frames, before 25 Dec 2026) caught one ingredient of a 68 s reel; a frame a
        // second caught all of them. Longer reels spread `maxFrames` evenly.
        let count = Self.frameCount(duration: total, maxFrames: maxFrames)
        let times: [CMTime] = (0..<count).map { i in
            let t = total * (Double(i) + 0.5) / Double(count)
            return CMTime(seconds: t, preferredTimescale: 600)
        }

        // Swift-native Vision API (iOS 18+): one reusable async request for every frame.
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        var seen = Set<String>()
        var lines: [String] = []
        for t in times {
            // AVAssetImageGenerator's async `image(at:)` replaces the callback + continuation wrapper.
            guard let cg = try? await generator.image(at: t).image,
                  let observations = try? await request.perform(on: cg) else { continue }
            for obs in observations {
                guard let top = obs.topCandidates(1).first else { continue }
                let s = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = s.lowercased()
                guard s.count >= 3, !seen.contains(key) else { continue }
                seen.insert(key)
                lines.append(s)
            }
        }
        return lines.joined(separator: "\n")
    }
}
