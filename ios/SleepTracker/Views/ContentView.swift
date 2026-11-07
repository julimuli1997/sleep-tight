import SwiftUI

struct ContentView: View {
    /// No login gate: with no backend there is no account, and a screen that asks for
    /// one would be the last piece of the retired server still standing in the way.
    var body: some View {
        MainTabView()
            .tint(Theme.indigo)
    }
}

struct MainTabView: View {
    var body: some View {
        TabView {
            RecordingView()
                .tabItem { Label("Sleep", systemImage: "moon.fill") }
            HistoryView()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
        .tint(Theme.indigo)
    }
}
