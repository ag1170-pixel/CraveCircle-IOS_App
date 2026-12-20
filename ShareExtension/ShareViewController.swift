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
//  CraveCircle. It fires the import on the SERVER and dismisses — the server transcribes in the
//  background whether or not the app is open, then (once APNs is configured) pushes "recipe ready".
//  No app switch, exactly like sharing IG → WhatsApp. The URL is also stashed in the App Group as a
//  fallback so the app still picks it up on next open before push is live.
//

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

    // Must match AppEnvironment.appGroupID / pendingImportKey in the main app.
    private let appGroupID = "group.com.anassyed.AICookBook"
    private let pendingKey = "pending_import_url"
    private var pendingDeepLinkURL: String?
    // The import backend (same as AppConfig.defaultHost). We fire the import SERVER-SIDE and finish —
    // the server transcribes in the background and (once APNs is live) pushes "recipe ready". The
    // user never has to open the app, exactly like sharing IG → WhatsApp.
    private let backendURL = "https://import.cravecircle.cc"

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
                    box.image = data.flatMap { UIImage(data: $0) }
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

        // NOTE: a Share Extension CANNOT start a Live Activity. `Activity.request` is foreground-APP
        // only — from an extension it throws ActivityAuthorizationError.visibility and shows nothing
        // (which is why the island never appeared on share). The island is driven by the main app
        // instead: when the app is opened it resumes this import and shows the Live Activity, and the
        // proper zero-app-open path is a SERVER push-to-start Live Activity (iOS 17.2+) — see the
        // Dynamic-Island plan note. So here we just submit the job; we don't try to start an activity.

        // Free personal Apple Developer teams (no App Groups capability) cannot pass pending jobs
        // via UserDefaults(suiteName:). Hand the link straight to the main app via deep link so it
        // runs under the user's signed-in session and homelab + backup server config.
        guard let sharedDefaults = sharedDefaultsIfEntitled() else {
            pendingDeepLinkURL = urlString
            showOpenAppPrompt()
            handOffToMainApp(sharedURL: urlString) { [weak self] opened in
                guard opened else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { self?.finish() }
            }
            return
        }

        // Paid-team path (App Group enabled): fire the import ON THE SERVER and finish without app switch.
        guard let endpoint = URL(string: "\(backendURL)/reels/import") else {
            return showError("Something went wrong. Please try again.")
        }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Attribute the import to the signed-in user (written to the App Group by the app) so the
        // "recipe ready" push targets only their devices — never everyone's.
        // Import in the user's chosen Recipe Language (mirrored into the App Group by the app).
        let lang = sharedDefaults.string(forKey: "shared_recipe_language") ?? "en"
        var payload: [String: Any] = ["url": urlString, "target_language": lang]
        if let uid = sharedDefaults.string(forKey: "shared_user_id"), !uid.isEmpty {
            payload["user_id"] = uid
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        req.timeoutInterval = 25
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            DispatchQueue.main.async {
                guard let self else { return }
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if err == nil, (200..<300).contains(code) {
                    // Save the job_id so the main app can fetch the FINISHED recipe instead of re-running on-device!
                    if let data = data,
                       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let jobId = json["job_id"] as? String {
                        sharedDefaults.set(jobId, forKey: "pending_import_job")
                        // Clear the fallback URL since we successfully started a server job
                        sharedDefaults.removeObject(forKey: self.pendingKey)
                    } else {
                        // Fallback: server succeeded but no job id? Stash URL for on-device run
                        sharedDefaults.set(urlString, forKey: self.pendingKey)
                    }
                    self.showReady()
                } else {
                    // Fallback to on-device import if server fails to accept the job
                    sharedDefaults.set(urlString, forKey: self.pendingKey)
                    self.showReady() // Still say "On it!" so they aren't blocked, app will do it later
                }
            }
        }.resume()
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
                 title: "On it! 🍳",
                 message: "We're turning this reel into a recipe in the background — no need to keep the app open. We'll notify you the moment it's ready, and you'll find it in your CraveCircle library.",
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
        // Paid team with App Group: dismiss immediately while the server job runs in the background.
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
