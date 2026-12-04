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
        //
        // Local-first builds never configure the SDK, so no fetch can ever arrive: leave
        // the loading state here or the paywall would spin forever in a Debug build.
        if !EntitlementService.isRevenueCatEnabled {
            isLoading = false
        }
    }

    /// Fetches the latest offerings from RevenueCat and caches them.
    func fetchOfferings() {
        guard EntitlementService.isRevenueCatEnabled else {
            isLoading = false
            return
        }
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
    ///
    /// The dashboard does not promise an order, so the paywall cannot rely on it:
    /// lifetime first, then annual, then monthly, then any other package in the order the
    /// offering returned it. `EntitlementPolicy.orderedIndices` is the tested rule.
    var products: [StoreProduct] {
        let packages = currentOffering?.availablePackages ?? []
        let tiers = packages.map { Self.tier(for: $0.packageType) }
        return EntitlementPolicy.orderedIndices(tiers: tiers).map { packages[$0].storeProduct }
    }

    private static func tier(for type: PackageType) -> EntitlementPolicy.ProductTier {
        switch type {
        case .lifetime: return .lifetime
        case .annual: return .annual
        case .monthly: return .monthly
        default: return .other
        }
    }

    /// Refreshes offerings from the server. Call after a purchase or restore.
    func refresh() {
        fetchOfferings()
    }
}
