#if DEBUG || WIDGET_RENDER
import SwiftUI
import WidgetKit

@MainActor
enum WidgetPreviewCases {
    static let now = Date()
    static let sample = SleepTimeEntry(date: now, snapshot: .sample(at: now))
    static let fresh = SleepTimeEntry(date: now, snapshot: .init(
        lastNightSeconds: sample.snapshot.lastNightSeconds, lastNightEndedAt: now, lastNightScore: 92))
    static let stale = SleepTimeEntry(date: now, snapshot: .init(
        lastNightSeconds: sample.snapshot.lastNightSeconds,
        lastNightEndedAt: Calendar.current.date(byAdding: .day, value: -3, to: now), lastNightScore: 78))
}

#if !WIDGET_RENDER
#Preview("Home Small", as: .systemSmall) {
    SleepTimeWidget()
} timeline: {
    WidgetPreviewCases.sample
    WidgetPreviewCases.fresh
    WidgetPreviewCases.stale
}

#Preview("Home Medium", as: .systemMedium) {
    SleepTimeWidget()
} timeline: {
    WidgetPreviewCases.sample
    WidgetPreviewCases.fresh
    WidgetPreviewCases.stale
}

#Preview("Lock Screen Circular", as: .accessoryCircular) {
    SleepAccessoryWidget()
} timeline: {
    WidgetPreviewCases.sample
    WidgetPreviewCases.fresh
    WidgetPreviewCases.stale
}

#Preview("Lock Screen Rectangular", as: .accessoryRectangular) {
    SleepAccessoryWidget()
} timeline: {
    WidgetPreviewCases.sample
    WidgetPreviewCases.fresh
    WidgetPreviewCases.stale
}

#Preview("Privacy — all families") {
    let entry = WidgetPreviewCases.fresh
    return VStack {
        SleepTimeWidgetView(entry: entry, familyOverride: .systemSmall)
            .padding(16).frame(width: 158, height: 158).background(WidgetTheme.NightBackground())
        SleepTimeWidgetView(entry: entry, familyOverride: .systemMedium)
            .padding(16).frame(width: 338, height: 158).background(WidgetTheme.NightBackground())
        HStack {
            SleepAccessoryWidgetView(entry: entry, layoutOverride: .circular)
                .padding(7).frame(width: 72, height: 72).background(AccessoryWidgetBackground())
            SleepAccessoryWidgetView(entry: entry, layoutOverride: .rectangular)
                .padding(11).frame(width: 160, height: 72)
        }
    }
    .environment(\.colorScheme, .dark)
    .redacted(reason: .privacy)
}
#endif
#endif