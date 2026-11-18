import SwiftUI
import WidgetKit

struct SleepTimeEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

/// One entry, refreshed when the app says so and otherwise every 15 minutes.
///
/// The live timer is not a timeline problem: `Text(_, style: .timer)` is redrawn by the
/// system. What the reloads are for is the hand-over between states — start and stop,
/// which the app announces through `WidgetCenter` the moment they happen.
struct SleepTimeProvider: TimelineProvider {
    func placeholder(in context: Context) -> SleepTimeEntry {
        SleepTimeEntry(date: Date(), snapshot: WidgetSnapshot(phase: .idle, lastNightSeconds: 7 * 3600 + 13 * 60))
    }

    func getSnapshot(in context: Context, completion: @escaping (SleepTimeEntry) -> Void) {
        completion(SleepTimeEntry(date: Date(), snapshot: WidgetStore.load() ?? WidgetSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SleepTimeEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetStore.load() ?? WidgetSnapshot()
        // A night that is recording stays correct without reloads (the timer is text),
        // but the *state* has to survive the app being killed: after a stop the app
        // reloads immediately, so a 15-minute floor only ever delays a stale label that
        // no longer matches a running session.
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: now) ?? now.addingTimeInterval(900)
        completion(Timeline(entries: [SleepTimeEntry(date: now, snapshot: snapshot)], policy: .after(next)))
    }
}

struct SleepTimeWidget: Widget {
    /// Stable, and the only handle `WidgetCenter` needs (`WidgetBridge.widgetKind`).
    static let kind = WidgetBridge.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: SleepTimeProvider()) { entry in
            SleepTimeWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetTheme.NightBackground() }
        }
        .configurationDisplayName("Sleep Tight")
        .description("The moon, tonight's length — and a tap to start or stop the night.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct SleepTrackerWidgetBundle: WidgetBundle {
    var body: some Widget {
        SleepTimeWidget()
    }
}
