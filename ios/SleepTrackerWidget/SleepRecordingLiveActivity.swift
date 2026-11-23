#if os(iOS)
import ActivityKit
import SwiftUI
import WidgetKit

struct SleepRecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SleepRecordingActivity.self) { context in
            HStack {
                Label(context.state.startedAt == nil ? "Starting Sleep Tight…" : "Sleep Tight is recording",
                      systemImage: "mic.fill")
                Spacer()
                if let start = context.state.startedAt, start < context.state.deadline {
                    Text(timerInterval: start...context.state.deadline, countsDown: false)
                        .monospacedDigit()
                }
            }
            .padding()
            .widgetURL(WidgetBridge.recordingURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    Label(context.state.startedAt == nil ? "Starting Sleep Tight…" : "Sleep Tight is recording",
                          systemImage: "mic.fill")
                }
            } compactLeading: {
                Image(systemName: "moon.fill")
            } compactTrailing: {
                Image(systemName: "mic.fill")
            } minimal: {
                Image(systemName: "mic.fill")
            }
            .widgetURL(WidgetBridge.recordingURL)
        }
    }
}
#endif