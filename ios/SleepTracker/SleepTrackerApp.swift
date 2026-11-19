import SwiftUI

@main
struct SleepTrackerApp: App {
    @ObservedObject private var widget = WidgetSync.shared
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
            ContentView(sleepRoute: widget.sleepRoute, isOpeningAndStarting: widget.isOpeningAndStarting)
                .environmentObject(widget.manager)
                .onOpenURL { widget.open($0) }
                .task {
                    widget.attach()
                    // `-widget.probe …` only. Inert otherwise; see WidgetProbe.
                    await WidgetProbe.runIfRequested(manager: widget.manager)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { widget.didBecomeActive() }
                }
        }
    }
}
