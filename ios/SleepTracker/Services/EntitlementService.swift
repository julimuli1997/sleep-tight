import Foundation
import RevenueCat

/// RevenueCat integration. Wraps the SDK so the rest of the app never depends on it
/// directly. Manages configuration, entitlements, purchases, and the Customer Center.
@MainActor
final class EntitlementService: ObservableObject {
    static let shared = EntitlementService()

    @Published private(set) var isPremium = false
    @Published var isPaywallPresented = false
    @Published private(set) var isLoading = true
    @Published private(set) var error: String?

    private let offerings = OfferingManager.shared
    /// Keeps `isPremium` live from RevenueCat's customer-info stream. The stored task and
    /// its `cancel()` exist for tests and a future teardown; the `shared` singleton never
    /// deinits, so normal shutdown does not cancel it. The task holds `self` weakly, so
    /// the singleton is not kept alive by its own observer.
    private var customerInfoTask: Task<Void, Never>?

    private init() {
        configure()
    }

    #if AUTH_TEST
    /// Test harness only: lets the simulator probe force premium state.
    /// Release and Debug builds contain no such override.
    private static var authTestPremiumOverride: Bool? {
        guard let raw = ProcessInfo.processInfo.environment["AUTH_TEST_PREMIUM"] else { return nil }
        return raw == "1"
    }
    #endif

    // MARK: - Configuration

    /// True when this build may talk to RevenueCat. `SLEEP_TIGHT_REVENUECAT` is a Release
    /// config flag, so Debug and AuthTest compile this to `false` and stay local-first:
    /// no `Purchases.configure()`, no customer data, no network.
    ///
    /// AUTH_TEST is excluded on purpose: the SDK treats a `test_` key as a Release build
    /// and traps, and the harness forces premium state via `AUTH_TEST_PREMIUM` instead.
    static let isRevenueCatEnabled: Bool = {
        #if SLEEP_TIGHT_REVENUECAT && !AUTH_TEST
        return EntitlementPolicy.shouldConfigureRevenueCat(
            compiledIn: true,
            apiKey: revenueCatAPIKey
        )
        #else
        return false
        #endif
    }()

    private func configure() {
        guard Self.isRevenueCatEnabled else {
            // Local-first builds: skip the SDK entirely, but still honour the AuthTest
            // override in `updatePremiumStatus()` and leave the paywall out of its
            // loading state.
            updatePremiumStatus()
            return
        }

        // RevenueCat is configured without an app user ID, so it assigns an anonymous
        // ID. A purchase made before sign-in is therefore not linked to the account, and
        // restore on another device can misattribute the entitlement. The fix is
        // `Purchases.shared.logIn(_:)` / `logOut()` driven by `AuthStore`, but it is
        // deferred to the auth lane: `AuthStore` is not a singleton (the app owns one
        // instance) and its `user?.id` only exists after the async `bootstrap()`, later
        // than this one-time configure.
        Purchases.configure(withAPIKey: Self.revenueCatAPIKey)
        #if DEBUG
        Purchases.logLevel = .debug
        #else
        // Release/TestFlight: `.debug` logs customer identifiers, product IDs and
        // purchase-flow detail to the device console.
        Purchases.logLevel = .warn
        #endif

        // Configuration must precede any Purchases.shared access.
        offerings.fetchOfferings()
        // Load initial entitlements.
        updatePremiumStatus()
        // Keep `isPremium` live: expiry, Family Sharing, refunds and purchases made in
        // another session arrive on this stream, not only on a manual refresh.
        observeCustomerInfo()
    }

    /// RevenueCat public SDK key, injected at build time. `project.yml` writes
    /// `$(REVENUECAT_API_KEY)` into Info.plist and Xcode expands the build setting when it
    /// copies the plist. No key literal lives in Swift, so a build without the setting
    /// has no key and stays local-first.
    private static let revenueCatAPIKey: String = {
        #if SLEEP_TIGHT_REVENUECAT && !AUTH_TEST
        return Bundle.main.object(forInfoDictionaryKey: "RevenueCatAPIKey") as? String ?? ""
        #else
        return ""
        #endif
    }()

