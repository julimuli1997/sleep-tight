import AppIntents
import Foundation

// Keep the v1 type name so an already-rendered Start button continues to work after an update.
struct StartRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "Open & start"
    static var description = IntentDescription("Opens Sleep Tight and starts listening.")
    static var isDiscoverable: Bool = false
    static var openAppWhenRun: Bool = true
    @available(iOS 26, macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Armed start time") var armedDeadline: Date?

    init() {}

    init(armedDeadline: Date?) { self.armedDeadline = armedDeadline }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if SLEEP_TRACKER_APP
        await WidgetSync.shared.openAndStart(armedDeadline: armedDeadline)
        #else
        // A foreground intent runs in the host app. Never leave a deferred start in the store.
        try requireHostApp()
        #endif
        return .result()
    }

    private func requireHostApp() throws { throw WidgetIntentError.hostRequired }
}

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
        guard let id = sessionID.flatMap(UUID.init(uuidString:)) else { return .result() }
        let command = WidgetCommand.stopSession(id)
        #if SLEEP_TRACKER_APP
        WidgetSync.shared.stop(command)
        #else
        // The recorder process is already running. Avoid overwriting a current stop
        // with a tap from an older timeline, and validate again in the recorder process.
        guard WidgetStore.load()?.sessionID == id else { return .result() }
        guard WidgetStore.request(command) else { throw WidgetIntentError.syncUnavailable }
        #endif
        return .result()
    }
}

private enum WidgetIntentError: LocalizedError {
    case hostRequired, syncUnavailable

    var errorDescription: String? {
        switch self {
        case .hostRequired: "Open Sleep Tight to start recording."
        case .syncUnavailable: "Couldn't reach Sleep Tight to stop recording."
        }
    }
}
