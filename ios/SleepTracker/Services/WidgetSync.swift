import Foundation

import Combine
import WidgetKit
import OSLog

private let log = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "widget")

/// The app's half of the widget: it publishes what the night is doing and performs the
/// one thing a button press can mean.
///
/// This is deliberately the *only* file in the app that knows a widget exists
/// (`SleepTrackerApp` calls `attach`, `SleepSessionManager` is untouched). Deleting the
/// feature is deleting the extension target plus this file — no state machine, no
/// recording path, no store learns a new concept (docs/widget.md §8).
@MainActor
final class WidgetSync {
    static let shared = WidgetSync()

    private weak var manager: SleepSessionManager?
    private var cancellables = Set<AnyCancellable>()
    /// The last snapshot written. A `@Published` storm (level, motion, event count) must
    /// not turn into a file write plus a timeline reload on every metering tick.
    private var lastPublished: WidgetSnapshot?
    private struct ScoreMemo {
        let sessionID: UUID
        let note: NightSelfReport?
        let score: Int?
    }
    private var scoreMemo: ScoreMemo?
    private var observingCommands = false

    private init() {}

    /// Called once, from the app's root view. Idempotent.
    func attach(_ manager: SleepSessionManager) {
        guard self.manager == nil else { return }
        self.manager = manager
        log.notice("widget bridge attached on channel \(WidgetStore.activeChannel.rawValue, privacy: .public)")

        manager.$state
            .sink { [weak self] _ in
                Task { @MainActor in self?.publish() }
            }
            .store(in: &cancellables)
        // A finished night changes the number under the moon; a new session changes the
        // timer's origin. Neither is a "state" change, so both are observed separately.
        manager.$savedSessions
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.scoreMemo = nil
                    self?.publish()
                }
            }
            .store(in: &cancellables)
        manager.$currentSession
            .sink { [weak self] _ in
                Task { @MainActor in self?.publish() }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .insightsMorningNoteChanged)
            .sink { [weak self] _ in
                Task { @MainActor in self?.republish() }
            }
            .store(in: &cancellables)

        observeCommands()
        // A press while the app was not running is still sitting in the container.
        if !drainCommands() { publish() }
    }

    // MARK: - Publishing

    /// Writes the snapshot if it changed, then asks WidgetKit to redraw.
    ///
    /// The write is unconditional of the reload: a snapshot that says "recording" with
    /// no file behind it is what a stale tile looks like, and the app is the only writer.
    func publish() {
        guard let manager else { return }
        var snapshot = WidgetSnapshot()

        switch manager.state {
        case .recording:
            snapshot.phase = .recording
            snapshot.startedAt = manager.currentSession?.startedAt
        case .armed(let plan):
            snapshot.phase = .armed
            snapshot.armedStartsAt = plan.start
        case .idle:
            snapshot.phase = .idle
        }

        if let last = manager.savedSessions.first(where: { $0.endedAt != nil }), let ended = last.endedAt {
            snapshot.lastNightSeconds = max(0, Int(ended.timeIntervalSince(last.startedAt)))
            snapshot.lastNightEndedAt = ended
            let note = MorningNoteStore.note(for: last.id)
            if scoreMemo?.sessionID != last.id || scoreMemo?.note != note {
                scoreMemo = ScoreMemo(sessionID: last.id, note: note, score: InsightsStore.score(for: last))
            }
            snapshot.lastNightScore = scoreMemo?.score
        } else {
            scoreMemo = nil
        }

        guard snapshot != lastPublished else { return }

        guard WidgetStore.save(snapshot) else {
            // No channel: the entitlements did not survive signing (Xcode strips what the
            // profile cannot grant) or the device is locked before first unlock. Say it
            // with the channel named, instead of drawing a tile that never updates.
            log.error("widget snapshot not written — channel \(WidgetStore.activeChannel.rawValue, privacy: .public), group \(WidgetBridge.appGroup, privacy: .public)")
            return
        }
        lastPublished = snapshot
        for kind in WidgetBridge.kinds {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }

    // MARK: - Commands

    /// Forgets what was last published and publishes again.
    ///
    /// `publish()` is change-gated, so anything that rewrites the store behind its back —
    /// the `-widget.probe` round-trip — leaves `lastPublished` believing a state the store
    /// no longer holds. This is the one honest way back: re-derive from the manager rather
    /// than restoring a captured copy that may already have been stale when it was read.
    func republish() {
        lastPublished = nil
        scoreMemo = nil
        publish()
    }

    /// Performs every pending press, oldest first, then re-publishes so the tile
    /// reflects the new truth immediately rather than at the next timeline.
    @discardableResult
    func drainCommands() -> Bool {
        guard let manager else { return false }
        var drained = false
        while let command = WidgetStore.takePendingCommand() {
            drained = true
            switch command {
            case .start:
                guard !manager.isRecording else { continue }
                if manager.armedPlan != nil {
                    // Armed and asked to start: "Start now" is the path that keeps the
                    // night's identity (armedAt, window) instead of opening a second one.
                    manager.startNow()
                    log.notice("widget: start-now honoured on an armed night")
                } else {
                    log.notice("widget: starting a night")
                    Task { await manager.startSession() }
                }
            case .stop:
                guard manager.isRecording else { continue }
                log.notice("widget: stopping the night")
                manager.stopSession()
            }
        }
        if drained {
            // A no-op press still needs a reload if it came from an older entry.
            republish()
        }
        return drained
    }

    /// A Darwin notification, because the widget cannot call into the app: while a night
    /// records, the app is alive (active audio session) and this wakes it in the same
    /// second the button was pressed.
    private func observeCommands() {
        guard !observingCommands else { return }
        observingCommands = true
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            widgetCommandLanding,
            WidgetBridge.darwinNotification,
            nil,
            .deliverImmediately
        )
    }
}

/// C callback: no captures, so it is the same object the notification centre holds.
/// It hops to the main actor because the manager is `@MainActor`.
private let widgetCommandLanding: CFNotificationCallback = { _, _, _, _, _ in
    Task { @MainActor in
        WidgetSync.shared.drainCommands()
    }
}
