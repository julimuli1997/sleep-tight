import Foundation

/// Premium decisions, kept free of the RevenueCat SDK and SwiftUI.
///
/// The SDK wrappers (`EntitlementService`, `OfferingManager`) own configuration and
/// network calls; this file owns only what counts as premium, in which order the paywall
/// shows products, which paywall state is on screen, and whether sync is allowed. That
/// separation is what lets `scripts/verify-entitlement-policy.swift` compile with plain
/// `swiftc` — no simulator, no RevenueCat account, no live offering.
enum EntitlementPolicy {
    /// RevenueCat entitlement identifier that gates premium features. The dashboard
    /// defines this identifier; a renamed entitlement silently unlocks nothing.
    static let premiumEntitlementID = "sleep_tight_pro"

    // MARK: - Entitlement matching

    /// True only when the named entitlement is active. The check is exact and
    /// case-sensitive: RevenueCat keys are identifiers, not display strings.
    static func hasPremium(activeEntitlementIDs: Set<String>) -> Bool {
        activeEntitlementIDs.contains(premiumEntitlementID)
    }

    // MARK: - Sync gate

    static let syncBlockedCopy =
        "Session sync is a Premium feature. Upgrade to sync your nights across devices."

    /// The message the sync screen shows, or nil when sync is allowed. One function, so
    /// the gate and its copy cannot drift apart.
    static func syncBlockedMessage(isPremium: Bool) -> String? {
        isPremium ? nil : syncBlockedCopy
    }

    // MARK: - Product ordering

    /// Paywall tiers in display order. A `PackageType` maps to one of these; anything
    /// else is `.other` and keeps its dashboard order behind the three known tiers.
    enum ProductTier: Int, CaseIterable {
        case lifetime = 0
        case annual = 1
        case monthly = 2
        case other = 3
    }

    /// Indices of `tiers` in display order: lifetime, annual, monthly, then the rest.
    /// The sort is stable for ties, so equal tiers keep the dashboard's order and the
    /// paywall never reshuffles between launches.
    static func orderedIndices(tiers: [ProductTier]) -> [Int] {
        tiers.indices.sorted { lhs, rhs in
            let left = tiers[lhs].rawValue
            let right = tiers[rhs].rawValue
            return left == right ? lhs < rhs : left < right
        }
    }

    // MARK: - Paywall state

    /// The four mutually exclusive screens the paywall can show. `failed` carries the
    /// message so an error cannot be rendered as an empty offering.
    enum PaywallState: Equatable {
        case loading
        case failed(String)
        case empty
        case ready
    }

    /// Loading wins while a fetch is in flight; an error beats an empty list because
    /// "could not load" and "nothing configured" need different copy.
    static func paywallState(isLoading: Bool, error: String?, productCount: Int) -> PaywallState {
        if isLoading { return .loading }
        if let error, !error.isEmpty { return .failed(error) }
        if productCount == 0 { return .empty }
        return .ready
    }

    static let dashboardEmptyHint = "Check your RevenueCat dashboard and try again."
    static let localFirstEmptyHint = "Subscriptions are not available in this build."

    /// The second line under "No subscription options available". A local-first build
    /// deliberately has no RevenueCat configuration, so pointing the user at the dashboard
    /// would send them to fix something that is not broken.
    static func emptyOfferingHint(revenueCatEnabled: Bool) -> String {
        revenueCatEnabled ? dashboardEmptyHint : localFirstEmptyHint
    }

    // MARK: - SDK availability

    /// RevenueCat may only be configured when the build asked for it and a key exists.
    /// `Purchases.shared` traps when the SDK was not configured, so every call site is
    /// gated on this one answer. Debug builds compile the flag out and stay local-first.
    static func shouldConfigureRevenueCat(compiledIn: Bool, apiKey: String) -> Bool {
        compiledIn && !apiKey.isEmpty
    }
}
