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

    // MARK: - Foreground routing

    func open(_ url: URL) {
        guard url == WidgetBridge.recordingURL || url == WidgetBridge.sleepURL else { return }
        sleepRoute = UUID()
    }

    func didBecomeActive() {
        attach()
        lastStartFailureAt = nil
        manager.refreshMicrophonePermission()
        if !drainCommands() { republish() }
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
