//
//  ImagePipeline.swift
//  CraveCircle
//
//  Created by CraveCircle team.
//
//  How recipe photos are fetched and decoded (owner report 2026-12-26: the app hung on open).
//  Every cover went through `UIImage(data:)` + `jpegData` on the main actor at full size
//  (1400 x 1400, ~8 MB of pixels each), 8 to 10 at once when Home appeared. The rules now:
//    1. Ask the server for the size the screen needs (storage render, WebP), never the original.
//    2. Decode off the main thread, straight to that size (ImageIO thumbnail, already decoded).
//    3. Never re-encode a photo on the phone: the downloaded bytes go to disk as they are.
//  Guardrail G31 keeps `UIImage(data:)` out of the rest of the app.
//

import ImageIO
import SwiftUI
import UIKit

enum ImagePipeline {
    /// Cards and rows: a two-column card is ~180 pt wide, x3 on a Pro phone.
    static let cardPixels = 720
    /// A photo that fills the screen width (recipe page, reel).
    static let fullPixels = 1290

    /// Bump when the server's resize settings change, so Cloudflare serves the new versions.
    private static let renderVersion = "1"
    private static let storageObject = "/storage/v1/object/public/"
    private static let storageRender = "/storage/v1/render/image/public/"
    private static let storageHost: String? = AppConfig.current.supabaseURL.host?.lowercased()

    /// A photo in our storage, resized by the server to `pixels` wide (WebP for this app). Photos
    /// from anywhere else come back unchanged and are shrunk on the phone instead.
    static func sized(_ url: URL, pixels: Int) -> URL {
        guard let host = url.host?.lowercased(), host == storageHost,
              url.path.hasPrefix(storageObject),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url }
        parts.path = storageRender + url.path.dropFirst(storageObject.count)
        parts.queryItems = [
            URLQueryItem(name: "width", value: String(pixels)),
            URLQueryItem(name: "quality", value: "70"),
            URLQueryItem(name: "v", value: renderVersion),
        ]
        return parts.url ?? url
    }

    /// The original photo a sized address came from (the server can't resize every file).
    static func original(of url: URL) -> URL? {
        guard url.path.hasPrefix(storageRender),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = storageObject + url.path.dropFirst(storageRender.count)
        parts.query = nil
        return parts.url
    }

    /// Decode at most `maxPixels` on the longer side, fully decoded, so drawing it later costs
    /// nothing on the main thread. Runs on a background thread (`@concurrent`).
    @concurrent
    static func decode(_ data: Data, maxPixels: Int) async -> UIImage? {
        decodeNow(data, maxPixels: maxPixels)
    }

    /// The same, for code that is already off the main thread.
    nonisolated static func decodeNow(_ data: Data, maxPixels: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    /// Memory a decoded photo takes, for cache limits.
    nonisolated static func cost(of image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 1 }
        return cg.bytesPerRow * cg.height
    }
}

extension ImagePipeline {
    /// Photos picked from the library or camera: big enough for text reading and sharing.
    static let pickedPixels = 2048

    /// True when `data` is a picture, from its header alone (no decode).
    nonisolated static func isImage(_ data: Data) -> Bool {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 0 && CGImageSourceGetType(source) != nil
    }

    /// A cheap identity for photo bytes (size + first and last bytes), for `.task(id:)`.
    nonisolated static func quickKey(_ data: Data?) -> String {
        guard let data, !data.isEmpty else { return "none" }
        let head = data.prefix(32).base64EncodedString()
        let tail = data.suffix(32).base64EncodedString()
        return "\(data.count)|\(head)|\(tail)"
    }
}

/// Photo bytes shown in a view: decoded once, off the main thread, at the size asked for.
/// Use this instead of `UIImage(data:)` inside `body` (G31), which decodes on every redraw.
struct DecodedPhoto<Content: View, Placeholder: View>: View {
    let data: Data?
    var maxPixels: Int = ImagePipeline.cardPixels
    @ViewBuilder var content: (Image) -> Content
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                content(Image(uiImage: image))
            } else {
                placeholder()
            }
        }
        .task(id: ImagePipeline.quickKey(data)) {
            guard let data else { image = nil; return }
            image = await ImagePipeline.decode(data, maxPixels: maxPixels)
        }
    }
}
