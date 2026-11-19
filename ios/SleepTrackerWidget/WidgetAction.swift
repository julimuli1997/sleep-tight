import SwiftUI
import WidgetKit

struct WidgetAction<Content: View>: View {
    @Environment(\.redactionReasons) private var redactionReasons
    let copy: WidgetCopy
    var home = false
    var circular = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        Group {
            if copy.isRecording {
                Button(intent: StopRecordingIntent(sessionID: copy.sessionID)) { label }
                    .buttonStyle(.plain)
            } else if copy.opensWithoutStarting {
                if circular {
                    // WidgetKit does not support Link on accessoryCircular.
                    label.widgetURL(WidgetBridge.sleepURL)
                } else {
                    Link(destination: WidgetBridge.sleepURL) { label }
                        .buttonStyle(.plain)
                }
            } else {
                Button(intent: StartRecordingIntent(armedDeadline: copy.armedDeadline)) { label }
                    .buttonStyle(.plain)
            }
        }
        .accessibilityLabel(copy.accessibilityLabel(home: home, circular: circular, redacted: !redactionReasons.isEmpty))
    }

    private var label: some View { content().contentShape(Rectangle()) }
}
