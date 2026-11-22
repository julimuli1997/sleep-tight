import Foundation

import Combine
import WidgetKit
import OSLog
import AVFoundation
import UIKit

private let log = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "widget")

/// The app's half of the widget: it publishes what the night is doing and performs the
/// one thing a button press can mean.
///
/// Owns widget publication and routing. The app UI and intents use the same manager;
/// the manager itself does not know about WidgetKit or the shared store.
@MainActor
final class WidgetSync: ObservableObject {
    static let shared = WidgetSync()

    private(set) lazy var manager = SleepSessionManager()
    @Published private(set) var isOpeningAndStarting = false
    @Published private(set) var sleepRoute: UUID?
    private var lastStartFailureAt: Date?
    private var heartbeat: AnyCancellable?
    private var cancellables = Set<AnyCancellable>()
    /// The last snapshot written. A `@Published` storm (level, motion, event count) must
    /// not turn into a file write plus a timeline reload on every metering tick.
    private var lastPublished: WidgetSnapshot?
    /// The last snapshot each family was asked to redraw for. A write and a reload are not the
    /// same event: see `WidgetPublish`.
    private var drawn: [WidgetSurface: WidgetSnapshot] = [:]
    /// One publish per burst. A stop sets `state`, inserts into `savedSessions` and enriches
    /// within a second of each other; three sinks, three hops, and the tile blinked three times.
    private var pendingPublish: Task<Void, Never>?
    private struct ScoreMemo {
        let sessionID: UUID
        let note: NightSelfReport?
        let score: Int?
    }
    private var scoreMemo: ScoreMemo?
    private var observingCommands = false

    private init() {}

