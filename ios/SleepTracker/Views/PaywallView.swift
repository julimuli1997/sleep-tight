import SwiftUI
import RevenueCat

/// The subscription paywall. Shows all available products from RevenueCat with
/// their formatted prices and lets the user subscribe to any tier.
struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var entitlements: EntitlementService
    @EnvironmentObject private var offerings: OfferingManager
    @State private var isPresentingRestore = false
    @State private var isPurchasing = false

    var body: some View {
        ZStack {
            AppBackground()

            switch EntitlementPolicy.paywallState(
                isLoading: offerings.isLoading,
                error: offerings.error,
                productCount: offerings.products.count
            ) {
            case .loading:
                ProgressView("Loading options…")
                    .foregroundStyle(Theme.cream)
            case .failed(let message):
                VStack(spacing: Space.m) {
                    Text("Couldn't load subscription options")
                        .font(.headline)
                        .foregroundStyle(Theme.cream)
                    Text(message)
                        .font(TypeScale.body.font)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Space.l)
                    Button("Try again") {
                        offerings.fetchOfferings()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.indigo)
                }
            case .empty:
                VStack(spacing: Space.m) {
                    Image(systemName: "circle.slash")
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                    Text("No subscription options available")
                        .font(.headline)
                        .foregroundStyle(Theme.cream)
                    Text(EntitlementPolicy.emptyOfferingHint(
                        revenueCatEnabled: EntitlementService.isRevenueCatEnabled
                    ))
                        .font(TypeScale.body.font)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Space.l)
                }
            case .ready:
                subscriptionView
            }
        }
    }

    // MARK: - Subscription UI

    private var subscriptionView: some View {
        ScrollView {
            VStack(spacing: Space.xl) {
                // Header
                VStack(spacing: Space.m) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(Theme.indigo)
                        .symbolEffect(.bounce)

                    Text("Sleep Tight Premium")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Theme.cream)

                    Text("Sync your nights across devices\nand unlock cloud-powered analysis")
                        .font(TypeScale.body.font)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, Space.l)

                // Features
                VStack(spacing: Space.m) {
                    featureRow(
                        icon: "iphone.stack.fill",
                        title: "Multi-device sync",
                        description: "Your nights, available on every device"
                    )
                    featureRow(
                        icon: "brain.head.profile",
                        title: "Cloud analysis",
                        description: "AI insights, processed on our servers"
                    )
                    featureRow(
                        icon: "cloud.fill",
                        title: "Cloud backup",
                        description: "Your data, safe and recoverable"
                    )
                }
                .padding(.horizontal, Space.l)

                // A failed purchase must not be silent: `EntitlementService.error` carries
                // the RevenueCat message and stays until the user dismisses it.
                if let error = entitlements.error {
                    HStack(alignment: .top, spacing: Space.s) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.coral)
                        Text(error)
                            .font(TypeScale.caption.font)
                            .foregroundStyle(Theme.cream)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button {
                            entitlements.dismissError()
                        } label: {
                            Image(systemName: "xmark")
                                .font(TypeScale.caption.font)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss error")
                    }
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
                }

                // Product cards
                VStack(spacing: Space.m) {
                    ForEach(offerings.products, id: \.productIdentifier) { product in
                        productCard(product)
                    }
                }
                .padding(.horizontal, Space.l)

                // Restore purchases
                Button {
                    isPresentingRestore = true
                } label: {
                    Text("Restore Purchases")
                        .font(TypeScale.caption.font)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $isPresentingRestore) {
                    RestoreConfirmationView()
                }

                // App Store Guideline 3.1.2(a): an auto-renewable subscription paywall must
                // link to the Terms of Use and a Privacy Policy. Neither URL is documented
                // in this repo (no App Store metadata in-tree, and `PrivacyView` is the
                // in-app data policy, not a legal page), so this spot stays empty until the
                // owner supplies both. Do not invent a URL.
                legalLinks

                Spacer(minLength: Space.l)
            }
            .padding(.bottom, Space.l)
        }

        // Dismiss button pinned to bottom
        .overlay(alignment: .bottom) {
            Button {
                dismiss()
            } label: {
                Text("Maybe later")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(.bottom, Space.l)
        }
    }

    private func productCard(_ product: StoreProduct) -> some View {
        let isLifetime = product.productType == .nonConsumable
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack {
                Text(product.localizedPriceString)
                    .font(TypeScale.dataTitle.font.weight(.semibold))
                    .foregroundStyle(isLifetime ? Theme.gold : Theme.indigo)

                Spacer()

                if isLifetime {
                    Text("Lifetime")
                        .font(TypeScale.caption.font.weight(.semibold))
                        .foregroundStyle(Theme.gold)
                        .padding(.horizontal, Space.s)
                        .padding(.vertical, Space.xs)
                        .background(Theme.gold.opacity(0.15))
                        .clipShape(Capsule())
                }
            }

            if let subscriptionPeriod = product.subscriptionPeriod {
                let period = Self.formatPeriod(subscriptionPeriod.value, unit: subscriptionPeriod.unit)
                Text(period)
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task {
                    isPurchasing = true
                    let success = await entitlements.purchase(product)
                    if success {
                        dismiss()
                    }
                    isPurchasing = false
                }
            } label: {
                Text(isLifetime ? "Get Lifetime" : "Subscribe")
                    .font(TypeScale.body.font.weight(.semibold))
                    .foregroundStyle(Theme.cream)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.m)
                    .background {
                        RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                            .fill(Theme.indigo)
                    }
                    .opacity(isPurchasing ? 0.6 : 1)
            }
            .buttonStyle(.plain)
            .disabled(isPurchasing)
        }
        .padding(Space.l)
        .card()
    }

    private static func formatPeriod(_ value: Int, unit: SubscriptionPeriod.Unit) -> String {
        let periodWord: String
        switch unit {
        case .day: periodWord = "day"
        case .week: periodWord = "week"
        case .month: periodWord = "month"
        case .year: periodWord = "year"
        @unknown default: periodWord = "period"
        }
        return value == 1 ? periodWord : "\(periodWord)s"
    }

    // MARK: - Features

    private func featureRow(icon: String, title: String, description: String) -> some View {
        HStack(spacing: Space.m) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(Theme.indigo)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(TypeScale.body.font.weight(.semibold))
                    .foregroundStyle(Theme.cream)
                Text(description)
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Legal

    /// Required App Store links (Terms of Use, Privacy Policy). Empty on purpose: the repo
    /// documents neither URL, so filling this in is the owner's decision, not an
    /// invention. Add two `Link`s here once the URLs exist.
    @ViewBuilder
    private var legalLinks: some View {
        EmptyView()
    }
}

/// Simple restore confirmation sheet.
private struct RestoreConfirmationView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var entitlements: EntitlementService

    var body: some View {
        NavigationStack {
            VStack(spacing: Space.l) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.indigo)

                Text("Restore Purchases")
                    .font(.headline)

                Text("This will restore any previous purchases on this Apple ID.")
                    .font(TypeScale.body.font)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Button {
                    Task {
                        await entitlements.restorePurchases()
                        dismiss()
                    }
                } label: {
                    Text("Restore")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Space.m)
                        .background(Theme.indigo)
                        .foregroundStyle(Theme.cream)
                        .cornerRadius(Theme.tileRadius)
                }
                .buttonStyle(.plain)

                Button("Cancel") { dismiss() }
                    .buttonStyle(.plain)
            }
            .padding()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

#Preview {
    PaywallView()
        .environmentObject(EntitlementService.shared)
        .environmentObject(OfferingManager.shared)
}
