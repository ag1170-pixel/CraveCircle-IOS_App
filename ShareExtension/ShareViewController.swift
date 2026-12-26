//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: ShareViewController.swift
// ==============================================================================
//
// 1. PURPOSE:
//    iOS Share Sheet Extension enabling direct reel sharing from social apps into CraveCircle.
//
// 2. ARCHITECTURAL ROLE:
//    App extension running inside Instagram/TikTok/YouTube share sheets. Passes URLs to the app via App Group UserDefaults and deep links.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "ShareViewController is our iOS Share Extension. When a user taps Share -> CraveCircle in Instagram or YouTube, this extension extracts the URL, requests an ActivityKit Live Activity, and hands off the job to the main app via App Group storage."
//
// ==============================================================================
//

//
//  ShareViewController.swift
//  CraveCircle Share Extension
//
//  Lets users share a cooking video from Instagram / YouTube / TikTok / Facebook straight into
//  CraveCircle. It hands the link to the app (App Group stash, or deep link on free teams)
//  and dismisses; the app extracts the recipe ON-DEVICE next time it opens — the same
//  startImport path as paste-link (canonical since 2026-12-20).
//

import ImageIO
import UIKit
import UniformTypeIdentifiers
import ActivityKit

/// URL, text, and photo loaded from one share. DispatchGroup makes the writes visible before `notify`.
private final class SharedPayload {
    var url: String?
    var textURL: String?
    var image: UIImage?
}

final class ShareViewController: UIViewController {
    nonisolated static func downsampled(_ data: Data, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map { UIImage(cgImage: $0) }
    }


    // Must match AppEnvironment.appGroupID / pendingImportKey in the main app.
    private let appGroupID = (Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String)
        .flatMap { $0.hasPrefix("group.") && !$0.contains("$(") ? $0 : nil } ?? "group.com.srmist.CraveCircle"
    private let pendingKey = "pending_import_url"
    private var pendingDeepLinkURL: String?
    // No backend URL: extraction happens on-device in the main app (see deliver()).

