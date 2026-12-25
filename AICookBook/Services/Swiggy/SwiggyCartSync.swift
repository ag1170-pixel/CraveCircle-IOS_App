//
//  SwiggyCartSync.swift
//  CraveCircle (AICookBook)
//
//  Keeps the user's Swiggy cart in step with their grocery list in the background, so the cart
//  is already filled when they tap Order and nobody waits on a loading screen. A change to the
//  list waits 2 seconds for things to settle (ticking off several items is one rebuild, not
//  five), then the bridge searches and sets the cart. Opening the cart reuses that result, or
//  joins the build still running. Nothing here places an order: checkout stays in Swiggy.
//

import Foundation
import Observation

/// How to shop: the lowest price that covers the recipe, good brands at a fair price, or the
/// best quality on offer. The bridge treats any mode it doesn't know as "value".
enum ShopMode: String, CaseIterable, Identifiable {
    case value, balanced, quality
    var id: String { rawValue }

    var title: String {
        switch self {
        case .value: "Save money"
        case .balanced: "Save money + quality"
        case .quality: "Best quality"
        }
    }
    var detail: String {
        switch self {
        // Same products for all three, so the price order always holds (tools/swiggy-bridge).
        case .value: "The lowest price that covers your recipe."
        case .balanced: "Skips the lowest-quality brands, then the best price of the rest."
        case .quality: "Organic and premium first, then the finest grade. Costs the most."
        }
    }
    var icon: String {
        switch self {
        case .value: "indianrupeesign.circle.fill"
        case .balanced: "scalemass.fill"
        case .quality: "sparkles"
        }
    }

    static let storageKey = "swiggy_shop_mode"
    /// The saved choice; nil until the user has picked once.
    static var saved: ShopMode? {
        get { UserDefaults.standard.string(forKey: storageKey).flatMap(ShopMode.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: storageKey) }
    }
}

@MainActor
@Observable
final class SwiggyCartSync {
    static let shared = SwiggyCartSync()

    /// `waiting`: the last try failed in a way that passes (Swiggy busy or slow); a retry is set.
    enum Phase: Equatable { case idle, syncing, waiting, ready, failed }

    /// What was last sent to Swiggy, how, and the cart Swiggy answered with.
    private(set) var items: [SwiggyBridgeClient.WantedItem] = []
    private(set) var mode: ShopMode = .value
    private(set) var cart: SwiggyBridgeClient.InstamartCart?
    private(set) var phase: Phase = .idle

    @ObservationIgnored private var build: Task<SwiggyBridgeClient.InstamartCart, Error>?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var attempts = 0
    /// While Swiggy has asked us to wait: when the queued retry runs. Asking sooner only gets
    /// "busy" again (and the bridge refuses before reaching Swiggy), so don't.
    @ObservationIgnored private var retryAt: Date?
    /// The wait above is Swiggy's own rate limit. Other waits (server offline, slow) let a
    /// person's "Try again" go through at once.
    @ObservationIgnored private var rateLimited = false
    private static let maxAttempts = 5

    static let addressStorageKey = "swiggy_selected_address_id"
    var selectedAddressId: String? {
        didSet {
            if let selectedAddressId, !selectedAddressId.isEmpty {
                UserDefaults.standard.set(selectedAddressId, forKey: Self.addressStorageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.addressStorageKey)
            }
        }
    }

    private init() {
        selectedAddressId = UserDefaults.standard.string(forKey: Self.addressStorageKey)
    }

