import SwiftUI
import WidgetKit

#if !WIDGET_RENDER
struct SleepAccessoryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetBridge.accessoryWidgetKind, provider: SleepTimeProvider()) { entry in
            SleepAccessoryWidgetView(entry: entry)
                .containerBackground(for: .widget) { AccessoryWidgetBackground() }
        }
        .configurationDisplayName("Sleep Tight · Lock Screen")
        .description("See your sleep score or the night's status. Tap to open Sleep Tight or stop a recording.")
        // Leave widgetContentMargins under WidgetKit control for each placement.
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}
#endif