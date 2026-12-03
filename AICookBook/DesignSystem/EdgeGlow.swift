//
//  EdgeGlow.swift
//  CraveCircle (AICookBook)
//
//  A neon glow that runs around the edge of the screen, like the iOS 18 Siri glow. Played when
//  the user hands a cart to Swiggy ("Open Swiggy cart"). It sits in its own see-through window
//  above everything (sheets included), so it hugs the real screen corners and never takes a tap.
//  Given the tapped button's frame, the button glows first, then the ring grows to the edges.
//  With Reduce Motion on, it does not grow or spin: it only fades in and out at the edges.
//

import SwiftUI
import UIKit

@MainActor
enum EdgeGlow {
    private static var window: UIWindow?

    /// Fades the glow in and returns after `hold`; call `dismiss()` to fade it out.
    /// With `origin` (a frame in window coordinates, e.g. the tapped button's), the glow starts
    /// as a ring around that frame and grows out to the screen edges.
    static func play(from origin: CGRect? = nil, originCornerRadius: CGFloat = 16,
                     hold: Duration = .milliseconds(1500)) async {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
        else { return }

        let hasRoundedScreen = (scene.windows.first?.safeAreaInsets.bottom ?? 0) > 0
        let glow = EdgeGlowView(cornerRadius: hasRoundedScreen ? 55 : 0,
                                origin: origin, originCornerRadius: originCornerRadius)
        let host = UIHostingController(rootView: glow)
        host.view.backgroundColor = .clear
        host.view.alpha = 0

        let glowWindow = UIWindow(windowScene: scene)
        glowWindow.windowLevel = .alert + 1
        glowWindow.backgroundColor = .clear
        glowWindow.isUserInteractionEnabled = false
        glowWindow.rootViewController = host
        glowWindow.isHidden = false
        window = glowWindow

        // From a button the ring should be there at once; the growth itself is the entrance.
        UIView.animate(withDuration: origin == nil ? 0.35 : 0.12) { host.view.alpha = 1 }
        try? await Task.sleep(for: hold)
    }

    static func dismiss() async {
        guard let glowWindow = window, let view = glowWindow.rootViewController?.view else { return }
        await withCheckedContinuation { done in
            UIView.animate(withDuration: 0.6, animations: { view.alpha = 0 }, completion: { _ in done.resume() })
        }
        glowWindow.isHidden = true
        window = nil
    }
}

struct EdgeGlowView: View {
    let cornerRadius: CGFloat
    var origin: CGRect?
    var originCornerRadius: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    /// First the button glows on its own, then the ring grows out to the screen edges.
    private static let buttonGlow: TimeInterval = 0.5
    private static let growth: TimeInterval = 0.65

    /// The Siri / Apple Intelligence palette: violet, pink, periwinkle, coral, peach.
    private static let colors: [Color] = [
        Color(hex: "BC82F3"), Color(hex: "F5B9EA"), Color(hex: "8D9FFF"),
        Color(hex: "FF6778"), Color(hex: "FFBA71"), Color(hex: "C686FF"),
    ]

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(paused: reduceMotion)) { context in
                let elapsed = context.date.timeIntervalSince(start)
                let progress = growthProgress(elapsed)
                let screen = CGRect(origin: .zero, size: geo.size)
                let rect = lerp((origin ?? screen).insetBy(dx: -3, dy: -3), screen, progress)   // hug just outside the button
                let radius = origin == nil ? cornerRadius : (originCornerRadius + 3) + (cornerRadius - originCornerRadius - 3) * progress
                // On the button the ring swells from a hairline to a bright halo, then keeps
                // growing with the ring to the full edge bloom.
                let swell = origin == nil || reduceMotion ? 1 : easeOut(min(elapsed / Self.buttonGlow, 1))
                let spread = (0.2 + 0.4 * swell) + 0.4 * progress
                let angle = Angle.degrees(reduceMotion ? 0 : (elapsed * 140).truncatingRemainder(dividingBy: 360))
                ZStack {
                    ring(radius: radius, width: 3, blur: 0, angle: angle)       // crisp edge
                    ring(radius: radius, width: 7 * spread, blur: 4 * spread, angle: angle)
                    ring(radius: radius, width: 12 * spread, blur: 12 * spread, angle: angle)
                    ring(radius: radius, width: 20 * spread, blur: 26 * spread, angle: angle)   // soft bloom
                }
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 0 at the button (for the first `buttonGlow` seconds), 1 at the screen edges. Ease-out (quint), so it leaves the button fast and
    /// settles softly into the corners. Reduce Motion: no growth, the glow is just at the edges.
    private func growthProgress(_ elapsed: TimeInterval) -> CGFloat {
        guard origin != nil, !reduceMotion else { return 1 }
        let t = min(max((elapsed - Self.buttonGlow) / Self.growth, 0), 1)
        return CGFloat(1 - pow(1 - t, 5))
    }

    private func easeOut(_ t: Double) -> CGFloat { CGFloat(1 - pow(1 - t, 3)) }

    private func lerp(_ from: CGRect, _ to: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: from.minX + (to.minX - from.minX) * t,
               y: from.minY + (to.minY - from.minY) * t,
               width: from.width + (to.width - from.width) * t,
               height: from.height + (to.height - from.height) * t)
    }

    private func ring(radius: CGFloat, width: CGFloat, blur: CGFloat, angle: Angle) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(
                AngularGradient(colors: Self.colors + [Self.colors[0]], center: .center, angle: angle),
                lineWidth: width
            )
            .blur(radius: blur)
    }
}

/// Opens Swiggy on the Instamart cart. Swiggy's apps claim swiggy.com/instamart/* links
/// (apple-app-site-association), so with Swiggy installed this opens the app, not Safari; the
/// cart built through Swiggy MCP is in the same account. Without the app it opens the website.
@MainActor
enum SwiggyHandoff {
    static let instamartCart = URL(string: "https://www.swiggy.com/instamart/cart")!

    @discardableResult
    static func openInstamartCart() async -> Bool {
        if await UIApplication.shared.open(instamartCart, options: [.universalLinksOnly: true]) {
            return true
        }
        return await UIApplication.shared.open(instamartCart)
    }
}
