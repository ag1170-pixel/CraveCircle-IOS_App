//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: AICookBookApp.swift
// ==============================================================================
//
// 1. PURPOSE:
//    The main entry point of the CraveCircle iOS application.
//
// 2. ARCHITECTURAL ROLE:
//    App lifecycle coordinator: initializes AppEnvironment, configures WindowGroup, handles deep links (cravecircle://), sets up image caching, and integrates UIKit AppDelegate for push notifications and home-screen quick actions.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "This is where the entire app starts (@main). It follows the App -> Scene (WindowGroup) -> View (RootView) chain. We create our single source of truth, AppEnvironment, as an @Observable class held in @State, and inject it into the view hierarchy via .environment(...) so every child view can access shared state without manual prop passing."
//
// ==============================================================================
//

//
//  AICookBookApp.swift
//  AICookBook
//
//  Created by CraveCircle team.
//

import SwiftUI
import UserNotifications
import WidgetKit
import UIKit

/// Presents local notifications (Recipe Ready, cook-nudge, "shared with you") as banners even while
/// the app is in the foreground — otherwise iOS silently suppresses them and the user misses the info.
/// Also routes a tapped "recipe ready" push to the finished recipe.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// Not the `async` version: that one tells iOS "done" from a background thread, and UIKit
    /// crashes the app when a notification is tapped (crash report, 2026-12-20).
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        DispatchQueue.main.async {
            AppEnvironment.shared?.handlePushOpen(info)
            completionHandler()
        }
    }
}

/// UIKit application delegate — only for remote-notification (APNs) plumbing, which SwiftUI's App
/// lifecycle doesn't surface. DORMANT until Push Notifications is enabled on a paid Apple team:
/// `registerForRemoteNotifications()` simply calls `didFailToRegister` on the simulator / free team,
/// which we swallow quietly. Nothing else in the app depends on it.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// A quick action chosen at cold launch, applied once the app is active (env is ready).
    static var pendingShortcut: String?

    /// App orientation lock. The app is portrait everywhere EXCEPT the hands-free flashcard cook
    /// screen, which forces landscape (see `FlashcardCookScreen`). Updated by that screen.
    static var orientationLock: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
        application.shortcutItems = Self.shortcutItems()
        // A quick action that cold-launches the app arrives via the scene, not launchOptions
        // (deprecated in iOS 26): see ShortcutSceneDelegate.scene(_:willConnectTo:options:).
        return true
    }

    // Home-screen quick actions (long-press the app icon): Write to CEO · Search · Grocery.
    static func shortcutItems() -> [UIApplicationShortcutItem] {
        [
            UIApplicationShortcutItem(type: "writeCEO", localizedTitle: "Write to CEO",
                                      localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "envelope.fill")),
            UIApplicationShortcutItem(type: "search", localizedTitle: "Search",
                                      localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "magnifyingglass")),
            UIApplicationShortcutItem(type: "grocery", localizedTitle: "Grocery",
                                      localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "basket.fill")),
        ]
    }

    // Fallback for the (rare) no-scene case.
    func application(_ application: UIApplication, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        Self.handleShortcut(shortcutItem.type)
        completionHandler(true)
    }

    // SwiftUI apps are scene-based: a quick action on a RUNNING app is delivered to the SCENE
    // delegate (not the app delegate). Attach our own scene delegate so those actions get handled.
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = ShortcutSceneDelegate.self
        return config
    }

    /// Route a quick action into the app via the existing pending-action flags.
    static func handleShortcut(_ type: String) {
        Task { @MainActor in
            guard let env = AppEnvironment.shared else { pendingShortcut = type; return }
            switch type {
            case "search":
                env.dismissRecipeDetail()
                env.requestTabSwitch(.discover)
                env.pendingSearchFocus = true
            case "grocery":  env.requestTabSwitch(.groceries)
            case "writeCEO": env.pendingFeedback = true
            default: break
            }
        }
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        #if DEBUG
        let env = "sandbox"
        #else
        let env = "production"
        #endif
        Task { @MainActor in AppEnvironment.shared?.registerAPNSToken(deviceToken, environment: env) }
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Expected on the simulator and on a free signing team (no aps-environment entitlement).
        print("ℹ️ Remote notifications unavailable: \(error.localizedDescription)")
    }
}

/// Minimal scene delegate that only handles Home-screen quick actions. It does NOT create a window,
/// so SwiftUI's WindowGroup still drives the UI.
final class ShortcutSceneDelegate: UIResponder, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        if let item = connectionOptions.shortcutItem {   // cold-launch via a quick action
            AppDelegate.pendingShortcut = item.type
        }
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        AppDelegate.handleShortcut(shortcutItem.type)   // quick action while the app is running/backgrounded
        completionHandler(true)
    }
}

