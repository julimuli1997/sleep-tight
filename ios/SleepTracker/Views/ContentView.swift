import SwiftUI

struct ContentView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager

    /// Owns cross-tab navigation ("show this event on the graph"). Created here so the
    /// tab bar and the pushed History screens share one instance.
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

enum AppTab: Hashable {
    case sleep
    case history
    case insights
    case settings
}

struct MainTabView: View {
    @State private var selection: AppTab
    @EnvironmentObject private var insightsRouter: InsightsRouter
    init() {
        // Diagnostic only, inert without the flag: `-ui.tab insights` opens that tab at
        // launch. A simulator here is headless (no Simulator.app to click), so the only
        // way to screenshot a tab other than the first is to start on it.
        var initial: AppTab = .sleep
        switch UserDefaults.standard.string(forKey: "ui.tab") {
        case "history": initial = .history
        case "insights": initial = .insights
        case "settings": initial = .settings
        default: break
        }
        _selection = State(initialValue: initial)
    }

    var body: some View {
        TabView(selection: $selection) {
            RecordingView()
                .tabItem { Label("Sleep", systemImage: "moon.fill") }
                .tag(AppTab.sleep)
            HistoryView()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag(AppTab.history)
            InsightsView()
                .tabItem { Label("Insights", systemImage: "chart.xyaxis.line") }
                .tag(AppTab.insights)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(AppTab.settings)
        }
        .tint(Theme.indigo)
        // A finding chip in History asks for the graph; the request is a value, so the
        // switch happens once per tap and never on a stray redraw.
        .onChange(of: insightsRouter.request) { _, _ in
            selection = .insights
        }
    }
}
