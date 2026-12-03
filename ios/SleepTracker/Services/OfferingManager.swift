import Foundation
import RevenueCat

/// Fetches RevenueCat offerings and exposes products by tier.
@MainActor
final class OfferingManager: ObservableObject {
    static let shared = OfferingManager()

    @Published private(set) var offerings: Offerings?
    @Published private(set) var error: String?
    @Published private(set) var isLoading = true

    private init() {
        // Fetching needs Purchases.configure(), which EntitlementService performs.
        // The app starts that fetch after configuration.
    }

    /// Fetches the latest offerings from RevenueCat and caches them.
    func fetchOfferings() {
        isLoading = true
        error = nil

        Purchases.shared.getOfferings { [weak self] offerings, error in
            guard let self else { return }

            if let error {
                self.error = "Could not load subscription options: \(error.localizedDescription)"
                self.isLoading = false
                return
            }

            self.offerings = offerings
            self.isLoading = false
        }
    }

    /// The "default" offering configured in the RevenueCat dashboard.
    var currentOffering: Offering? {
        offerings?.current
    }

    /// All products from the current offering, or empty array if not loaded.
    var products: [StoreProduct] {
        currentOffering?.availablePackages.map(\.storeProduct) ?? []
    }

    /// Lifetime (one-time purchase) product, if available.
    var lifetimeProduct: StoreProduct? {
        currentOffering?.lifetime?.storeProduct
    }

    /// Yearly subscription product, if available.
    var yearlyProduct: StoreProduct? {
        currentOffering?.annual?.storeProduct
    }

    /// Monthly subscription product, if available.
    var monthlyProduct: StoreProduct? {
        currentOffering?.monthly?.storeProduct
    }

    /// Refreshes offerings from the server. Call after a purchase or restore.
    func refresh() {
        fetchOfferings()
    }
}