@main
struct CraveCircleApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var environment = AppEnvironment()
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasBackgrounded = false

    init() {
        // Bounded image/URL cache so cached recipe photos self-evict and NEVER balloon device
        // storage (the usual reason people delete a media-heavy app). Applies to AsyncImage,
        // which uses AppNetwork.session → URLCache.shared.
        URLCache.shared = URLCache(memoryCapacity: 16 * 1024 * 1024,   // 16 MB in RAM
                                   diskCapacity: 96 * 1024 * 1024)      // 96 MB on disk, LRU-evicted
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(environment)
                // Dark-first design, full light + dark parity — follow the system appearance.
                .onOpenURL { url in
                    // Support both the legacy cravecircle:// custom scheme and standard https Universal Links.
                    let isCustomScheme = url.scheme == "cravecircle"
                    let recipeHosts = ["cravecircle.cc", "www.cravecircle.cc", "import.cravecircle.cc"]
                    let isUniversalLink = (url.scheme == "https" || url.scheme == "http") && recipeHosts.contains(url.host ?? "")
                    guard isCustomScheme || isUniversalLink else { return }
                    if isCustomScheme && url.host == "auth-callback" { return }
                    // Tapping the in-progress "cooking" Live Activity just brings the app forward —
                    // the live import progress UI is already on screen.
                    if isCustomScheme && url.host == "import" && (url.query ?? "").isEmpty { return }

                    // Home-screen widget quick actions.
                    if isCustomScheme {
                        switch url.host {
                        case "grocery":
                            environment.dismissRecipeDetail()
                            environment.requestTabSwitch(.groceries)
                            return
                        case "home":
                            environment.dismissRecipeDetail()
                            environment.requestTabSwitch(.home)
                            return
                        case "search":
                            environment.dismissRecipeDetail()
                            environment.requestTabSwitch(.discover)
                            environment.pendingSearchFocus = true
                            return
                        case "add":
                            environment.dismissRecipeDetail()
                            environment.requestTabSwitch(.home)
                            environment.pendingImportRequest = true
                            return
                        case "new":
                            environment.dismissRecipeDetail()
                            environment.requestTabSwitch(.home)
                            environment.pendingNewRecipe = true
                            return
                        default: break
                        }
                    }

                    let pathComponents = url.pathComponents.filter { $0 != "/" }

                    // Format: cravecircle://recipe/<id> OR https://cravecircle.cc/recipe/<id>
                    if (isCustomScheme && url.host == "recipe") || (isUniversalLink && pathComponents.first == "recipe") {
                        let id = url.lastPathComponent
                        if !id.isEmpty, id != "/" { environment.openRecipe(id: id) }
                    } else if isUniversalLink {
                        return
                    } else {
                        // Share Extension. Prefer the server job id → resume the live progress UI and
                        // file the recipe as the user's. Fall back to a carried ?url= (legacy), else
                        // just refresh (the recipe is being built server-side and will land shortly).
                        // Parse robustly: URLComponents can miss query items on a custom-scheme URL,
                        // so fall back to splitting url.query ourselves.
                        func queryValue(_ key: String) -> String? {
                            if let v = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                                .queryItems?.first(where: { $0.name == key })?.value { return v }
                            return url.query?.split(separator: "&").compactMap { pair -> String? in
                                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                                return kv.count == 2 && kv[0] == key ? (kv[1].removingPercentEncoding ?? kv[1]) : nil
                            }.first
                        }
                        if let job = queryValue("job"), !job.isEmpty {
                            Task {
                                await waitUntilBootstrapped()
                                environment.resumeSharedImport(jobId: job)
                            }
                        } else if let shared = queryValue("url"), !shared.isEmpty {
                            Task {
                                await waitUntilBootstrapped()
                                await environment.importFromSharedURL(shared)
                                await environment.refreshRecipes()
                            }
                        } else {
                            Task {
                                await waitUntilBootstrapped()
                                environment.checkPendingSharedImport()
                                await environment.refreshRecipes()
                            }
                        }
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    // Coming back goes background → inactive → active, so remember the background.
                    if phase == .background { wasBackgrounded = true }
                    if phase == .active, wasBackgrounded {
                        wasBackgrounded = false
                        environment.reshuffleFreshFeed()
                        // Library recipes still waiting for the server: try now, not at the next timer.
                        if environment.libraryLanguageWaiting > 0 { environment.ensureLibraryLanguage() }
                        // Reels shared while no server answered: try them now.
                        if !environment.offlineImports.isEmpty { Task { await environment.retryOfflineImports() } }
                    }
                    // On foreground, pull any reel the Share Extension imported server-side. A shared
                    // reel finishes processing ~1-2 min AFTER the share, so refresh a few times over
                    // ~90s so it appears on its own without the user pulling to refresh.
                    if phase == .active {
                        // Apply a quick action chosen at cold launch (app wasn't running yet).
                        if let s = AppDelegate.pendingShortcut {
                            AppDelegate.pendingShortcut = nil
                            AppDelegate.handleShortcut(s)
                        }
                        environment.checkPendingSharedImport()   // resume a share's server job (paid-team App Group)
                        // Re-fetch the profile so a role change made server-side while the app was
                        // backgrounded (admin approved a creator request) takes effect without a reinstall.
                        Task { await environment.refreshMyProfile() }
                        Task {
                            await environment.importFromSharedURL()
                            for gap in [0, 30, 60] {   // refresh at ~0s, ~30s, ~90s
                                if gap > 0 { try? await Task.sleep(for: .seconds(gap)) }
                                if scenePhase != .active { break }
                                await environment.refreshRecipes()
                            }
                        }
                    }
                }
                .onAppear {
                    // Cold-launch check: scenePhase is already .active at launch so onChange doesn't fire.
                    if let s = AppDelegate.pendingShortcut {
                        AppDelegate.pendingShortcut = nil
                        AppDelegate.handleShortcut(s)   // apply a quick action that cold-launched the app
                    }
                    environment.checkPendingSharedImport()
                    Task { await environment.importFromSharedURL() }
                    WidgetCenter.shared.reloadAllTimelines()
                }
        }
    }

    @MainActor
    private func waitUntilBootstrapped() async {
        for _ in 0..<50 where environment.appState == .loading {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}