    /// Idempotent whether called first by an intent or a scene.
    func attach() {
        guard !observingCommands else { return }
        let manager = self.manager
        log.notice("widget bridge attached on channel \(WidgetStore.activeChannel.rawValue, privacy: .public)")

        manager.$state
            .sink { [weak self] _ in
                Task { @MainActor in self?.publishSoon() }
            }
            .store(in: &cancellables)
        // A finished night changes the number under the moon; a new session changes the
        // timer's origin. Neither is a "state" change, so both are observed separately.
        manager.$savedSessions
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.scoreMemo = nil
                    self?.publishSoon()
                }
            }
            .store(in: &cancellables)
        manager.$currentSession
            .sink { [weak self] _ in
                Task { @MainActor in self?.publishSoon() }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .insightsMorningNoteChanged)
            .sink { [weak self] _ in
                Task { @MainActor in
                    // A morning note can change the score the accessory draws. `publish()` is
                    // gated per family, so this cannot repaint the Home Screen for a number it
                    // does not show — `republish()`, which forgets what was drawn, would.
                    self?.publishSoon()
                }
            }
            .store(in: &cancellables)

        // What the tile is showing right now is what the store says. Seeding this means a cold
        // launch with nothing new does not rewrite the snapshot and redraw the tile for no
        // reason — the write was already there from the process that produced the picture.
        if lastPublished == nil, let stored = WidgetStore.load() {
            lastPublished = stored
            for surface in WidgetSurface.allCases { drawn[surface] = stored }
        }

        observeCommands()
        // A press while the app was not running is still sitting in the container.
        if !drainCommands() { publish() }
    }

    // MARK: - Foreground routing

    func open(_ url: URL) {
        guard url == WidgetBridge.recordingURL || url == WidgetBridge.sleepURL else { return }
        sleepRoute = UUID()
    }

    func didBecomeActive() {
        attach()
        lastStartFailureAt = nil
        manager.refreshMicrophonePermission()
        // Change-gated on purpose: `republish()` here redrew both families on every
        // foreground, including the ones where nothing had happened since the last draw.
        if !drainCommands() { publish() }
    }

    /// A foreground intent calls the recorder directly; it never queues a start for later.
    func openAndStart(armedDeadline: Date?) async {
        guard !isOpeningAndStarting else { return }
        isOpeningAndStarting = true
        sleepRoute = UUID()
        defer { isOpeningAndStarting = false }
        attach()

        // On cold launch the intent can arrive before the scene is ready for audio.
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        while UIApplication.shared.applicationState != .active {
            guard clock.now < deadline else {
                manager.errorMessage = "Couldn't start while Sleep Tight was opening. Try again."
                lastStartFailureAt = Date()
                publish()
                return
            }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }

        if !manager.isRecording {
            if let armedDeadline,
               manager.armedPlan?.start != armedDeadline || Date() > armedDeadline.addingTimeInterval(WidgetBridge.armedGrace) {
                republish()
                return
            }
            if manager.armedPlan != nil { manager.startNow() }
            else { await manager.startSession() }
        }
        if manager.isRecording { lastStartFailureAt = nil }
        else if manager.errorMessage != nil { lastStartFailureAt = Date() }
        publish()
    }

    // MARK: - Publishing

    /// Writes the snapshot if it changed, then asks WidgetKit to redraw.
    ///
    /// The write is unconditional of the reload: a snapshot that says "recording" with
    /// no file behind it is what a stale tile looks like, and the app is the only writer.
    func publish(updateHeartbeat: Bool = false) {
        var snapshot = WidgetSnapshot()
        let previous = lastPublished
        let microphone: WidgetCapability.Microphone
        switch AVAudioApplication.shared.recordPermission {
        case .granted: microphone = .granted
        case .denied: microphone = .denied
        default: microphone = .undetermined
        }
        snapshot.capability = WidgetCapability(microphone: microphone)

        switch manager.state {
        case .recording:
            snapshot.phase = .recording
            snapshot.startedAt = manager.currentSession?.startedAt
            snapshot.sessionID = manager.currentSession?.id
            if updateHeartbeat || previous?.sessionID != snapshot.sessionID || previous?.lastHeartbeatAt == nil {
                snapshot.lastHeartbeatAt = Date()
            } else {
                snapshot.lastHeartbeatAt = previous?.lastHeartbeatAt
            }
            lastStartFailureAt = nil
            if heartbeat == nil {
                heartbeat = Timer.publish(every: 10 * 60, on: .main, in: .common).autoconnect().sink { [weak self] _ in
                    Task { @MainActor in self?.publish(updateHeartbeat: true) }
                }
            }
        case .armed(let plan):
            snapshot.phase = .armed
            snapshot.armedStartsAt = plan.start
        case .idle:
            snapshot.phase = .idle
        }

        if snapshot.phase != .recording { heartbeat = nil }
        snapshot.lastStartFailureAt = lastStartFailureAt

        if let last = recentNight, let ended = last.endedAt {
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
        // A write is not a redraw. Only the family whose picture changed is asked to redraw,
        // so a heartbeat (which draws nothing) and a score (which the Home Screen does not
        // draw) no longer cost a full tile redraw.
        for surface in WidgetSurface.allCases {
            guard WidgetPublish.requiresReload(previous: drawn[surface], next: snapshot, on: surface) else { continue }
            drawn[surface] = snapshot
            WidgetCenter.shared.reloadTimelines(ofKind: surface.kind)
        }
    }

    /// Collects a burst of `@Published` changes into one publish.
    ///
    /// One stop touches three of them within a second — `state` goes idle, the night lands in
    /// `savedSessions`, the on-device analysis enriches it — and each publish is a store write
    /// plus a reload, so the tile was redrawn up to three times for one night. 120 ms swallows
    /// a synchronous burst and is invisible next to the tap that caused it.
    private func publishSoon() {
        pendingPublish?.cancel()
        pendingPublish = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self.publish()
        }
    }

    /// The newest finished night.
    ///
    /// `finishedSession` covers the gap between `stopSession()` stamping `endedAt` and the async
    /// save inserting the *same* night into `savedSessions`. Without it the first idle snapshot
    /// carried the previous night's duration and the tile corrected itself a second later — two
    /// redraws of one stop, with a wrong number in between.
    private var recentNight: SleepSession? {
        if let pending = manager.finishedSession { return pending }
        return manager.savedSessions.first(where: { $0.endedAt != nil })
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
        drawn.removeAll()
        pendingPublish?.cancel()
        scoreMemo = nil
        publish()
    }

    /// Unscoped v1 commands decode, but neither can safely be applied to a later night.
    @discardableResult
    func drainCommands() -> Bool {
        guard let command = WidgetStore.takePendingCommand() else { return false }
        stop(command)
        return true
    }

    func stop(_ command: WidgetCommand) {
        if manager.isRecording && command.matchesRecording(manager.currentSession?.id) {
            log.notice("widget: stopping the night")
            lastStartFailureAt = nil
            manager.stopSession()
        }
        publish()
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
