//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: WebImportScreen.swift
// ==============================================================================
//
// 1. PURPOSE:
//    In-app browser and scraper for importing recipes from food blogs and culinary websites.
//
// 2. ARCHITECTURAL ROLE:
//    WKWebView wrapper that parses schema.org JSON-LD recipe metadata or strips HTML for recipe extraction.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "WebImportScreen lets users browse recipe blogs inside the app. It detects Schema.org/Recipe JSON-LD tags on websites like AllRecipes or NYT Cooking and imports the structured recipe in one tap."
//
// ==============================================================================
//

//
//  WebImportScreen.swift
//  CraveCircle (AICookBook)
//
//  In-app browser. Starts on Google, or on Google's results for a dish (Home search). The save bar turns on only when the open page
//  publishes a recipe. Safari View cannot read the page, so this is a web view.
//

import SwiftUI
import WebKit

// MARK: - SwiftUI View Component
struct WebImportScreen: View {
    var onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @State private var model: WebImportModel
    @State private var saving = false

    /// `search`: a dish to look up straight away ("jalebi"). Nil starts on Google's front page.
    init(search: String? = nil, onSaved: @escaping () -> Void) {
        self.onSaved = onSaved
        _model = State(initialValue: WebImportModel(startURL: RecipeWebSearch.url(for: search)))
    }

    var body: some View {
        VStack(spacing: 0) {
            addressBar
            WebImportGuideBar(guide: model.guide)
            WebImportRepresentable(model: model)
            bottomBar
        }
        .background(AppScreenBackground())
        .onAppear { model.ownerId = environment.currentUser?.id ?? "" }
    }

    private var addressBar: some View {
        HStack(spacing: AppSpacing.xs) {
            Button { Haptics.tap(); dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            Text(model.address)
                .font(AppFont.body(13))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, AppSpacing.sm)
                .frame(height: 36)
                .background(AppTheme.surface, in: Capsule())
            Button { Haptics.tap(); model.reload() } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, AppSpacing.sm)
        .padding(.vertical, AppSpacing.xs)
    }

    private var bottomBar: some View {
        HStack(spacing: AppSpacing.sm) {
            Button { model.goBack() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(model.canGoBack ? AppTheme.textPrimary : AppTheme.textTertiary)
                    .frame(width: 36, height: 44)
            }
            .disabled(!model.canGoBack)
            .buttonStyle(.plain)
            Button { model.goForward() } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(model.canGoForward ? AppTheme.textPrimary : AppTheme.textTertiary)
                    .frame(width: 36, height: 44)
            }
            .disabled(!model.canGoForward)
            .buttonStyle(.plain)
            Button {
                guard let recipe = model.recipe, !saving else { return }
                saving = true
                Haptics.tap()
                model.stop()
                environment.saveWebRecipe(recipe)
                onSaved()
            } label: {
                Text(saving ? "Saving…" : (model.recipe == nil ? "Open a recipe website" : "Save this recipe"))
                    .font(AppFont.body(16, weight: .semibold))
                    .foregroundStyle(model.recipe == nil ? AppTheme.textTertiary : AppTheme.onAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(model.recipe == nil ? AppTheme.accentSoft : AppTheme.accent, in: Capsule())
            }
            .disabled(model.recipe == nil || saving)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.sm)
        .background(AppTheme.background)
    }
}

