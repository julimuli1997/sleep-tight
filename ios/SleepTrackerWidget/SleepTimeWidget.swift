import SwiftUI
import WidgetKit

struct SleepTimeEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    var channelAvailable = true
}

/// One provider for both kinds. SwiftUI draws the live readouts; entries are only
/// needed when the state changes, including expiration while the app is dead.
struct SleepTimeProvider: TimelineProvider {
    func placeholder(in context: Context) -> SleepTimeEntry {
        let now = Date()
        return SleepTimeEntry(date: now, snapshot: .sample(at: now))
    }

    func getSnapshot(in context: Context, completion: @escaping (SleepTimeEntry) -> Void) {
        let now = Date()
        let snapshot = WidgetStore.load() ?? (context.isPreview ? .sample(at: now) : WidgetSnapshot())
        completion(SleepTimeEntry(date: now, snapshot: snapshot,
                                  channelAvailable: context.isPreview || WidgetStore.activeChannel != .unavailable))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SleepTimeEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetStore.load() ?? WidgetSnapshot()
        let channelAvailable = WidgetStore.activeChannel != .unavailable
        let entries = WidgetCopy.entryDates(for: snapshot, now: now).map {
            SleepTimeEntry(date: $0, snapshot: snapshot, channelAvailable: channelAvailable)
        }
        completion(Timeline(entries: entries, policy: .after(WidgetCopy.nextRefresh(for: snapshot, now: now))))
    }
}

struct SleepTimeWidget: Widget {
    static let kind = WidgetBridge.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: SleepTimeProvider()) { entry in
            SleepTimeWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetTheme.NightBackground() }
        }
        .configurationDisplayName("Sleep Tight")
        .description("Start a recording of up to 8 hours on iOS 18 or later, or stop a running session here.")
        .supportedFamilies([.systemSmall, .systemMedium])
        // Keep the interactive region full-bleed. The view insets the artwork, not the button.
        .contentMarginsDisabled()
    }
}

#if !WIDGET_RENDER
@main
struct SleepTrackerWidgetBundle: WidgetBundle {
    var body: some Widget {
        SleepTimeWidget()
        SleepAccessoryWidget()
        SleepRecordingLiveActivity()
    }
}
#endif