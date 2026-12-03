import SwiftUI

@main
struct SleepTrackerApp: App {
    @ObservedObject private var widget = WidgetSync.shared
    @StateObject private var auth = AuthStore()
    @StateObject private var sync = SyncManager.shared
    @StateObject private var offerings = OfferingManager.shared
    @ObservedObject private var entitlements = EntitlementService.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Move a provider key written by an older build out of the keychain group the
        // widget can read. Idempotent, app-only, and before any settings read below.
        KeychainHelper.migrateProviderKeysIfNeeded()
        // A killed transcription run leaves its converted parts in `tmp`. They are a
        // night's speech, so they are removed at launch instead of waiting for iOS.
        SpeechTranscriptionService.sweepTemporaryDirectories()
        // Diagnostic only: `-alarm.probe YES` schedules a real alarm and writes the
        // outcome to Documents/alarm-probe.log. Does nothing without the flag.
        AlarmController.shared.runProbeIfRequested()
        // `-alarm.cancel YES` removes every pending alarm of this app. The alarm is
        // registered with the system and outlives the process, so this is the only
        // way to take back a stray one (a test run, or a force-quit while armed).
        AlarmController.shared.cancelAllIfRequested()
        // Diagnostic only: `-appearance.probe YES` walks Dark → Light → System on a timer
        // and logs each step, so the live switch and the return to System can be captured
        // without a tap. Does nothing without the flag.
        AppearanceProbe.runIfRequested()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(sleepRoute: widget.sleepRoute)
                // The user's System / Light / Dark choice, applied to the whole app: the
                // SwiftUI environment and the UIKit trait collection, from one value.
                // Above every `.sheet`, because none of them carries its own modifier.
                .modifier(AppearanceScope())
                .environmentObject(widget.manager)
                .environmentObject(auth)
                .environmentObject(sync)
                .environmentObject(offerings)
                .environmentObject(EntitlementService.shared)
                .sheet(isPresented: $entitlements.isPaywallPresented) {
                    PaywallView()
                        .environmentObject(EntitlementService.shared)
                        .environmentObject(OfferingManager.shared)
                }
                .onOpenURL { widget.open($0) }
                .task {
                    widget.attach()
                    widget.manager.authStore = auth
                    await auth.bootstrap()
                    if auth.isAuthenticated, !auth.isOffline {
                        await sync.syncNow(auth: auth, sessionManager: widget.manager)
                    }
                    // `-widget.probe …` only. Inert otherwise; see WidgetProbe.
                    await WidgetProbe.runIfRequested(manager: widget.manager)
                }
                .onReceive(NotificationCenter.default.publisher(for: SleepSessionManager.sessionsDidChange)) { _ in
                    Task {
                        await sync.syncNow(auth: auth, sessionManager: widget.manager)
                    }
                }
                .onChange(of: auth.isAuthenticated) { _, signedIn in
                    if !signedIn, !auth.isBootstrapping {
                        sync.reset()
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        widget.didBecomeActive()
                        Task {
                            await sync.syncNow(auth: auth, sessionManager: widget.manager)
                        }
                    }
                }
        }
    }
}
