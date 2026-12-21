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
//  In-app Safari-style browser with iOS Liquid Glass floating chrome. Starts on Google, or on
//  Google's results for a dish (Home search). The save bar lights up when the open page
//  publishes a recipe. Safari View cannot read the page, so this is a web view.
//

import SwiftUI
import WebKit

// MARK: - SwiftUI View Component
struct WebImportScreen: View {
    var onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var environment
    @State private var model: WebImportModel
    @State private var saving = false
    private let search: String?

    /// `search`: a dish to look up straight away ("jalebi"). Nil starts on Google's front page.
    init(search: String? = nil, onSaved: @escaping () -> Void) {
        self.onSaved = onSaved
        self.search = search
        _model = State(initialValue: WebImportModel(startURL: RecipeWebSearch.url(for: search)))
    }

    var body: some View {
        WebImportRepresentable(model: model)
            // A web view with no page yet is a black rectangle: say what is happening instead.
            .overlay { if !model.hasPage { firstLoad } }
            .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
            .safeAreaInset(edge: .top, spacing: 0) {
                topChrome
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomChrome
            }
            .background(AppScreenBackground())
            .onAppear { model.ownerId = environment.currentUser?.id ?? "" }
            .onDisappear { model.stop() }
            .onChange(of: model.recipe != nil) { wasReady, isReady in
                if !wasReady && isReady { Haptics.success() }
            }
    }