    // MARK: - Entitlements

    /// Checks whether the user holds the premium entitlement.
    func updatePremiumStatus() {
        #if AUTH_TEST
        if let forced = Self.authTestPremiumOverride {
            isPremium = forced
            isLoading = false
            return
        }
        #endif
        guard Self.isRevenueCatEnabled else {
            isPremium = false
            isLoading = false
            return
        }
        isLoading = true
        Purchases.shared.getCustomerInfo { [weak self] customerInfo, error in
            guard let self else { return }

            if let error {
                // Keep the last known premium state: the stream may have applied a newer
                // value than this failing one-shot fetch.
                self.error = "Could not load subscription status: \(error.localizedDescription)"
                self.isLoading = false
                return
            }

            guard let customerInfo else {
                self.isPremium = false
                self.isLoading = false
                return
            }

            self.apply(customerInfo)
        }
    }

    /// Refreshes entitlements (use after purchase or restore).
    func refresh() async {
        #if AUTH_TEST
        if let forced = Self.authTestPremiumOverride {
            isPremium = forced
            isLoading = false
            return
        }
        #endif
        guard Self.isRevenueCatEnabled else {
            isPremium = false
            return
        }
        do {
            let info = try await Purchases.shared.customerInfo()
            apply(info)
        } catch {
            self.error = "Could not refresh subscription status."
            // A refresh can begin while `isLoading` is still true from an earlier fetch;
            // without this the paywall would stay in `.loading` forever.
            isLoading = false
        }
    }

    /// One place that turns customer info into `isPremium`, shared by the initial fetch,
    /// a manual refresh and the live stream so the three cannot disagree.
    private func apply(_ customerInfo: CustomerInfo) {
        isPremium = EntitlementPolicy.hasPremium(
            activeEntitlementIDs: Set(customerInfo.entitlements.active.keys)
        )
        isLoading = false
    }

    /// Subscribes to RevenueCat's customer-info stream. The task is `@MainActor` by
    /// inheritance, so `apply` stays main-actor isolated; `[weak self]` breaks the
    /// self → task → self cycle.
    private func observeCustomerInfo() {
        customerInfoTask?.cancel()
        customerInfoTask = Task { [weak self] in
            for await customerInfo in Purchases.shared.customerInfoStream {
                guard let self else { return }
                self.apply(customerInfo)
            }
        }
    }

    // MARK: - Purchases

    /// Purchases the given product. Returns true on success.
    @discardableResult
    func purchase(_ product: StoreProduct) async -> Bool {
        guard Self.isRevenueCatEnabled else {
            self.error = "Subscriptions are not available in this build."
            return false
        }
        do {
            let result = try await Purchases.shared.purchase(product: product)
            if result.userCancelled {
                return false
            }
            error = nil
            // Apply the fresh customer info the purchase returned, then refetch the
            // offering so a consumed package cannot be bought twice from stale UI.
            apply(result.customerInfo)
            offerings.refresh()
            return true
        } catch {
            self.error = "Purchase failed: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Restore

    /// Restores previous purchases.
    func restorePurchases() async {
        guard Self.isRevenueCatEnabled else {
            self.error = "Subscriptions are not available in this build."
            return
        }
        do {
            error = nil
            try await Purchases.shared.restorePurchases()
            await refresh()
            offerings.refresh()
        } catch {
            self.error = "Restore failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Customer Center

    /// Presents the RevenueCat Customer Center for subscription management.
    func showCustomerCenter() async {
        guard Self.isRevenueCatEnabled else {
            self.error = "Subscriptions are not available in this build."
            return
        }
        do {
            try await Purchases.shared.showManageSubscriptions()
        } catch {
            self.error = "Could not open subscription settings: \(error.localizedDescription)"
        }
    }

    /// Presents our own PaywallView (sheet attached at the app root).
    func presentPaywall() {
        isPaywallPresented = true
    }

    /// Clears a surfaced error (the paywall's dismiss button).
    func dismissError() {
        error = nil
    }
}
