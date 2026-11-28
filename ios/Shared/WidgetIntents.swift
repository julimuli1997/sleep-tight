import AppIntents
import Foundation
import WidgetKit

// Retire cached foreground buttons safely on upgrade. A legacy tap must not start
// a differently scoped recording or leave a command for the next app launch.
struct StartRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh Sleep Tight widget"
    static var isDiscoverable: Bool = false
    static var openAppWhenRun: Bool = false
    @available(iOS 26, macOS 26, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Armed start time") var armedDeadline: Date?

    init() {}

    func perform() async -> some IntentResult {
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.widgetKind)
        return .result()
    }
}

#if os(iOS)
@available(iOS 18, *)
struct StartWidgetRecordingIntent: AudioRecordingIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Start recording (up to 8 hours)"
    static var description = IntentDescription("Starts a limited sleep recording without opening the app.")
    static var isDiscoverable: Bool = false
    static var openAppWhenRun: Bool = false
    @available(iOS 26, macOS 26, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Armed start time") var armedDeadline: Date?

    init() {}
    init(armedDeadline: Date?) { self.armedDeadline = armedDeadline }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if SLEEP_TRACKER_APP
        try await WidgetSync.shared.startFromWidget(armedDeadline: armedDeadline)
        #else
        // The system must dispatch this intent to the app's copy of perform().
        try requireHostApp()
        #endif
        return .result()
    }

    private func requireHostApp() throws { throw WidgetIntentError.hostRequired }
}
#endif

struct StopRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop the night"
    static var description = IntentDescription("Stops the recording shown on the widget.")
    static var isDiscoverable: Bool = false
    static var openAppWhenRun: Bool = false
    @available(iOS 26, macOS 26, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Session ID") var sessionID: String?

    init() {}

    init(sessionID: UUID?) {
        self.sessionID = sessionID?.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let id = sessionID.flatMap(UUID.init(uuidString:)) else {
            // A tap from a legacy or malformed timeline cannot name a session. Say so
            // instead of returning success for a button that did nothing.
            throw WidgetIntentError.invalidSession
        }
        let command = WidgetCommand.stopSession(id)
        #if SLEEP_TRACKER_APP
        guard WidgetSync.shared.stop(command) else { throw WidgetIntentError.staleSession }
        #else
        // The recorder process is already running. Avoid overwriting a current stop
        // with a tap from an older timeline, and validate again in the recorder process.
        // An unreadable store is not "already stopped": the tap could not be delivered.
        guard let pending = WidgetStore.load() else { throw WidgetIntentError.staleSession }
        guard pending.sessionID == id else { throw WidgetIntentError.staleSession }
        guard WidgetStore.request(command) else { throw WidgetIntentError.syncUnavailable }
        #endif
        return .result()
    }
}

private enum WidgetIntentError: LocalizedError {
    case hostRequired, syncUnavailable, invalidSession, staleSession

    var errorDescription: String? {
        switch self {
        case .hostRequired: "Widget recording is unavailable. Open Sleep Tight to record in the app."
        case .syncUnavailable: "Couldn't reach Sleep Tight to stop recording."
        case .invalidSession: "This recording link is out of date. Open Sleep Tight to check the night."
        case .staleSession: "This recording is no longer active. Open Sleep Tight to check the night."
        }
    }
}
