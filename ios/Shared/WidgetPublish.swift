import Foundation

/// Which Home Screen family is being asked to redraw.
enum WidgetSurface: String, CaseIterable {
    case home
    case accessory

    var kind: String {
        switch self {
        case .home: WidgetBridge.widgetKind
        case .accessory: WidgetBridge.accessoryWidgetKind
        }
    }
}

/// The difference between "the snapshot changed" and "the tile has to be redrawn".
///
/// `WidgetSync` writes the store whenever the snapshot changes, but a reload is not free: the
/// system tears the tile down and draws it again, so a reload whose pixels are identical is a
/// visible flicker for nothing. Two things used to make that happen:
///
/// 1. **the heartbeat.** `lastHeartbeatAt` moves every ten minutes for the whole night (about
///    fifty reloads) and the only thing it changes is *when* the tile will say
///    "Still recording?". That moment is a scheduled timeline entry (`WidgetCopy.entryDates`),
///    not a redraw, so the heartbeat is deliberately not part of what either family draws.
/// 2. **the score.** Finishing a night publishes the duration first and the score after the
///    on-device analysis. The Home Screen tile draws the duration and the date word, never the
///    score, so the second publish has nothing to redraw there — the accessory family, whose
///    circular value *is* the score, does.
///
/// Everything else is in both fingerprints: a phase, a start, an armed deadline, a failure or
/// a capability change has to reach every family.
enum WidgetPublish {
    /// The fields one family actually draws. Two snapshots with equal drawn fields may differ
    /// in the store and still be the same picture.
    struct Drawn: Equatable {
        var phase: WidgetSnapshot.Phase
        var startedAt: Date?
        var armedStartsAt: Date?
        var sessionID: UUID?
        var lastNightSeconds: Int?
        var lastNightEndedAt: Date?
        var lastStartFailureAt: Date?
        var startMode: WidgetCapability.StartMode?
        var microphone: WidgetCapability.Microphone?
        var liveActivities: Bool?
        /// Accessory only: its primary value is the score, the Home Screen's is the duration.
        var lastNightScore: Int?
    }

    static func drawn(_ snapshot: WidgetSnapshot, on surface: WidgetSurface) -> Drawn {
        Drawn(
            phase: snapshot.phase,
            startedAt: snapshot.startedAt,
            armedStartsAt: snapshot.armedStartsAt,
            sessionID: snapshot.sessionID,
            lastNightSeconds: snapshot.lastNightSeconds,
            lastNightEndedAt: snapshot.lastNightEndedAt,
            lastStartFailureAt: snapshot.lastStartFailureAt,
            startMode: snapshot.capability?.startMode,
            microphone: snapshot.capability?.microphone,
            liveActivities: snapshot.capability?.liveActivities,
            lastNightScore: surface == .accessory ? snapshot.lastNightScore : nil
        )
    }

    /// `nil` means "nothing has been drawn yet" — the first publish always reloads.
    static func requiresReload(previous: WidgetSnapshot?, next: WidgetSnapshot, on surface: WidgetSurface) -> Bool {
        guard let previous else { return true }
        return drawn(previous, on: surface) != drawn(next, on: surface)
    }
}
