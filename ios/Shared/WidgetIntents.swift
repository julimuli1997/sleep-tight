import AppIntents
import Foundation

/// What a widget button press can ask for. Both intents live in the shared folder, so
/// the app and the widget compile the same type — that is what lets the system hand the
/// press to whichever process is alive.
///
/// The split is not cosmetic, it is the iOS constraint written down:
///
/// - **Starting** needs the app in the foreground. iOS gives no way to open a
///   microphone from a background widget process, so the intent asks the app to come
///   forward and the app opens the night where it always does.
/// - **Stopping** does not: while a night runs, the app is alive (active audio session),
///   so it reads the command from the shared container and stops on its own. The user's
///   hand never has to reopen the app at 6 a.m.
struct StartRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "Start the night"
    static var description = IntentDescription("Opens Sleep Tight and starts listening.")
    /// The microphone is only available to the app's own process.
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        WidgetStore.request(.start)
        return .result()
    }
}

struct StopRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop the night"
    static var description = IntentDescription("Stops the recording that is running.")
    /// No foreground: the recording app is alive and drains this itself.
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        WidgetStore.request(.stop)
        return .result()
    }
}