    private var firstLoad: some View {
        VStack(spacing: AppSpacing.md) {
            if model.failed {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 34))
                    .foregroundStyle(AppTheme.textTertiary)
                Button("Try again") { Haptics.tap(); model.reload() }
                    .font(AppFont.body(16, weight: .semibold))
                    .foregroundStyle(AppTheme.accentInk)
                    .frame(minHeight: 44)
            } else {
                ProgressView().controlSize(.large).tint(AppTheme.textPrimary)
                Text(search.map { "Searching the web for “\($0)”…" } ?? "Opening Google…")
                    .font(AppFont.body(15, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppScreenBackground())
    }

    private var topChrome: some View {
        VStack(spacing: AppSpacing.xs) {
            addressRow
            WebImportGuideBanner(guide: model.guide)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.top, AppSpacing.xs)
        .padding(.bottom, AppSpacing.xs)
        .background { chromeFadeBackground(fromTop: true) }
    }

    private var addressRow: some View {
        HStack(spacing: AppSpacing.xs) {
            GlassCircleButton(systemImage: "xmark", label: "Close browser", reduceTransparency: reduceTransparency) {
                dismiss()
            }
            addressCapsule
            GlassCircleButton(
                systemImage: model.isLoading ? "xmark" : "arrow.clockwise",
                label: model.isLoading ? "Stop loading" : "Reload page",
                reduceTransparency: reduceTransparency
            ) {
                model.isLoading ? model.stopLoading() : model.reload()
            }
        }
    }

    private var addressCapsule: some View {
        HStack(spacing: 6) {
            Image(systemName: model.isSearchHost ? "magnifyingglass" : "lock.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.textTertiary)
                .accessibilityHidden(true)
            Text(model.displayHost)
                .font(AppFont.body(14, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, AppSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .center)
        .background { glassCapsuleSurface(reduceTransparency: reduceTransparency) }
        .overlay(alignment: .bottom) { progressBar }
        .clipShape(Capsule(style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Address: \(model.displayHost)")
    }

    @ViewBuilder private var progressBar: some View {
        if model.isLoading || (model.progress > 0 && model.progress < 1) {
            GeometryReader { geo in
                Rectangle()
                    .fill(AppTheme.brand)
                    .frame(width: max(12, geo.size.width * min(1, max(0.05, model.progress))), height: 2.5)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.progress)
            }
            .frame(height: 2.5)
            .transition(.opacity)
        }
    }

    private var bottomChrome: some View {
        HStack(spacing: AppSpacing.sm) {
            navigationCapsule
            saveButton
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.top, AppSpacing.xs)
        .padding(.bottom, AppSpacing.xs)
        .background { chromeFadeBackground(fromTop: false) }
    }

    private var navigationCapsule: some View {
        HStack(spacing: 0) {
            Button {
                Haptics.select()
                model.goBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(model.canGoBack ? AppTheme.textPrimary : AppTheme.textTertiary)
                    .frame(width: 46, height: 48)
                    .contentShape(Rectangle())
            }
            .disabled(!model.canGoBack)
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Back")

            Divider()
                .frame(height: 20)
                .overlay(AppTheme.hairline)

            Button {
                Haptics.select()
                model.goForward()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(model.canGoForward ? AppTheme.textPrimary : AppTheme.textTertiary)
                    .frame(width: 46, height: 48)
                    .contentShape(Rectangle())
            }
            .disabled(!model.canGoForward)
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Forward")
        }
        .background { glassCapsuleSurface(reduceTransparency: reduceTransparency) }
        .clipShape(Capsule(style: .continuous))
    }

    private var saveButton: some View {
        let ready = model.recipe != nil
        let have = model.recipe.flatMap(environment.savedWebRecipe) != nil
        return Button {
            guard let recipe = model.recipe, !saving else { return }
            saving = true
            Haptics.tap()
            model.stop()
            environment.saveWebRecipe(recipe)
            onSaved()
        } label: {
            HStack(spacing: 8) {
                if saving {
                    ProgressView()
                        .controlSize(.small)
                        .tint(AppTheme.onBrand)
                } else if ready {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .transition(.scale.combined(with: .opacity))
                }
                Text(saving ? "Saving…" : (have ? "Open your saved recipe" : ready ? "Save Recipe" : model.guide == .looking ? "Reading the page…" : "Open a recipe website"))
                    .font(AppFont.body(16, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(ready ? AppTheme.onBrand : AppTheme.textTertiary)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background { saveButtonSurface(ready: ready) }
            .contentShape(Capsule(style: .continuous))
        }
        .disabled(!ready || saving)
        .buttonStyle(PressableStyle())
        .animation(reduceMotion ? nil : AppMotion.snappy, value: ready)
        .animation(reduceMotion ? nil : AppMotion.snappy, value: saving)
    }

    @ViewBuilder private func saveButtonSurface(ready: Bool) -> some View {
        if ready {
            if reduceTransparency {
                Capsule(style: .continuous).fill(AppTheme.brand)
            } else {
                Capsule(style: .continuous)
                    .fill(AppTheme.brand)
                    .glassEffect(.regular.tint(AppTheme.brand).interactive(), in: Capsule(style: .continuous))
            }
        } else {
            glassCapsuleSurface(reduceTransparency: reduceTransparency)
        }
    }

    @ViewBuilder private func chromeFadeBackground(fromTop: Bool) -> some View {
        LinearGradient(
            colors: fromTop
                ? [AppTheme.background.opacity(0.92), AppTheme.background.opacity(0.6), AppTheme.background.opacity(0)]
                : [AppTheme.background.opacity(0), AppTheme.background.opacity(0.65), AppTheme.background.opacity(0.94)],
            startPoint: .top,
            endPoint: .bottom
        )
        .allowsHitTesting(false)
    }
}

private struct GlassCircleButton: View {
    let systemImage: String
    let label: String
    let reduceTransparency: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 40, height: 40)
                .background { glassCircleSurface }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
    }

    @ViewBuilder private var glassCircleSurface: some View {
        if reduceTransparency {
            Circle()
                .fill(AppTheme.surfaceElevated)
                .overlay(Circle().stroke(AppTheme.hairline, lineWidth: 1))
        } else {
            Circle()
                .fill(AppTheme.surface.opacity(0.7))
                .glassEffect(.regular.interactive(), in: Circle())
        }
    }
}

@ViewBuilder
private func glassCapsuleSurface(reduceTransparency: Bool) -> some View {
    if reduceTransparency {
        Capsule(style: .continuous)
            .fill(AppTheme.surfaceElevated)
            .overlay(Capsule(style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
    } else {
        Capsule(style: .continuous)
            .fill(AppTheme.surface.opacity(0.72))
            .glassEffect(.regular, in: Capsule(style: .continuous))
    }
}

/// Floating Liquid Glass hint pill under the address: what to do next. Read by VoiceOver when it changes.
private struct WebImportGuideBanner: View {
    let guide: WebImportGuide
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var accentColor: Color {
        switch guide {
        case .found: AppTheme.brand
        case .thatWasVideo, .robotCheck: Color(hex: "C97A16")
        default: AppTheme.accentInk
        }
    }

    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            Image(systemName: guide.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 24)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(guide.title)
                    .font(AppFont.body(13, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                if let detail = guide.detail {
                    Text(detail)
                        .font(AppFont.body(12))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { bannerSurface }
        .animation(reduceMotion ? nil : AppMotion.smooth, value: guide)
        .accessibilityElement(children: .combine)
        .onChange(of: guide) { _, now in
            AccessibilityNotification.Announcement([now.title, now.detail].compactMap(\.self).joined(separator: ". ")).post()
        }
    }

    @ViewBuilder private var bannerSurface: some View {
        let shape = RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
        if reduceTransparency {
            shape
                .fill(AppTheme.surfaceElevated)
                .overlay(shape.stroke(guide == .found ? AppTheme.brand.opacity(0.45) : AppTheme.hairline, lineWidth: 1))
        } else {
            shape
                .fill(AppTheme.surface.opacity(0.72))
                .glassEffect(.regular, in: shape)
                .overlay(shape.stroke(guide == .found ? AppTheme.brand.opacity(0.45) : .clear, lineWidth: 1.2))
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
    var progress: Double = 0
    var isLoading = false
    /// The page on screen was read to the end (with or without a recipe in it).
    private(set) var pageRead = false
    /// The last tap was on a video, which was not opened. Cleared by the next page.
    private(set) var tappedVideo = false
    private var pageURL: URL?
    /// A page with words on it has been drawn at least once. (Google's arrives empty first.)
    private(set) var hasPage = false
    /// Tapped, and the new page isn't here yet.
    private(set) var opening = true
    private(set) var failed = false
    /// What the line at the top says.
    var guide: WebImportGuide {
        WebImportGuide.step(url: pageURL, hasRecipe: recipe != nil, pageRead: pageRead, tappedVideo: tappedVideo,
                            opening: opening, failed: failed)
    }
    var isSearchHost: Bool {
        pageURL.map(WebRecipeParser.isSearchHost) ?? true
    }
    var displayHost: String {
        if let host = pageURL?.host?.replacingOccurrences(of: "www.", with: ""), !host.isEmpty {
            return host
        }
        return address
    }
    var canGoBack = false
    var canGoForward = false
    @ObservationIgnored var ownerId = ""
    @ObservationIgnored private var readTask: Task<Void, Never>?
    @ObservationIgnored private var progressObservation: NSKeyValueObservation?
    @ObservationIgnored private var loadingObservation: NSKeyValueObservation?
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
        progressObservation = webView.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self] _, change in
            let next = change.newValue ?? 0
            Task { @MainActor [weak self] in self?.progress = next }
        }
        loadingObservation = webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] _, change in
            let next = change.newValue ?? false
            Task { @MainActor [weak self] in self?.isLoading = next }
        }
        webView.load(URLRequest(url: startURL))
    }

    func reload() {
        failed = false
        if webView.url == nil { opening = true; webView.load(URLRequest(url: startURL)) } else { webView.reload() }
    }
    /// The person stopped a slow page: read what is already on screen.
    func stopLoading() {
        webView.stopLoading()
        opening = false
        if webView.url == nil { failed = true } else { hasPage = true; scheduleRead() }
    }
    func goBack() { if webView.canGoBack { webView.goBack() } }
    func goForward() { if webView.canGoForward { webView.goForward() } }

    func stop() {
        readTask?.cancel()
        progressObservation?.invalidate()
        loadingObservation?.invalidate()
        progressObservation = nil
        loadingObservation = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
    }

    fileprivate func noteNavigation() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        if let url = webView.url { address = url.absoluteString; pageURL = url }
    }

    fileprivate func pageStarted() {
        readTask?.cancel()
        recipe = nil
        pageRead = false
        tappedVideo = false
        failed = false
        opening = true
    }

    /// The page is on screen. Its recipe is in the first lines, but the page only "finishes" when
    /// every advert has: waiting for that left Save switched off over a recipe people could see.
    /// So look now, and again as more arrives. `scheduleRead` has the last word.
    fileprivate func pageArrived() {
        opening = false
        failed = false
        noteNavigation()
        if !hasPage { waitForWords() }
        readTask?.cancel()
        readTask = Task { [weak self] in
            for wait in [250, 500, 1_000, 2_000, 4_000, 8_000] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard !Task.isCancelled, let self, self.recipe == nil else { return }
                self.readPage(last: false)
            }
        }
    }

    private func waitForWords() {
        Task { [weak self] in
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, !self.hasPage else { return }
                let count = try? await self.webView.evaluateJavaScript("document.body ? document.body.innerText.trim().length : 0") as? Int
                if (count ?? 0) > 40 { break }
            }
            self?.hasPage = true
        }
    }

    /// A tap that went nowhere (a refused video, a second tap): the old page is still the page.
    fileprivate func openingEnded() { opening = false }

    /// A page that failed or never finishes must not say "Looking…" for ever.
    fileprivate func pageFailed() {
        opening = false
        failed = true
    }

    fileprivate func refusedVideo() {
        tappedVideo = true
        opening = false
        Haptics.warning()
    }

    /// One read per pause. Ad frames finish many times; parsing each of them is what makes the page hitch.
    fileprivate func scheduleRead() {
        noteNavigation()
        readTask?.cancel()
        readTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.readPage(last: true)
        }
    }

    /// `last`: the page is complete, so finding nothing means there is nothing.
    private func readPage(last: Bool) {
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
                    if let found { self.recipe = self.recipe ?? found }
                    if last { self.pageRead = true }
                }
            }
        }
    }

