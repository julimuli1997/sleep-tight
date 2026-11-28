import Foundation

import Combine
import WidgetKit
import OSLog
import AVFoundation
import ActivityKit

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
    @Published private(set) var sleepRoute: UUID?
    private var lastStartFailureAt: Date?
    private var heartbeat: AnyCancellable?
    private var cancellables = Set<AnyCancellable>()
    /// The last snapshot written. A `@Published` storm (level, motion, event count) must
    /// not turn into a file write plus a timeline reload on every metering tick.
    private var lastPublished: WidgetSnapshot?
    /// The last snapshot each family was asked to redraw for. A write and a reload are not the
    /// same event: see `WidgetPublish`.
    private var drawn: [WidgetSurface: WidgetPublish.Drawn] = [:]
    /// One publish per burst. A stop sets `state`, inserts into `savedSessions` and enriches
    /// within a second of each other; three sinks, three hops, and the tile blinked three times.
    private var pendingPublish: Task<Void, Never>?
    /// The score is cached between publishes because computing it can decode a chart
    /// file. The key is everything the number depends on: the night, its morning note,
    /// **and its consistency window** — deleting a night from the middle of that window
    /// changes the score of every night after it, and a memo keyed on the id alone
    /// would leave yesterday's number on the Home Screen.
    private struct ScoreMemo {
        let key: String
        let score: Int?
    }
    private var scoreMemo: ScoreMemo?
    private var observingCommands = false
    private var isStartingFromWidget = false
    private var recordingActivity: Activity<SleepRecordingActivity>?
    private var activityMonitor: Task<Void, Never>?

    /// Timing that used to be spelled inline at each call site.
    private enum Timing {
        /// Matches `WidgetCopy.heartbeatLifetime`'s writer side; one constant each keeps
        /// the write cadence and the stale threshold from drifting apart.
        static let heartbeatInterval = WidgetCopy.heartbeatInterval
        /// One publish per burst. 120 ms swallows a synchronous burst and is invisible
        /// next to the tap that caused it.
        static let publishDebounce: Duration = .milliseconds(120)
    }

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
            let channelAvailable = WidgetStore.activeChannel != .unavailable
            for surface in WidgetSurface.allCases {
                drawn[surface] = WidgetPublish.drawn(stored, on: surface,
                                                     channelAvailable: channelAvailable)
            }
        }

        observeCommands()
        // Never restart audio or reattach a stale activity from a dead process.
        for activity in Activity<SleepRecordingActivity>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        if #available(iOS 18, *) {
            Task { [weak self] in
                for await enabled in ActivityAuthorizationInfo().activityEnablementUpdates {
                    guard let self else { return }
                    if !enabled, let activity = self.recordingActivity {
                        self.activityUnavailable(for: activity.attributes.sessionID)
                    }
                    self.publish()
                }
            }
        }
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

    // MARK: - Headless widget start

    @available(iOS 18, *)
    func startFromWidget(armedDeadline: Date?) async throws {
        guard !isStartingFromWidget else { return }
        isStartingFromWidget = true
        defer { isStartingFromWidget = false }
        attach()
        guard !manager.isRecording else { return }
        guard armedDeadline == manager.armedPlan?.start,
              armedDeadline.map({ Date() <= $0.addingTimeInterval(WidgetBridge.armedGrace) }) ?? true else {
            republish()
            // The tile's armed deadline is no longer the manager's plan. A success here
            // would leave the user with a tap that started nothing.
            throw StartError.staleArmedPlan
        }
        guard WidgetStore.activeChannel != .unavailable else { throw StartError.bridgeUnavailable }
        guard AVAudioApplication.shared.recordPermission == .granted else { republish(); return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { republish(); return }

        let id = UUID()
        // Anchor both limits at the request: ActivityKit's eight-hour window starts
        // here. A clock change must not extend microphone capture.
        let deadline = ContinuousClock.now + .seconds(WidgetBridge.maximumRecordingSeconds)
        let endDate = Date().addingTimeInterval(TimeInterval(WidgetBridge.maximumRecordingSeconds))
        var requested: Activity<SleepRecordingActivity>?
        do {
            let activity = try Activity.request(
                attributes: SleepRecordingActivity(sessionID: id),
                content: ActivityContent(state: .init(startedAt: nil, deadline: endDate), staleDate: endDate),
                pushType: nil
            )
            requested = activity
            guard try await manager.startBoundedSession(
                id: id, armedDeadline: armedDeadline, wallDeadline: endDate, deadline: deadline,
                canCapture: { activity.activityState == .active && ActivityAuthorizationInfo().areActivitiesEnabled }
            ) else { throw StartError.captureUnavailable }
            recordingActivity = activity
            observeActivity(activity)
            publish()
            guard lastPublished?.sessionID == id else { throw StartError.bridgeUnavailable }
            let start = manager.currentSession?.startedAt
            guard activity.activityState == .active, ActivityAuthorizationInfo().areActivitiesEnabled else {
                activityUnavailable(for: id)
                return
            }
            await activity.update(ActivityContent(state: .init(startedAt: start, deadline: endDate), staleDate: endDate))
        } catch {
            if manager.currentSession?.id == id, manager.isRecording { manager.stopSession() }
            lastStartFailureAt = Date()
            publish()
            if let requested { await requested.end(nil, dismissalPolicy: .immediate) }
            log.error("Widget recording start failed: \(error.localizedDescription, privacy: .public)")
            throw StartError.captureUnavailable
        }
    }

    private func observeActivity(_ activity: Activity<SleepRecordingActivity>) {
        let id = activity.attributes.sessionID
        activityMonitor = Task { [weak self] in
            for await state in activity.activityStateUpdates {
                if state == .ended || state == .dismissed {
                    self?.activityUnavailable(for: id)
                    return
                }
            }
        }
    }

    private func activityUnavailable(for id: UUID) {
        guard manager.isRecording, manager.currentSession?.id == id else { return }
        log.notice("Recording activity ended; stopping and saving the night")
        if let deadline = manager.recordingDeadline, Date() < deadline {
            manager.errorMessage = "The Live Activity ended. Sleep Tight stopped recording and saved the night so far."
        }
        manager.stopSession()
        publish()
    }

    private func reconcileActivity() {
        guard let activity = recordingActivity,
              !manager.isRecording || activity.attributes.sessionID != manager.currentSession?.id else { return }
        recordingActivity = nil
        activityMonitor?.cancel()
        activityMonitor = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    private enum StartError: LocalizedError {
        case captureUnavailable, bridgeUnavailable, staleArmedPlan

        var errorDescription: String? {
            switch self {
            case .captureUnavailable: "Couldn't start widget recording. Open Sleep Tight to record in the app."
            case .bridgeUnavailable: "Couldn't sync with the widget. Open Sleep Tight to record in the app."
            case .staleArmedPlan: "This start link is out of date. Open Sleep Tight to start recording."
            }
        }
    }

    // MARK: - Publishing

    /// Writes the snapshot if it changed, then asks WidgetKit to redraw.
    ///
    /// The write is unconditional of the reload: a snapshot that says "recording" with
    /// no file behind it is what a stale tile looks like, and the app is the only writer.
    func publish(updateHeartbeat: Bool = false) {
        reconcileActivity()
        let previous = lastPublished
        var snapshot = WidgetSnapshot()
        applyPhase(to: &snapshot, previous: previous, updateHeartbeat: updateHeartbeat)
        applyRecentNight(to: &snapshot)

        let channelAvailable = WidgetStore.activeChannel != .unavailable
        let channelChanged = WidgetSurface.allCases.contains { surface in
            guard let previousDrawn = drawn[surface] else { return false }
            return previousDrawn.channelAvailable != channelAvailable
        }

        guard snapshot != lastPublished else {
            // The snapshot did not change, but the bridge did. A drop or recovery changes
            // `Can't sync` even though every drawn field is identical, so reload only the
            // families whose channel state moved.
            guard channelChanged else { return }
            for surface in WidgetSurface.allCases {
                guard WidgetPublish.requiresReload(previousDrawn: drawn[surface], next: snapshot,
                                                   on: surface, channelAvailable: channelAvailable) else { continue }
                drawn[surface] = WidgetPublish.drawn(snapshot, on: surface,
                                                     channelAvailable: channelAvailable)
                WidgetCenter.shared.reloadTimelines(ofKind: surface.kind)
            }
            return
        }

        let wrote = WidgetStore.save(snapshot)
        if wrote {
            lastPublished = snapshot
        } else {
            // No channel: the entitlements did not survive signing (Xcode strips what the
            // profile cannot grant) or the device is locked before first unlock. Say it
            // with the channel named, instead of drawing a tile that never updates.
            log.error("widget snapshot not written — channel \(WidgetStore.activeChannel.rawValue, privacy: .public), group \(WidgetBridge.appGroup, privacy: .public)")
        }

        // A heartbeat normally draws nothing, so it does not reload. The exception is a
        // heartbeat that arrives after the stale window has already elapsed: the write
        // moves the store back to "live", and without a reload the tile keeps asking
        // "Still recording?" until WidgetKit's next scheduled refresh.
        let heartbeatClearsStale = wrote && updateHeartbeat
            && previous?.lastHeartbeatAt.map { Date().timeIntervalSince($0) >= WidgetCopy.heartbeatLifetime } == true

        // A write is not a redraw. Only the family whose picture changed is asked to redraw,
        // so a heartbeat (which draws nothing) and a score (which the Home Screen does not
        // draw) no longer cost a full tile redraw. A failed write still reloads when the
        // channel itself flipped: that is the `Can't sync` picture.
        for surface in WidgetSurface.allCases {
            let previousDrawn = drawn[surface]
            let channelChanged = previousDrawn.map { $0.channelAvailable != channelAvailable } == true
            guard wrote || channelChanged else { continue }
            guard heartbeatClearsStale
                || WidgetPublish.requiresReload(previousDrawn: previousDrawn, next: snapshot,
                                                on: surface, channelAvailable: channelAvailable) else { continue }
            drawn[surface] = WidgetPublish.drawn(snapshot, on: surface,
                                                 channelAvailable: channelAvailable)
            WidgetCenter.shared.reloadTimelines(ofKind: surface.kind)
        }
    }

    /// Capability and phase → the snapshot fields that follow directly from the manager.
    private func applyPhase(to snapshot: inout WidgetSnapshot, previous: WidgetSnapshot?, updateHeartbeat: Bool) {
        let microphone: WidgetCapability.Microphone
        switch AVAudioApplication.shared.recordPermission {
        case .granted: microphone = .granted
        case .denied: microphone = .denied
        default: microphone = .undetermined
        }
        if #available(iOS 18, *) {
            snapshot.capability = WidgetCapability(microphone: microphone, startMode: .background,
                                                   liveActivities: ActivityAuthorizationInfo().areActivitiesEnabled)
        } else {
            snapshot.capability = WidgetCapability(microphone: microphone)
        }

        switch manager.state {
        case .recording:
            snapshot.phase = .recording
            snapshot.startedAt = manager.currentSession?.startedAt
            snapshot.sessionID = manager.currentSession?.id
            snapshot.recordingDeadline = manager.recordingDeadline
            if updateHeartbeat || previous?.sessionID != snapshot.sessionID || previous?.lastHeartbeatAt == nil {
                snapshot.lastHeartbeatAt = Date()
            } else {
                snapshot.lastHeartbeatAt = previous?.lastHeartbeatAt
            }
            lastStartFailureAt = nil
            if heartbeat == nil {
                heartbeat = Timer.publish(every: Timing.heartbeatInterval, on: .main, in: .common).autoconnect().sink { [weak self] _ in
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
    }

    /// The frozen last-night fields. The score depends on the night, its morning note and
    /// its consistency window, so it is memoized separately from the snapshot write.
    private func applyRecentNight(to snapshot: inout WidgetSnapshot) {
        guard let last = recentNight, let ended = last.endedAt else {
            scoreMemo = nil
            return
        }
        let fields = WidgetSnapshot.recentNightFields(startedAt: last.startedAt, endedAt: ended)
        snapshot.lastNightSeconds = fields.seconds
        snapshot.lastNightEndedAt = fields.endedAt
        let note = MorningNoteStore.note(for: last.id)
        let history = manager.savedSessions
        let window = InsightsStore.consistencyWindow(for: last, history: history)
        // `InsightsStore.score` measures the consistency term in `TimeZone.current`; a
        // zone change must invalidate the memo or the tile keeps yesterday's number.
        let key = "\(last.id.uuidString)|\(note?.rawValue ?? "-")|\(window.map(\.id.uuidString).joined(separator: ","))|\(TimeZone.current.identifier)"
        if scoreMemo?.key != key {
            scoreMemo = ScoreMemo(key: key, score: InsightsStore.score(for: last, history: history))
        }
        snapshot.lastNightScore = scoreMemo?.score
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
            try? await Task.sleep(for: Timing.publishDebounce)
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

    /// Applies a scoped stop. Returns whether it matched the active session, so a tap
    /// from an older timeline can fail loudly instead of returning success.
    @discardableResult
    func stop(_ command: WidgetCommand) -> Bool {
        let matched = manager.isRecording && command.matchesRecording(manager.currentSession?.id)
        if matched {
            log.notice("widget: stopping the night")
            lastStartFailureAt = nil
            manager.stopSession()
        }
        publish()
        return matched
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