/// One line under the address: what to do next. Read out by VoiceOver when it changes.
private struct WebImportGuideBar: View {
    let guide: WebImportGuide
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: guide.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(AppTheme.accentInk)
                .frame(width: 28)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(guide.title)
                    .font(AppFont.body(15, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                if let detail = guide.detail {
                    Text(detail)
                        .font(AppFont.body(13))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AppSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .background(AppTheme.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(AppTheme.hairline).frame(height: 1) }
        .animation(reduceMotion ? nil : AppMotion.snappy, value: guide)
        .accessibilityElement(children: .combine)
        .onChange(of: guide) { _, now in
            AccessibilityNotification.Announcement([now.title, now.detail].compactMap(\.self).joined(separator: ". ")).post()
        }
    }
}

@MainActor
// MARK: - Observable State Manager (Single source of truth for UI observers)
@Observable
final class WebImportModel {
    /// Lazy: `@State` evaluates `WebImportModel()` on every rebuild of the owning view, so the
    /// (expensive) web view is only built when the representable first asks for it.
    @ObservationIgnored private(set) lazy var webView: WKWebView = Self.makeWebView()
    var address: String
    var recipe: Recipe?
    /// The page on screen was read to the end (with or without a recipe in it).
    private(set) var pageRead = false
    /// The last tap was on a video, which was not opened. Cleared by the next page.
    private(set) var tappedVideo = false
    private var pageURL: URL?
    /// What the line at the top says.
    var guide: WebImportGuide {
        WebImportGuide.step(url: pageURL, hasRecipe: recipe != nil, pageRead: pageRead, tappedVideo: tappedVideo)
    }
    var canGoBack = false
    var canGoForward = false
    @ObservationIgnored var ownerId = ""
    @ObservationIgnored private var readTask: Task<Void, Never>?
    @ObservationIgnored private let startURL: URL

    init(startURL: URL) {
        self.startURL = startURL
        address = startURL.absoluteString
        pageURL = startURL
    }

    private static func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        // Kept between visits, so Google's "are you a person" check is answered once, not every time.
        // No made-up Safari name either: Google treats a browser that misstates itself as a robot.
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        return view
    }

    @ObservationIgnored private var didStart = false
    func start() {
        guard !didStart else { return }
        didStart = true
        webView.load(URLRequest(url: startURL))
    }

    func reload() { webView.reload() }
    func goBack() { if webView.canGoBack { webView.goBack() } }
    func goForward() { if webView.canGoForward { webView.goForward() } }

    func stop() {
        readTask?.cancel()
        webView.stopLoading()
        webView.navigationDelegate = nil
    }

    fileprivate func noteNavigation() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        if let url = webView.url { address = url.absoluteString; pageURL = url }
    }

    fileprivate func pageStarted() {
        recipe = nil
        pageRead = false
        tappedVideo = false
        noteNavigation()
    }

    /// A page that failed or never finishes must not say "Looking…" for ever.
    fileprivate func pageFailed() {
        noteNavigation()
        pageRead = true
    }

    fileprivate func refusedVideo() {
        tappedVideo = true
        Haptics.warning()
    }

    /// One read per pause. Ad frames finish many times; parsing each of them is what makes the page hitch.
    fileprivate func scheduleRead() {
        noteNavigation()
        readTask?.cancel()
        readTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.readPage()
        }
    }

    private func readPage() {
        guard let page = webView.url, !WebRecipeParser.isSearchHost(page) else {
            recipe = nil
            return
        }
        let owner = ownerId
        webView.evaluateJavaScript(Self.script) { [weak self] result, _ in
            let read = Self.pageRead(from: result)
            Task.detached {
                let found = WebRecipeParser.recipe(blocks: read.blocks, pageURL: page, ownerId: owner, pageImage: read.image)
                await MainActor.run { [weak self] in
                    guard let self, self.webView.url == page else { return }
                    self.recipe = found
                    self.pageRead = true
                }
            }
        }
    }

    private static let script = """
    (function() {
      function abs(u) {
        if (!u) return "";
        try { return new URL(u, document.baseURI).href; } catch (e) { return ""; }
      }
      var out = [];
      var nodes = document.querySelectorAll('script[type="application/ld+json"]');
      for (var i = 0; i < nodes.length && out.length < 4; i++) {
        var text = nodes[i].textContent || "";
        if (text.indexOf("Recipe") === -1) continue;
        if (text.length > 80000) text = text.slice(0, 80000);
        out.push(text);
      }
      var og = document.querySelector('meta[property="og:image"], meta[name="og:image"]');
      return JSON.stringify({ blocks: out, image: abs(og && og.content) });
    })()
    """

    private static func pageRead(from result: Any?) -> (blocks: [String], image: String?) {
        guard let text = result as? String, let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ([], nil) }
        let image = obj["image"] as? String
        return (obj["blocks"] as? [String] ?? [], image?.isEmpty == true ? nil : image)
    }
}

private struct WebImportRepresentable: UIViewRepresentable {
    let model: WebImportModel

    func makeUIView(context: Context) -> WKWebView {
        model.webView.navigationDelegate = context.coordinator
        model.start()
        return model.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let model: WebImportModel
        init(model: WebImportModel) { self.model = model }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async { self.model.pageStarted() }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard (error as? URLError)?.code != .cancelled else { return }
            DispatchQueue.main.async { self.model.pageFailed() }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            // Stopped by us (a refused video, a new tap): not a failure.
            let ours = (error as NSError).domain == "WebKitErrorDomain" || (error as? URLError)?.code == .cancelled
            guard !ours else { return }
            DispatchQueue.main.async { self.model.pageFailed() }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async { self.model.scheduleRead() }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // A video has no written recipe to save, and could open the YouTube app instead. Stay here.
            if navigationAction.targetFrame?.isMainFrame ?? true,
               let url = navigationAction.request.url, WebImportGuide.isVideoSite(url) {
                decisionHandler(.cancel)
                DispatchQueue.main.async { self.model.refusedVideo() }
                return
            }
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