    /// Hands back only the page's recipe. The whole block used to be cut at 80,000 letters, and a
    /// page with many comments then read as "no recipe". Older sites mark the recipe up in the page
    /// itself (microdata) and have no block at all.
    static let script = """
    (function() {
      function abs(u) {
        if (!u) return "";
        try { return new URL(u, document.baseURI).href; } catch (e) { return ""; }
      }
      function isRecipe(t) { return [].concat(t || []).some(function(x) { return x === "Recipe" || /[/]Recipe$/.test(x); }); }
      var budget = 5000;
      function find(v) {
        if (!v || typeof v !== "object" || budget-- < 0) return null;
        if (!Array.isArray(v) && isRecipe(v["@type"])) return v;
        for (var k in v) { var hit = find(v[k]); if (hit) return hit; }
        return null;
      }
      var out = [];
      var nodes = document.querySelectorAll('script[type="application/ld+json"]');
      for (var i = 0; i < nodes.length && out.length < 4; i++) {
        var text = nodes[i].textContent || "";
        if (text.indexOf("Recipe") === -1) continue;
        try {
          var node = find(JSON.parse(text.replace(/[\\u0000-\\u001f]+/g, " ")));
          if (!node) continue;
          ["review", "reviews", "comment", "video", "aggregateRating", "nutrition"].forEach(function(k) { delete node[k]; });
          out.push(JSON.stringify(node));
        } catch (e) { out.push(text.slice(0, 400000)); }
      }
      var box = out.length ? null : document.querySelector('[itemtype*="schema.org/Recipe"]');
      if (box) {
        var all = function(p) { return [].slice.call(box.querySelectorAll('[itemprop="' + p + '"]')); };
        var words = function(e) { return (e.getAttribute("content") || e.innerText || e.textContent || "").trim(); };
        var one = function(p) { var e = all(p)[0]; return e ? words(e) : undefined; };
        var steps = [];
        all("recipeInstructions").forEach(function(e) {
          var li = [].slice.call(e.querySelectorAll("li, p"));
          (li.length ? li : [e]).forEach(function(x) { steps.push(words(x)); });
        });
        var time = all("cookTime")[0] || all("totalTime")[0], pic = all("image")[0];
        out.push(JSON.stringify({
          "@type": "Recipe", name: one("name"), description: one("description"), recipeYield: one("recipeYield"),
          recipeIngredient: all("recipeIngredient").concat(all("ingredients")).map(words), recipeInstructions: steps,
          totalTime: time ? (time.getAttribute("datetime") || time.getAttribute("content") || undefined) : undefined,
          image: pic ? abs(pic.getAttribute("src") || pic.getAttribute("content")) : undefined
        }));
      }
      var og = document.querySelector('meta[property="og:image"], meta[name="og:image"]');
      return JSON.stringify({ blocks: out, image: abs(og && og.content) });
    })()
    """

    static func pageRead(from result: Any?) -> (blocks: [String], image: String?) {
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

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            DispatchQueue.main.async { self.model.pageArrived() }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            // The page was already on screen when something in it broke off: read what is there.
            DispatchQueue.main.async { self.model.scheduleRead() }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            // Stopped by us (a refused video, a new tap): not a failure.
            let ours = (error as NSError).domain == "WebKitErrorDomain" || (error as? URLError)?.code == .cancelled
            DispatchQueue.main.async { ours ? self.model.openingEnded() : self.model.pageFailed() }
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
