import SwiftUI

@main
struct SleepTrackerApp: App {
    @StateObject private var sessionManager = SleepSessionManager()
    @StateObject private var apiClient = APIClient()

    init() {
        // Diagnostic only: `-alarm.probe YES` schedules a real alarm and writes the
        // outcome to Documents/alarm-probe.log. Does nothing without the flag.
        AlarmController.shared.runProbeIfRequested()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(sessionManager)
                .environmentObject(apiClient)
        }
    }
}