    /// The grocery list changed: rebuild the cart after a short pause. An empty list leaves the
    /// Swiggy cart alone (the user may have shopped already).
    func schedule(_ wanted: [SwiggyBridgeClient.WantedItem], mode: ShopMode) {
        debounce?.cancel()
        // Only into the person's own Swiggy account, once they've signed in to it.
        guard SwiggyAccount.shared.isConnected, !wanted.isEmpty, !matches(wanted, mode) || phase == .failed else { return }
        attempts = 0
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.start(wanted, mode: mode)
        }
    }

    /// Keep the cart in step with the grocery list: everything not yet ticked off, shopped the
    /// way the user last chose.
    func follow(_ list: [GroceryItem], baseServings: [String: Int] = [:]) {
        schedule(GrocerySort.cartItems(list.filter { !$0.checked }, baseServings: baseServings),
                 mode: ShopMode.saved ?? .value)
    }

    /// True once the Swiggy cart holds exactly these items, shopped this way.
    func isReady(for wanted: [SwiggyBridgeClient.WantedItem], mode: ShopMode) -> Bool {
        phase == .ready && matches(wanted, mode) && cart != nil
    }

    /// Building, or waiting to try again: either way the cart is on its way.
    func isSyncing(_ wanted: [SwiggyBridgeClient.WantedItem], mode: ShopMode) -> Bool {
        (phase == .syncing || phase == .waiting) && matches(wanted, mode)
    }

    /// The cart for these items: at once if it's already built, else the build in flight,
    /// else a new build (a recipe's "Add to Swiggy Cart", a filtered list, a new shop mode).
    func cart(for wanted: [SwiggyBridgeClient.WantedItem], mode: ShopMode) async throws -> SwiggyBridgeClient.InstamartCart {
        debounce?.cancel()
        if matches(wanted, mode), let cart, phase == .ready { return cart }
        if matches(wanted, mode), phase == .waiting, rateLimited, let retryAt, retryAt > .now {
            throw SwiggyBridgeClient.BridgeError.busy(retryAfter: Int(retryAt.timeIntervalSinceNow.rounded(.up)))
        }
        if !matches(wanted, mode) || build == nil || phase == .failed || phase == .waiting {
            attempts = 0
            start(wanted, mode: mode)
        }
        guard let build else { throw SwiggyBridgeClient.BridgeError.unreachable }
        return try await build.value
    }

    /// Swiggy no longer holds what we built (the cart never landed, or was emptied there):
    /// forget it, so the next `cart(for:)` builds it again instead of showing a cart that isn't real.
    func forgetBuiltCart() {
        build?.cancel()
        build = nil
        cart = nil
        phase = .idle
    }

    /// Switch delivery address and invalidate the cached cart so the next build uses the new address.
    func selectAddress(_ id: String) {
        let clean = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != selectedAddressId else { return }
        selectedAddressId = clean
        forgetBuiltCart()
    }

    /// Disconnected (or signed out): forget the cart we built for that account.
    func reset() {
        debounce?.cancel()
        retry?.cancel()
        build?.cancel()
        build = nil
        items = []
        cart = nil
        phase = .idle
        attempts = 0
        retryAt = nil
        rateLimited = false
        selectedAddressId = nil
    }

    /// The +/- steppers changed the cart; keep it so reopening shows the same quantities.
    func remember(_ updated: SwiggyBridgeClient.InstamartCart) {
        cart = updated
    }

    /// Same things to buy, the same way, whatever the order (screens sort differently).
    private func matches(_ wanted: [SwiggyBridgeClient.WantedItem], _ wantedMode: ShopMode) -> Bool {
        wantedMode == mode && wanted.count == items.count && Set(wanted) == Set(items)
    }

    private func start(_ wanted: [SwiggyBridgeClient.WantedItem], mode wantedMode: ShopMode) {
        build?.cancel()
        retry?.cancel()
        attempts += 1
        retryAt = nil
        rateLimited = false
        items = wanted
        mode = wantedMode
        phase = .syncing
        let addressId = selectedAddressId
        let task = Task { try await SwiggyBridgeClient.instamartCart(for: wanted, mode: wantedMode, addressId: addressId) }
        build = task
        Task { [weak self] in
            let result = await task.result
            guard let self, self.build == task else { return }   // a newer build took over
            switch result {
            case .success(let built):
                self.cart = built
                self.phase = .ready
            case .failure(let error):
                self.cart = nil
                // Swiggy busy or slow: try again on our own, quietly, a few times.
                if let delay = (error as? SwiggyBridgeClient.BridgeError)?.retryDelay,
                   self.attempts < Self.maxAttempts {
                    self.phase = .waiting
                    if case .busy? = error as? SwiggyBridgeClient.BridgeError { self.rateLimited = true }
                    self.retryAt = .now.addingTimeInterval(TimeInterval(delay.components.seconds))
                    self.retry = Task { [weak self] in
                        try? await Task.sleep(for: delay)
                        guard !Task.isCancelled, let self, self.matches(wanted, wantedMode) else { return }
                        self.start(wanted, mode: wantedMode)
                    }
                } else {
                    self.phase = .failed
                }
            }
        }
    }
}
