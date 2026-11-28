#if DEBUG || WIDGET_RENDER
import SwiftUI
import WidgetKit

@MainActor
enum WidgetPreviewCases {
    static let now = Date()
    static let ready = WidgetCapability(microphone: .granted, startMode: .background, liveActivities: true)
    /// The Home Screen previews have to look like a phone that can start a bounded night,
    /// otherwise every still would show the "start in the app" fallback.
    private static var homeReady: WidgetSnapshot {
        var snapshot = WidgetSnapshot.sample(at: now)
        snapshot.capability = ready
        return snapshot
    }
    static let sample = SleepTimeEntry(date: now, snapshot: homeReady)
    static let fresh = SleepTimeEntry(date: now, snapshot: .init(
        lastNightSeconds: sample.snapshot.lastNightSeconds, lastNightEndedAt: now, lastNightScore: 92, capability: ready))
    static let stale = SleepTimeEntry(date: now, snapshot: .init(
        lastNightSeconds: sample.snapshot.lastNightSeconds,
        lastNightEndedAt: Calendar.current.date(byAdding: .day, value: -3, to: now), lastNightScore: 78, capability: ready))
    /// A score without a duration: the medium stat keeps the verdict and the hero refuses
    /// the missing number with `—`.
    static let scoreOnly = SleepTimeEntry(date: now, snapshot: .init(
        lastNightEndedAt: now, lastNightScore: 92, capability: ready))
    /// A phone that can see the microphone but cannot start a bounded night, so the pill
    /// opens the app and the caption says why.
    static let disabledStart = SleepTimeEntry(date: now, snapshot: .init(
        lastNightSeconds: sample.snapshot.lastNightSeconds,
        lastNightEndedAt: now,
        lastNightScore: 92,
        capability: .init(microphone: .granted, startMode: .inApp, liveActivities: false)))
    /// A running night whose heartbeat aged out: one word changes, not the card.
    static let staleRecording = SleepTimeEntry(date: now.addingTimeInterval(WidgetCopy.heartbeatLifetime + 60),
                                               snapshot: .init(
        phase: .recording,
        startedAt: now.addingTimeInterval(-3_600),
        sessionID: UUID(),
        capability: ready,
        lastHeartbeatAt: now))
}

#if !WIDGET_RENDER
#Preview("Home Small", as: .systemSmall) {
    SleepTimeWidget()
} timeline: {
    WidgetPreviewCases.sample
    WidgetPreviewCases.fresh
    WidgetPreviewCases.stale
    WidgetPreviewCases.scoreOnly
    WidgetPreviewCases.disabledStart
    WidgetPreviewCases.staleRecording
}

#Preview("Home Medium", as: .systemMedium) {
    SleepTimeWidget()
} timeline: {
    WidgetPreviewCases.sample
    WidgetPreviewCases.fresh
    WidgetPreviewCases.stale
    WidgetPreviewCases.scoreOnly
    WidgetPreviewCases.disabledStart
    WidgetPreviewCases.staleRecording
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
            .frame(width: 158, height: 158).background(WidgetTheme.NightBackground())
        SleepTimeWidgetView(entry: entry, familyOverride: .systemMedium)
            .frame(width: 338, height: 158).background(WidgetTheme.NightBackground())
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