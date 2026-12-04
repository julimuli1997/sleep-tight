import Foundation

/// Proves the premium decisions, not the network.
///
/// Everything here fails silently in the app: a renamed entitlement unlocks nothing, an
/// inverted sync gate blocks paying users, a dashboard-order paywall puts the cheapest
/// tier first, and an error rendered as "no options" hides the reason. None of that needs
/// a RevenueCat account, a logged-in customer or a simulator, so this harness compiles
/// against the pure policy file and runs in a second:
///
///     swiftc -parse-as-library -O -o /tmp/verify-entitlement-policy \
///       scripts/verify-entitlement-policy.swift \
///       ios/SleepTracker/Services/EntitlementPolicy.swift && /tmp/verify-entitlement-policy
///
/// The SDK wrappers (`EntitlementService`, `OfferingManager`) only call these functions;
/// whether RevenueCat actually returns `sleep_tight_pro` stays a sandbox test.
@main
struct VerifyEntitlementPolicy {
    static var failures = 0

    static func check(_ label: String, _ condition: Bool, _ detail: String = "") {
        if condition {
            print("PASS \(label)")
        } else {
            failures += 1
            print("FAIL \(label) \(detail)")
        }
    }

    static func main() {
        // The dashboard must define exactly this identifier.
        check(
            "premium entitlement id is sleep_tight_pro",
            EntitlementPolicy.premiumEntitlementID == "sleep_tight_pro",
            "got \(EntitlementPolicy.premiumEntitlementID)"
        )

        // Exact, case-sensitive matching. A display name is not an entitlement id, and a
        // family of `sleep_tight_pro_*` keys must not unlock the app.
        check(
            "the premium id counts as premium",
            EntitlementPolicy.hasPremium(activeEntitlementIDs: ["sleep_tight_pro"])
        )
        check(
            "premium plus other entitlements still counts",
            EntitlementPolicy.hasPremium(activeEntitlementIDs: ["legacy", "sleep_tight_pro"])
        )
        check(
            "a case difference is not premium",
            !EntitlementPolicy.hasPremium(activeEntitlementIDs: ["SLEEP_TIGHT_PRO"])
        )
        check(
            "a prefixed id is not premium",
            !EntitlementPolicy.hasPremium(activeEntitlementIDs: ["sleep_tight_pro_yearly"])
        )
        check(
            "an unrelated entitlement is not premium",
            !EntitlementPolicy.hasPremium(activeEntitlementIDs: ["pro"])
        )
        check(
            "no active entitlements is not premium",
            !EntitlementPolicy.hasPremium(activeEntitlementIDs: [])
        )

        // The sync gate: premium passes silently, free gets the one pinned sentence.
        check(
            "premium sync is not blocked",
            EntitlementPolicy.syncBlockedMessage(isPremium: true) == nil
        )
        let blocked = EntitlementPolicy.syncBlockedMessage(isPremium: false)
        check("free sync is blocked", blocked != nil)
        check(
            "the blocked copy is the pinned sentence",
            blocked == "Session sync is a Premium feature. Upgrade to sync your nights across devices.",
            "got \(blocked ?? "nil")"
        )
        check("the blocked copy names Premium", blocked?.contains("Premium") == true)

        // Display order: lifetime, annual, monthly, then whatever the dashboard returned.
        let dashboardOrder: [EntitlementPolicy.ProductTier] = [.other, .monthly, .lifetime, .annual]
        check(
            "paywall order is lifetime, annual, monthly, remainder",
            EntitlementPolicy.orderedIndices(tiers: dashboardOrder) == [2, 3, 1, 0],
            "got \(EntitlementPolicy.orderedIndices(tiers: dashboardOrder))"
        )
        check(
            "the known tiers keep their ladder",
            EntitlementPolicy.orderedIndices(tiers: [.monthly, .other, .annual, .lifetime]) == [3, 2, 0, 1],
            "got \(EntitlementPolicy.orderedIndices(tiers: [.monthly, .other, .annual, .lifetime]))"
        )

        // Ties keep the dashboard's order (stable), so the paywall does not reshuffle
        // between launches when two packages share a tier.
        let ties: [EntitlementPolicy.ProductTier] = [.other, .lifetime, .other, .lifetime]
        check(
            "ties keep the dashboard order",
            EntitlementPolicy.orderedIndices(tiers: ties) == [1, 3, 0, 2],
            "got \(EntitlementPolicy.orderedIndices(tiers: ties))"
        )

        // Degenerate offerings must not crash and must not invent an index.
        check(
            "an empty offering stays empty",
            EntitlementPolicy.orderedIndices(tiers: []).isEmpty
        )
        check(
            "a single product keeps its index",
            EntitlementPolicy.orderedIndices(tiers: [.annual]) == [0]
        )

        // The paywall's four states, including the precedence that made an error look
        // like an empty offering.
        check(
            "loading wins while a fetch is in flight",
            EntitlementPolicy.paywallState(isLoading: true, error: nil, productCount: 0) == .loading
        )
        check(
            "loading beats an error",
            EntitlementPolicy.paywallState(isLoading: true, error: "boom", productCount: 3) == .loading
        )
        check(
            "an error is shown even with products cached",
            EntitlementPolicy.paywallState(isLoading: false, error: "boom", productCount: 3) == .failed("boom")
        )
        check(
            "an empty error string is not a failure",
            EntitlementPolicy.paywallState(isLoading: false, error: "", productCount: 0) == .empty
        )
        check(
            "no products and no error is empty",
            EntitlementPolicy.paywallState(isLoading: false, error: nil, productCount: 0) == .empty
        )
        check(
            "products with no error is ready",
            EntitlementPolicy.paywallState(isLoading: false, error: nil, productCount: 2) == .ready
        )

        // The empty state's second line. A local-first build must not send the user to a
        // dashboard that is not involved; an enabled build with a genuinely empty offering
        // still must.
        check(
            "an enabled build points at the dashboard",
            EntitlementPolicy.emptyOfferingHint(revenueCatEnabled: true)
                == "Check your RevenueCat dashboard and try again.",
            "got \(EntitlementPolicy.emptyOfferingHint(revenueCatEnabled: true))"
        )
        check(
            "a local-first build explains the build instead",
            EntitlementPolicy.emptyOfferingHint(revenueCatEnabled: false)
                == "Subscriptions are not available in this build.",
            "got \(EntitlementPolicy.emptyOfferingHint(revenueCatEnabled: false))"
        )
        check(
            "the local-first hint does not mention the dashboard",
            !EntitlementPolicy.emptyOfferingHint(revenueCatEnabled: false)
                .localizedCaseInsensitiveContains("dashboard")
        )
        check(
            "the two empty-state hints differ",
            EntitlementPolicy.emptyOfferingHint(revenueCatEnabled: true)
                != EntitlementPolicy.emptyOfferingHint(revenueCatEnabled: false)
        )

        // `Purchases.shared` traps when the SDK was not configured, so this answer gates
        // every call site. Debug (flag compiled out) and a keyless build must both say no.
        check(
            "release with a key configures RevenueCat",
            EntitlementPolicy.shouldConfigureRevenueCat(compiledIn: true, apiKey: "appl_abc")
        )
        check(
            "a test key still configures",
            EntitlementPolicy.shouldConfigureRevenueCat(compiledIn: true, apiKey: "test_abc")
        )
        check(
            "release without a key does not configure",
            !EntitlementPolicy.shouldConfigureRevenueCat(compiledIn: true, apiKey: "")
        )
        check(
            "a debug build (flag compiled out) never configures",
            !EntitlementPolicy.shouldConfigureRevenueCat(compiledIn: false, apiKey: "appl_abc")
        )

        if failures == 0 {
            print("ALL PASS")
        } else {
            print("\(failures) FAILURE(S)")
            exit(1)
        }
    }
}