    // MARK: UI
    private let card = UIView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let primaryButton = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        buildUI()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setState(loading: true, title: "Adding to CraveCircle…", message: "Grabbing the recipe from this reel.")
        extractSharedURL()
    }

    // MARK: Extraction

    private func extractSharedURL() {
        guard
            let item = extensionContext?.inputItems.first as? NSExtensionItem,
            let providers = item.attachments
        else { return showError("Nothing to import from this share.") }

        let urlType = UTType.url.identifier
        let textType = UTType.plainText.identifier
        let imageType = UTType.image.identifier
        let caption = item.attributedContentText?.string
        let urlProvider = providers.first { $0.hasItemConformingToTypeIdentifier(urlType) }
        let textProvider = providers.first { $0.hasItemConformingToTypeIdentifier(textType) }
        let imageProvider = providers.first { $0.hasItemConformingToTypeIdentifier(imageType) }

        if urlProvider != nil || imageProvider != nil || textProvider != nil {
            let group = DispatchGroup()
            let box = SharedPayload()
            if let urlProvider {
                group.enter()
                urlProvider.loadItem(forTypeIdentifier: urlType, options: nil) { data, _ in
                    box.url = (data as? URL)?.absoluteString ?? (data as? String)
                    group.leave()
                }
            }
            if let textProvider {
                group.enter()
                textProvider.loadItem(forTypeIdentifier: textType, options: nil) { [weak self] data, _ in
                    box.textURL = self?.firstURL(in: data as? String)
                    group.leave()
                }
            }
            if let imageProvider {
                group.enter()
                imageProvider.loadDataRepresentation(forTypeIdentifier: imageType) { data, _ in
                    // The extension has little memory: decode at most 2048 px, here on the
                    // loader's background thread, never the full photo (G31, 2026-12-26).
                    box.image = data.flatMap { Self.downsampled($0, maxPixels: 2048) }
                    group.leave()
                }
            }
            group.notify(queue: .main) { [weak self] in
                let page = box.url ?? box.textURL ?? self?.firstURL(in: caption)
                if box.image != nil {
                    self?.deliverImage(box.image, caption: caption, pageURL: page)
                } else {
                    self?.deliver(page)
                }
            }
            return
        }

        showError("Couldn't find a video link in this share.")
    }

    /// A reel link still goes to the server (audio + caption). A photo, or a post whose recipe is
    /// written on the picture, is saved for the app to read. A video link wins when both are present
    /// so a reel thumbnail does not replace the audio import.
    private func deliverImage(_ image: UIImage?, caption: String?, pageURL: String?) {
        if let pageURL, isVideoLink(pageURL) {
            deliver(pageURL)
            return
        }
        guard let image, let data = image.jpegData(compressionQuality: 0.85) else {
            if let pageURL { deliver(pageURL); return }
            showError("Couldn't read that photo.")
            return
        }
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID),
              let defaults = UserDefaults(suiteName: appGroupID) else {
            if let pageURL { deliver(pageURL); return }
            showError("Couldn't save that photo. Open CraveCircle and try again.")
            return
        }
        let file = folder.appendingPathComponent("pending-recipe-photo.jpg")
        do {
            try data.write(to: file, options: .atomic)
        } catch {
            showError("Couldn't save that photo. Open CraveCircle and try again.")
            return
        }
        defaults.set("pending-recipe-photo.jpg", forKey: "pending_import_image")
        let note = caption?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if note.isEmpty { defaults.removeObject(forKey: "pending_import_caption") }
        else { defaults.set(note, forKey: "pending_import_caption") }
        if let pageURL, !pageURL.isEmpty { defaults.set(pageURL, forKey: "pending_import_page_url") }
        else { defaults.removeObject(forKey: "pending_import_page_url") }
        defaults.removeObject(forKey: pendingKey)
        defaults.removeObject(forKey: "pending_import_job")
        setState(loading: false,
                 title: "On it!",
                 message: "We'll read the ingredients and steps on this photo when you open CraveCircle. A caption or the audio on the post is used too.",
                 systemIcon: "checkmark.circle.fill",
                 iconTint: UIColor(red: 0.42, green: 0.78, blue: 0.44, alpha: 1))
        primaryButton.setTitle("Done", for: .normal)
    }

    private var hasSharedAppGroup: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil
    }

    private func sharedDefaultsIfEntitled() -> UserDefaults? {
        guard hasSharedAppGroup else { return nil }
        return UserDefaults(suiteName: appGroupID)
    }

    private func isVideoLink(_ url: String) -> Bool {
        let u = url.lowercased()
        return u.contains("/reel") || u.contains("instagram.com/p/") || u.contains("instagram.com/share")
            || u.contains("tiktok.com") || u.contains("youtube.com")
            || u.contains("youtu.be") || u.contains("/watch")
    }

    private func firstURL(in text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.firstMatch(in: text, options: [], range: range)?.url?.absoluteString
    }

    private func deliver(_ urlString: String?) {
        guard let urlString, !urlString.isEmpty else {
            return showError("Couldn't find a video link in this share.")
        }

        // On-device import is canonical (decided 2026-12-20): the extension does NOT
        // call the server. It hands the link to the app — App Group stash when
        // entitled, `cravecircle://import?url=` deep link otherwise (free personal
        // teams have no App Groups) — and the app extracts the recipe on the phone
        // through the same startImport path as paste-link. One reel, one recipe,
        // whichever door it came through. (A Share Extension also cannot start a
        // Live Activity, so there is no progress UI to drive from here either way;
        // the main app drives that when it resumes the import.)
        if let defaults = sharedDefaultsIfEntitled() {
            defaults.set(urlString, forKey: pendingKey)
            defaults.removeObject(forKey: "pending_import_job")   // supersede any legacy server job
            showReady()
            return
        }
        pendingDeepLinkURL = urlString
        showOpenAppPrompt()
        handOffToMainApp(sharedURL: urlString) { [weak self] opened in
            guard opened else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { self?.finish() }
        }
    }

    /// Deep-link fallback when App Groups are unavailable (e.g. free personal signing teams).
    private func handOffToMainApp(sharedURL: String, completion: @escaping (Bool) -> Void) {
        var components = URLComponents()
        components.scheme = "cravecircle"
        components.host = "import"
        components.queryItems = [URLQueryItem(name: "url", value: sharedURL)]
        guard let deepLink = components.url else {
            completion(false)
            return
        }
        var responder: UIResponder? = self
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        while let current = responder {
            if current.responds(to: selector),
               let method = class_getInstanceMethod(type(of: current), selector) {
                let imp = method_getImplementation(method)
                typealias OpenFn = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, ((Bool) -> Void)?) -> Void
                let fn = unsafeBitCast(imp, to: OpenFn.self)
                fn(current, selector, deepLink as NSURL, [:] as NSDictionary) { success in
                    DispatchQueue.main.async { completion(success) }
                }
                return
            }
            responder = current.next
        }
        completion(false)
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }

    // MARK: UI state

    private func setState(loading: Bool, title: String, message: String, systemIcon: String? = nil, iconTint: UIColor = .white) {
        titleLabel.text = title
        messageLabel.text = message
        if loading {
            spinner.startAnimating()
            iconView.isHidden = true
            primaryButton.isHidden = true
        } else {
            spinner.stopAnimating()
            iconView.isHidden = systemIcon == nil
            if let systemIcon {
                iconView.image = UIImage(systemName: systemIcon)?.withConfiguration(UIImage.SymbolConfiguration(pointSize: 44, weight: .bold))
                iconView.tintColor = iconTint
            }
            primaryButton.isHidden = false
        }
    }

    private func showReady() {
        setState(loading: false,
                 title: "Saved! 🍳",
                 message: "Open CraveCircle and we'll turn this reel into a recipe on your phone — listening to the video, reading its on-screen text, and building the recipe right on your device.",
                 systemIcon: "checkmark.circle.fill",
                 iconTint: UIColor(red: 0.42, green: 0.78, blue: 0.44, alpha: 1))
        primaryButton.setTitle("Done", for: .normal)
    }

    private func showOpenAppPrompt() {
        setState(loading: false,
                 title: "Import this reel",
                 message: "Tap below to open CraveCircle and import this reel into your library.",
                 systemIcon: "arrow.up.forward.app.fill",
                 iconTint: UIColor(red: 0.92, green: 0.35, blue: 0.22, alpha: 1))
        primaryButton.setTitle("Open CraveCircle", for: .normal)
    }

    private func showError(_ message: String) {
        pendingDeepLinkURL = nil
        setState(loading: false,
                 title: "Couldn't import",
                 message: message,
                 systemIcon: "exclamationmark.triangle.fill",
                 iconTint: UIColor(red: 0.90, green: 0.35, blue: 0.30, alpha: 1))
        primaryButton.setTitle("Close", for: .normal)
    }

    @objc private func primaryTapped() {
        if let urlString = pendingDeepLinkURL {
            handOffToMainApp(sharedURL: urlString) { [weak self] opened in
                guard let self else { return }
                if opened {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { self.finish() }
                } else {
                    UIPasteboard.general.string = urlString
                    self.showError("Link copied — open CraveCircle and paste it in Add Recipe (+).")
                }
            }
            return
        }
        // Link already stashed in the App Group — just dismiss; the app imports
        // on-device when it's next opened.
        finish()
    }

    // MARK: UI build

    private func buildUI() {
        view.backgroundColor = UIColor.black.withAlphaComponent(0.4)

        card.backgroundColor = UIColor(red: 0.12, green: 0.11, blue: 0.10, alpha: 1)
        card.layer.cornerRadius = 24
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)

        spinner.color = .white
        spinner.translatesAutoresizingMaskIntoConstraints = false

        iconView.contentMode = .scaleAspectFit
        iconView.isHidden = true
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        messageLabel.font = .systemFont(ofSize: 15)
        messageLabel.textColor = UIColor.white.withAlphaComponent(0.7)
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 0
        messageLabel.translatesAutoresizingMaskIntoConstraints = false

        primaryButton.setTitle("Done", for: .normal)
        primaryButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
        primaryButton.setTitleColor(.black, for: .normal)
        primaryButton.backgroundColor = .white
        primaryButton.layer.cornerRadius = 22
        primaryButton.layer.cornerCurve = .continuous
        primaryButton.isHidden = true
        primaryButton.translatesAutoresizingMaskIntoConstraints = false
        primaryButton.addTarget(self, action: #selector(primaryTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [spinner, iconView, titleLabel, messageLabel, primaryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            card.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 360),

            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 28),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24),

            iconView.heightAnchor.constraint(equalToConstant: 48),
            primaryButton.heightAnchor.constraint(equalToConstant: 44),
            primaryButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }
}
