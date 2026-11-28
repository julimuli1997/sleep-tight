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
///    on-device analysis. The redesigned medium tile draws the score (ring, stat and verdict),
///    so the second publish must reload it too; the small tile still draws only the duration
///    and the date word, but the reload is per family and the small fingerprint includes the
///    score for the same reason the medium one does — one rule is cheaper to keep true than
///    two.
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
        /// Medium draws the score in the ring and the stat; the accessory draws it as its
        /// circular value.
        var lastNightScore: Int?
        /// Medium draws a bounded recording's deadline as `Ends by`.
        var recordingDeadline: Date?
        /// `WidgetCopy` turns an unreadable channel into `Can't sync`. The snapshot is the
        /// same before and after a bridge drop, so the channel state is part of the picture:
        /// without it, a drop or recovery with an otherwise identical snapshot never reloads.
        var channelAvailable: Bool
    }

    static func drawn(_ snapshot: WidgetSnapshot, on surface: WidgetSurface,
                      channelAvailable: Bool = true) -> Drawn {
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
            lastNightScore: snapshot.lastNightScore,
            recordingDeadline: snapshot.recordingDeadline,
            channelAvailable: channelAvailable
        )
    }

    /// `nil` means "nothing has been drawn yet" — the first publish always reloads.
    static func requiresReload(previous: WidgetSnapshot?, next: WidgetSnapshot, on surface: WidgetSurface) -> Bool {
        guard let previous else { return true }
        return drawn(previous, on: surface) != drawn(next, on: surface)
    }

    /// The channel-aware form. `previousDrawn` carries the channel state the last reload
    /// was requested for, so a drop (`true → false`) or a recovery (`false → true`) reloads
    /// even when the snapshot fields are byte-identical.
    static func requiresReload(previousDrawn: Drawn?, next: WidgetSnapshot, on surface: WidgetSurface,
                               channelAvailable: Bool) -> Bool {
        guard let previousDrawn else { return true }
        return previousDrawn != drawn(next, on: surface, channelAvailable: channelAvailable)
    }
}
