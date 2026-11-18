import SwiftUI

@main
struct SleepTrackerApp: App {
    @StateObject private var sessionManager = SleepSessionManager()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Diagnostic only: `-alarm.probe YES` schedules a real alarm and writes the
        // outcome to Documents/alarm-probe.log. Does nothing without the flag.
        AlarmController.shared.runProbeIfRequested()
        // `-alarm.cancel YES` removes every pending alarm of this app. The alarm is
        // registered with the system and outlives the process, so this is the only
        // way to take back a stray one (a test run, or a force-quit while armed).
        AlarmController.shared.cancelAllIfRequested()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(sessionManager)
                // The widget's only two touchpoints in the app: publish what the night
                // is doing, and perform a press that arrived while we were not running.
                .task {
                    WidgetSync.shared.attach(sessionManager)
                    // `-widget.probe …` only. Inert otherwise; see WidgetProbe.
                    await WidgetProbe.runIfRequested(manager: sessionManager)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        let widget = WidgetSync.shared
                        if !widget.drainCommands() { widget.republish() }
                    }
                }
        }
    }
}
