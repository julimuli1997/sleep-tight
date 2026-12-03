import Foundation
import RevenueCat

/// RevenueCat integration. Wraps the SDK so the rest of the app never depends on it
/// directly. Manages configuration, entitlements, purchases, and the Customer Center.
@MainActor
final class EntitlementService: ObservableObject {
    static let shared = EntitlementService()

    /// RevenueCat entitlement identifier that gates premium features.
    static let premiumEntitlementID = "sleep_tight_pro"

    @Published private(set) var isPremium = false
    @Published var isPaywallPresented = false
    @Published private(set) var isLoading = true
    @Published private(set) var error: String?

    private let offerings = OfferingManager.shared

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

    private func configure() {
        let apiKey = Self.revenueCatAPIKey
        Purchases.configure(withAPIKey: apiKey)
        Purchases.logLevel = .debug

        // Configuration must precede any Purchases.shared access.
        offerings.fetchOfferings()
        // Load initial entitlements.
        updatePremiumStatus()
    }

    /// RevenueCat API key. Set via Xcode build settings (REVENUECAT_API_KEY).
    private static var revenueCatAPIKey: String {
        #if AUTH_TEST
        // AUTH_TEST must never configure RevenueCat with a test_ key: the SDK
        // treats that as a Release build and traps. The harness forces premium
        // state, so this key only needs to be syntactically valid.
        return "appl_auth_test_placeholder"
        #elseif SLEEP_TIGHT_REVENUECAT
        return ProcessInfo.processInfo.environment["REVENUECAT_API_KEY"]
            ?? "test_ZXVNWzuPowkQhUmnNdWzThpdKAG"
        #else
        return "test_ZXVNWzuPowkQhUmnNdWzThpdKAG"
        #endif
    }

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
        isLoading = true
        Purchases.shared.getCustomerInfo { [weak self] customerInfo, error in
            guard let self else { return }

            if let error {
                self.error = "Could not load subscription status: \(error.localizedDescription)"
                self.isPremium = false
                self.isLoading = false
                return
            }

            guard let customerInfo else {
                self.isPremium = false
                self.isLoading = false
                return
            }

            self.isPremium = customerInfo.entitlements.active.keys
                .contains(Self.premiumEntitlementID)
            self.isLoading = false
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
        do {
            let info = try await Purchases.shared.customerInfo()
            isPremium = info.entitlements.active.keys.contains(Self.premiumEntitlementID)
        } catch {
            self.error = "Could not refresh subscription status."
        }
    }

    // MARK: - Purchases

    /// Purchases the given product. Returns true on success.
    @discardableResult
    func purchase(_ product: StoreProduct) async -> Bool {
        do {
            let result = try await Purchases.shared.purchase(product: product)
            if result.userCancelled {
                return false
            }
            // Refresh entitlements from the fresh customer info.
            await refresh()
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
        do {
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
}
