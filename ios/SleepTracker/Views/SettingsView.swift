import SwiftUI

/// Local settings plus the account entry point. All account state is held by the
/// injected `AuthStore`; nothing here talks to the network directly.
struct SettingsView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var scheme
    /// The pill bar's measured clearance. This tab owns its own `ScrollView`, so it
    /// pads its own end instead of relying on the `TabView`'s inset.
    @Environment(\.barClearance) private var barClearance

    /// The appearance row's storage. `AppAppearance.storageKey` is the only spelling of
    /// the key; `AppearanceScope` at the app root reads the same one, so the pick and the
    /// window can never disagree. The raw `String` (not a `Codable` blob) is what makes
    /// `-app.appearance dark` work as a launch argument.
    @AppStorage(AppAppearance.storageKey) private var appearanceRaw = AppAppearance.system.rawValue

    private enum AuthSheet: String, Identifiable {
        case signIn
        case signUp
        var id: String { rawValue }
    }

    @State private var authSheet: AuthSheet?
    @State private var showPaywall = false

    /// The whole settings surface of the feature: one switch.
    private var armingToggle: Binding<Bool> {
        Binding(
            get: { sessionManager.armingEnabled },
            set: { on in
                var updated = sessionManager.policy
                updated.mode = on ? .scheduled : .manual
                sessionManager.applyPolicy(updated)
            }
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: Space.xl) {
                        identity
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .card(padding: Space.xl)

                        VStack(alignment: .leading, spacing: Space.s) {
                            SectionLabel(text: "Account")
                            NavigationLink {
                                AccountView()
                            } label: {
                                infoRow("Account", accountSummary, chevron: true)
                            }
                            .buttonStyle(.plain)
                            .card(padding: Space.xl)

                            if auth.user == nil {
                                HStack(spacing: Space.s) {
                                    Button("Sign In") { authSheet = .signIn }
                                        .buttonStyle(SoftButtonStyle())
                                    Button("Create Account") { authSheet = .signUp }
                                        .buttonStyle(SoftButtonStyle())
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .card(padding: Space.xl)
                            }

                            caption(auth.isAuthenticated
                                    ? "Server, Apple Account linking, session sync and sign-out. Completed nights can sync when online."
                                    : "Optional. This iPhone works without an account. Sign in to sync completed nights.")
                        }

                        // MARK: - Premium

                        VStack(alignment: .leading, spacing: Space.s) {
                            SectionLabel(text: "Premium")

                            // Upgrade / status row
                            Button {
                                showPaywall = true
                            } label: {
                                premiumRow
                            }
                            .buttonStyle(.plain)
                            .card(padding: Space.xl)

                            // Customer Center — manage subscription, payment method, etc.
                            Button {
                                Task { await EntitlementService.shared.showCustomerCenter() }
                            } label: {
                                HStack {
                                    Image(systemName: "creditcard")
                                        .foregroundStyle(.secondary)
                                    Text("Subscription settings")
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    chevronGlyph
                                }
                                .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .card(padding: Space.xl)

                            caption("Sync your nights across devices and unlock cloud-powered analysis.")
                        }

                        VStack(alignment: .leading, spacing: Space.s) {
                            SectionLabel(text: "Recording")
                            Toggle("Scheduled nights", isOn: armingToggle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                                .card(padding: Space.xl)
                            caption(sessionManager.armingEnabled
                                    ? "Pick the window with the star on the Sleep tab. Off: tapping the moon records immediately."
                                    : "Off: tapping the moon starts recording immediately, exactly as before.")
                        }

                        VStack(alignment: .leading, spacing: Space.s) {
                            SectionLabel(text: "Analysis")
                            NavigationLink {
                                AISettingsView()
                            } label: {
                                infoRow("AI Model", providerSummary, chevron: true)
                            }
                            .buttonStyle(.plain)
                            .card(padding: Space.xl)
                            caption("A night is analysed from its graph. Automatic analysis is off by default; when on, it sends aggregates only — never the audio.")
                        }

                        // Between "what the night records" and "what the app is": the
                        // sections above change the recording, this one changes only the
                        // drawing, so it sits next to About rather than above the switch that
                        // can cost a night.
                        VStack(alignment: .leading, spacing: Space.s) {
                            SectionLabel(text: "Appearance")
                            MenuPickerRow(
                                "Appearance",
                                selection: AppAppearance.binding(from: $appearanceRaw),
                                accessibilityLabel: "Appearance",
                                accessibilityHint: "Switches the whole app to that appearance immediately."
                            ) {
                                ForEach(AppAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            // The value keeps the accent, resolved from the same scheme as
                            // the card: the screen's `.tint` is the trait-backed indigo and
                            // can lag a forced appearance by a frame.
                            .tint(Theme.ink(.indigo, scheme))
                            .card(padding: Space.xl)
                            caption("System follows your iPhone. Light and Dark keep Sleep Tight in that appearance, whatever your iPhone is set to.")
                        }

                        VStack(alignment: .leading, spacing: Space.s) {
                            SectionLabel(text: "About")
                            VStack(alignment: .leading, spacing: Space.m) {
                                infoRow("Audio detection", "Event-based")
                                infoRow("Sample rate", "16 kHz mono")
                                infoRow("Clip duration", "30s per event")
                                infoRow("Where it stays", "This iPhone")
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .card(padding: Space.xl)
                        }
                    }
                    .padding(.horizontal, Space.l)
                    .padding(.top, Space.l)
                    .padding(.bottom, barClearance + Space.s)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .tint(Theme.indigo)
            .fullScreenCover(item: $authSheet) { sheet in
                LoginView(opensSignup: sheet == .signUp, isPresentedAsSheet: true)
                    .environmentObject(auth)
            }
            .fullScreenCover(isPresented: $showPaywall) {
                PaywallView()
                    .environmentObject(EntitlementService.shared)
                    .environmentObject(OfferingManager.shared)
            }
        }
    }

    /// "No key saved" is worth saying out loud: without a key every analysis fails
    /// with the same message, and the reason belongs one tap away from where it is set.
    private var providerSummary: String {
        let config = LocalSettings.config()
        guard config.hasKey else { return "No key saved. Add one to analyze a night." }
        return "\(config.provider) · \(config.model)"
    }

    private var accountSummary: String {
        if let email = auth.user?.email { return email }
        return "This iPhone only"
    }

    private var premiumRow: some View {
        let isPremium = EntitlementService.shared.isPremium
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack {
                        Image(systemName: isPremium ? "crown.fill" : "crown")
                            .foregroundStyle(isPremium ? Theme.indigo : .secondary)
                        Text(isPremium ? "Premium" : "Upgrade to Premium")
                            .fontWeight(.semibold)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Space.s) {
                        Text(isPremium ? "Sync and cloud analysis active" : "Sync · Cloud analysis")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !isPremium { chevronGlyph }
                    }
                }
            } else {
                LabeledContent {
                    HStack(spacing: Space.s) {
                        Text(isPremium ? "Active" : "Sync · Cloud analysis")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                        if !isPremium { chevronGlyph }
                    }
                } label: {
                    HStack(spacing: Space.xs) {
                        Image(systemName: isPremium ? "crown.fill" : "crown")
                            .foregroundStyle(isPremium ? Theme.indigo : .secondary)
                        Text(isPremium ? "Premium" : "Upgrade to Premium")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The row every card uses: label leading, value trailing, and a stack at
    /// accessibility sizes so neither half is squeezed to a sliver.
    @ViewBuilder
    private func infoRow(_ title: String, _ value: String, chevron: Bool = false) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(title)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Space.s) {
                        Text(value)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if chevron { chevronGlyph }
                    }
                }
            } else {
                LabeledContent {
                    HStack(spacing: Space.s) {
                        Text(value)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                        if chevron { chevronGlyph }
                    }
                } label: {
                    Text(title)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var chevronGlyph: some View {
        Image(systemName: "chevron.right")
            .font(.system(.footnote, design: .rounded).weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    /// A card's footer prose: a caption under the card, never inside it.
    private func caption(_ text: String) -> some View {
        Text(text)
            .font(TypeScale.caption.font)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The identity row, stacked at accessibility sizes.
    ///
    /// It was an `HStack` of icon + title + subtitle + `Spacer` + version. At AX5 on a
    /// 320-pt column the three text runs got ~30 pt each and SwiftUI broke them to one
    /// character per line — "Sl / ee / p / Tig / ht" next to "0.4. / 1 / (9)". The same
    /// fault `SessionRowView` was fixed for; this row was missed in that pass and is
    /// fixed the same way: stack, and give the version its own line.
    private var identity: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // Icon above the text, not beside it: at AX5 on a 320-pt column the
                // 52-pt mark plus its spacing leaves ~214 pt for the wordmark, and
                // "On-device sleep analysis" then truncates mid-word at three lines.
                // Above it, the text has the full 280 pt.
                VStack(alignment: .leading, spacing: Space.m) {
                    identityMark
                    identityWordmark(wraps: true)
                    version
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: Space.m) {
                    identityMark
                    identityWordmark(wraps: false)
                    Spacer(minLength: Space.s)
                    version
                }
            }
        }
    }

    private var identityMark: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .fill(Theme.accent)
                .frame(width: 52, height: 52)
                .shadow(color: Theme.indigo.opacity(0.30), radius: 12, y: 5)
            Image(systemName: "moon.fill")
                .font(.system(size: 24))
                .foregroundStyle(Theme.cream)
                .offset(x: -1)
        }
        .accessibilityHidden(true)
    }

    /// Two runs that may wrap as text, never one character per line: `fixedSize` on the
    /// vertical axis is what gives them the full width instead of the leftover sliver.
    private func identityWordmark(wraps: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Sleep Tight")
                .font(.system(.headline, design: .rounded))
                .lineLimit(wraps ? 2 : nil)
                .fixedSize(horizontal: false, vertical: true)
            Text("On-device sleep analysis")
                .font(TypeScale.caption.font)
                .foregroundStyle(.secondary)
                .lineLimit(wraps ? 3 : nil)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var version: some View {
        Text(AppVersion.display)
            .font(TypeScale.caption.font(tabularDigits: true))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
    }
}
