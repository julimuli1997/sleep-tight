import SwiftUI
import WidgetKit

struct SleepTimeEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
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
        completion(SleepTimeEntry(date: now, snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SleepTimeEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetStore.load() ?? WidgetSnapshot()
        let entries = WidgetCopy.entryDates(for: snapshot, now: now).map {
            SleepTimeEntry(date: $0, snapshot: snapshot)
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(WidgetCopy.refreshInterval))))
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
        .description("See the length of the last night. Tap to start or stop recording.")
        // WidgetKit supplies the Home Screen inset; the view must not add it again.
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

#if !WIDGET_RENDER
@main
struct SleepTrackerWidgetBundle: WidgetBundle {
    var body: some Widget {
        SleepTimeWidget()
        SleepAccessoryWidget()
    }
}
#endif