import SwiftUI

struct ContentView: View {
    @EnvironmentObject var apiClient: APIClient

    var body: some View {
        Group {
            if apiClient.isAuthenticated {
                MainTabView()
            } else {
                LoginView()
            }
        }
    }
}

struct MainTabView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager

    var body: some View {
        TabView {
            RecordingView()
                .tabItem { Label("Sleep", systemImage: "moon.fill") }
            HistoryView()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
        .tint(.indigo)
    }
}
