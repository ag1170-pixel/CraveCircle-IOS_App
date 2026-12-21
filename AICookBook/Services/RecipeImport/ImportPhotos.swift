//
//  ImportPhotos.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Shrinks and saves the photos of a photo import, away from the main thread: six camera photos
//  encoded there froze the screen.
//

import UIKit

enum ImportPhotos {
    /// Saves each photo under its name; returns the names that were written.
    @concurrent
    static func save(_ photos: [UIImage], as names: [String]) async -> [String] {
        zip(photos, names).compactMap { photo, name in
            guard let data = photo.jpegData(compressionQuality: 0.8) else { return nil }
            let small = ImageDownscale.jpeg(from: data, maxPixel: 720, quality: 0.6) ?? data
            return LocalStore.saveData(small, to: name) == nil ? nil : name
        }
    }
}
