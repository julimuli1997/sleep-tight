import SwiftUI
import WidgetKit

struct WidgetAction<Content: View>: View {
    @Environment(\.redactionReasons) private var redactionReasons
    let copy: WidgetCopy
    var circular = false
    /// The Home Screen tile draws the duration, not the score, so it must not speak a
    /// number it does not show. The medium tile does draw the score and window, so it
    /// passes `medium: true`; the accessory family keeps the compact label.
    var home = false
    var medium = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        Group {
            if copy.isRecording {
                Button(intent: StopRecordingIntent(sessionID: copy.sessionID)) { label }
                    .buttonStyle(.plain)
            } else {
                if circular {
                    // WidgetKit does not support Link on accessoryCircular.
                    label.widgetURL(WidgetBridge.sleepURL)
                } else {
                    Link(destination: WidgetBridge.sleepURL) { label }
                        .buttonStyle(.plain)
                }
            }
        }
        .accessibilityLabel(copy.accessibilityLabel(home: home, medium: medium, circular: circular, redacted: !redactionReasons.isEmpty))
    }

    private var label: some View { content().contentShape(Rectangle()) }
}
