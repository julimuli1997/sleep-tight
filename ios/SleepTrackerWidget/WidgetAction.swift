import SwiftUI
import WidgetKit

/// Leaves WidgetKit's default app-open behaviour on an overdue tile; tapping its
/// warning must not silently start a recording. All other tiles use the same intents.
struct WidgetAction<Content: View>: View {
    let copy: WidgetCopy
    var home = false
    var circular = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        // Apply above ActionContent so the composite accessibility label sees the
        // same redaction reasons as its readouts. Identity glyphs and state text opt out.
        ActionContent(copy: copy, home: home, circular: circular, content: content)
            .privacySensitive()
    }

    private struct ActionContent: View {
        @Environment(\.redactionReasons) private var redactionReasons
        let copy: WidgetCopy
        let home: Bool
        let circular: Bool
        let content: () -> Content

        var body: some View {
            Group {
                if copy.isRecording {
                    Button(intent: StopRecordingIntent()) { label }
                        .buttonStyle(.plain)
                } else if copy.state == .overdue {
                    label.accessibilityElement(children: .ignore)
                } else {
                    Button(intent: StartRecordingIntent()) { label }
                        .buttonStyle(.plain)
                }
            }
            .accessibilityLabel(copy.accessibilityLabel(home: home, circular: circular, redacted: !redactionReasons.isEmpty))
        }

        private var label: some View { content().contentShape(Rectangle()) }
    }
}