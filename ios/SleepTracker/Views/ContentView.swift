import SwiftUI

struct ContentView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager

    /// Owns cross-screen navigation ("show this event on the graph"). Created here so the
    /// History list and the graph it pushes share one instance.
    @StateObject private var insightsRouter = InsightsRouter()

    /// No login gate: with no backend there is no account, and a screen that asks for
    /// one would be the last piece of the retired server still standing in the way.
    var body: some View {
        MainTabView()
            .tint(Theme.indigo)
            .environmentObject(insightsRouter)
            // Inert without a launch argument; see AnalysisProbe.
            .task { await AnalysisProbe.runIfRequested(manager: sessionManager) }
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
    @EnvironmentObject private var insightsRouter: InsightsRouter
    @EnvironmentObject private var sessionManager: SleepSessionManager
    init() {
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
        _selection = State(initialValue: initial)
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
            // Room for the pill, so the last row of a Form or list is readable.
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: 64) }

            MoonPillBar(selection: $selection, isArmed: sessionManager.armedPlan != nil)
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
        }
        .tint(Theme.indigo)
        // A finding chip asks for the graph; History owns both views, so it decides what
        // "show the graph" means. The request is a value, so it fires once per tap.
        .onChange(of: insightsRouter.request) { _, _ in
            selection = .history
        }
    }
}
