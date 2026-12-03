import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager
    @EnvironmentObject private var auth: AuthStore
    let sleepRoute: UUID?

    /// Owns cross-screen navigation ("show this event on the graph"). Created here so the
    /// History list and the graph it pushes share one instance.
    @StateObject private var insightsRouter = InsightsRouter()
    /// The bootstrap spinner gets an escape after five seconds.
    @State private var showBootstrapEscape = false

    var body: some View {
        Group {
            if auth.isBootstrapping {
                ZStack {
                    AppBackground()
                    VStack(spacing: Space.l) {
                        ProgressView()
                            .tint(Theme.indigo)
                            .accessibilityLabel("Starting Sleep Tight")
                        if showBootstrapEscape {
                            Text("Trying \(ServerConfig.baseURLString)")
                                .font(TypeScale.caption.font)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Continue offline") {
                                auth.skipBootstrap()
                            }
                            .buttonStyle(SoftButtonStyle())
                            .accessibilityHint("Uses the app without contacting the server")
                        }
                    }
                    .padding(Space.xl)
                }
                .task {
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled, auth.isBootstrapping else { return }
                    showBootstrapEscape = true
                    UIAccessibility.post(
                        notification: .announcement,
                        argument: "Server is not answering. Continue offline is available."
                    )
                }
            } else if auth.isAuthenticated || auth.isOffline {
                MainTabView(sleepRoute: sleepRoute)
                    .tint(Theme.indigo)
                    .environmentObject(insightsRouter)
                    .modifier(WidthProbe())
                    // Inert without a launch argument; see AnalysisProbe.
                    .task { await AnalysisProbe.runIfRequested(manager: sessionManager) }
            } else {
                LoginView()
            }
        }
    }
}

/// `-ui.width 320` — a layout width, not a device.
///
/// The 320-pt column cannot be produced by any simulator on this runtime: iPhone SE (1st
/// gen) is the only 320-pt phone and it stops at iOS 15, while the app needs 17+. Pinning
/// the width keeps the *environment* real (font metrics, dynamic type, safe areas) and
/// narrows only the space the layout has, which is the condition that breaks.
private struct WidthProbe: ViewModifier {
    private var width: CGFloat? {
        guard let value = UserDefaults.standard.string(forKey: "ui.width"),
              let points = Double(value), points > 0 else { return nil }
        return CGFloat(points)
    }

    func body(content: Content) -> some View {
        if let width {
            content
                .frame(width: width)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
        } else {
            content
        }
    }
}

/// Four tabs. The graph is not one of them any more: a night's list and its graph answer
/// the same question ("how did last night go?"), so they live under History and the tab
/// bar keeps room for Sounds.
enum AppTab: Hashable {
    case sleep
    case history
    case sounds
    case settings
}

struct MainTabView: View {
    @State private var selection: AppTab
    let sleepRoute: UUID?
    /// The pill bar's own height, measured by `MoonPillBarHeightKey`. Zero until the first
    /// layout pass, which is why `barInset` floors it at the resting height instead of
    /// using it raw.
    @State private var barHeight: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var insightsRouter: InsightsRouter
    @EnvironmentObject private var sessionManager: SleepSessionManager

    private var isArmed: Bool { sessionManager.armedPlan != nil }

    /// Measured, floored, and computed by `BarClearance` so the arithmetic has a test.
    private var barInset: CGFloat {
        BarClearance.inset(
            capsule: barHeight,
            isArmed: isArmed,
            isAccessibility: dynamicTypeSize.isAccessibilitySize
        )
    }

    init(sleepRoute: UUID?) {
        self.sleepRoute = sleepRoute
        // Diagnostic only, inert without the flag: `-ui.tab sounds` opens that tab at
        // launch. A simulator here is headless (no Simulator.app to click), so the only
        // way to screenshot a tab other than the first is to start on it.
        var initial: AppTab = .sleep
        switch UserDefaults.standard.string(forKey: "ui.tab") {
        case "history", "insights": initial = .history
        case "sounds": initial = .sounds
        case "settings": initial = .settings
        default: break
        }
        _selection = State(initialValue: sleepRoute == nil ? initial : .sleep)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selection) {
                RecordingView()
                    .tabItem { Label("Sleep", systemImage: "moon.fill") }
                    .toolbar(.hidden, for: .tabBar)
                    .tag(AppTab.sleep)
                HistoryView()
                    .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                    .toolbar(.hidden, for: .tabBar)
                    .tag(AppTab.history)
                SoundsView()
                    .tabItem { Label("Sounds", systemImage: "ear.and.waveform") }
                    .toolbar(.hidden, for: .tabBar)
                    .tag(AppTab.sounds)
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                    .toolbar(.hidden, for: .tabBar)
                    .tag(AppTab.settings)
            }
            // Room for the pill, measured — never a literal. `64` was 14 pt short of a
            // 54-pt bar at rest (the clipped line in the AX5 screenshots) and would be
            // 40 pt short once the bar's labels scale.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: barInset)
            }

            MoonPillBar(selection: $selection, isArmed: isArmed)
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
                .background(GeometryReader { geo in
                    Color.clear
                        .onAppear { PageEndProbe.bar(minY: geo.frame(in: .global).minY, height: geo.size.height) }
                        .onChange(of: geo.frame(in: .global).minY) { _, value in
                            PageEndProbe.bar(minY: value, height: geo.size.height)
                        }
                })
        }
        .onPreferenceChange(MoonPillBarHeightKey.self) { height in
            // A preference is zero before the first layout and non-zero after: without
            // this transaction the inset would animate from 0 on every launch.
            withTransaction(Transaction(animation: nil)) { barHeight = height }
        }
        .environment(\.barClearance, barInset)
        .tint(Theme.indigo)
        .onChange(of: sleepRoute) { _, route in
            if route != nil { selection = .sleep }
        }
        // A finding chip asks for the graph; History owns both views, so it decides what
        // "show the graph" means. The request is a value, so it fires once per tap.
        .onChange(of: insightsRouter.request) { _, _ in
            selection = .history
        }
    }
}
