import SwiftUI

@main
struct SleepTrackerApp: App {
    @StateObject private var sessionManager = SleepSessionManager()
    @StateObject private var apiClient = APIClient()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(sessionManager)
                .environmentObject(apiClient)
        }
    }
}
