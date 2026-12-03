import Foundation
import SwiftUI
import Combine
import AVFoundation
import OSLog
import UIKit

private let log = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "session")

/// Manages the sleep session lifecycle: recording, event detection, local storage and
/// the on-demand analysis trigger.
@MainActor
final class SleepSessionManager: ObservableObject {
    /// Posted after a successful `sessions.json` write and after a local delete.
    /// SyncManager listens; it never reads the file directly.
    static let sessionsDidChange = Notification.Name("sessions.didChange")

    @Published var currentSession: SleepSession?
    /// Idle, armed or recording — exclusive by construction, so "user armed and
    /// then started manually" is not an edge case but a transition. `isRecording`
    /// is a mirror of this, not a second source of truth.
    @Published private(set) var state: SessionState = .idle
    @Published var detectedEventCount = 0
    @Published var currentLevel: Float = -160
    @Published var noiseFloorDb: Float?
    @Published var activeThreshold: Float = -35
    @Published var calibrationSecondsRemaining = 0
    @Published var motionSampleCount = 0
    @Published var eventLimitReached = false
    @Published var savedSessions: [SleepSession] = []
    /// The night `stopSession()` just finished, published here before the async save lands in
    /// `savedSessions` (clip extraction happens in between). Read-only, and the widget is the
    /// only consumer: it draws one idle snapshot from this instead of two.
    private(set) var finishedSession: SleepSession?
    /// What each row may claim about its analysis, computed once per list change instead
    /// of on every render: `AnalysisStore.presence` decodes the file to tell "analysed"
    /// from "unreadable", and a row must not do that while it draws.
    @Published private(set) var analysisPresence: [UUID: AnalysisStore.Presence] = [:]

    /// The weaker claim when nothing has been computed yet: no sparkle over a question
    /// that has not been asked.
    func presence(for sessionID: UUID) -> AnalysisStore.Presence {
        analysisPresence[sessionID] ?? .notAnalyzed
    }

    /// The single durable answer to "has this night been analysed?" — the predicate the
    /// graph row's sibling and the guarded entry point (`analyzeSession`) decide on.
    /// Memoised through `analysisPresence` because `AnalysisStore.presence` decodes the
    /// file and a row must not do that while it draws; both are built from the same
    /// file, so they cannot drift for long.
    func isAnalyzed(_ sessionID: UUID) -> Bool {
        presence(for: sessionID) == .analyzed
    }

    /// The one-shot rule and the per-night in-flight guard. Its directory is
    /// `AppPaths.analysis`, the same store `analysisPresence` reads.
    let analysisOneShot = AnalysisOneShot()

    private func refreshAnalysisPresence() {
        var next: [UUID: AnalysisStore.Presence] = [:]
        for session in savedSessions {
            next[session.id] = AnalysisStore.presence(for: session.id)
        }
        if next != analysisPresence { analysisPresence = next }
    }

    /// The night an analysis is running for, so any screen can show progress instead
    /// of offering the same button twice. Nil when nothing is running.
    @Published private(set) var analyzingSessionID: UUID?

    /// Which real checkpoint the run has reached, so the graph can say what is
    /// actually happening instead of spinning a percentage. `.sending` from the moment
    /// the run starts; `.reading` once the enriched night is written and the provider
    /// call begins; nil again when the analysis is stored (or the run fails).
    enum AnalysisStage: Equatable {
        case sending
        case reading
    }

    @Published private(set) var analysisStage: AnalysisStage?

    /// The one run slot. `AnalysisOneShot` refuses a second run *for the same night*;
    /// this refuses a second run at all, so `analyzingSessionID`/`analysisStage` can
    /// never be overwritten by another night's run.
    private var analysisRun: UUID?
    /// The unattended run in flight, so turning the switch off cancels it instead of
    /// letting it spend the quota.
    private var autoAnalysisTask: Task<Void, Never>?
    /// Nights waiting for an unattended run. Persisted: a night saved while another
    /// recording was live is not forgotten when the process ends.
    private var pendingAutoSessions: Set<UUID> = LocalSettings.pendingAutoSessions
    /// Nights whose unattended run failed. The graph row says one neutral line; the
    /// provider's own text never reaches it.
    @Published private(set) var automaticAnalysisFailures: Set<UUID> = []
    @Published var errorMessage: String?
    /// Why the alarm is not scheduled, when that is the case. Deliberately separate
    /// from `errorMessage`: a missing alarm does not invalidate the night, the hard
    /// stop still closes the window.
    @Published private(set) var alarmNotice: String?
    /// Published so the Sleep tab can explain why the moon does nothing: a denied
    /// microphone is the one failure that never throws on its own.
    @Published private(set) var microphoneDenied = false
    /// "Last night was armed but never recorded" — said out loud on the next open
    /// instead of showing an empty night as if nothing had been asked for.
    @Published private(set) var missedNightNotice: String?
    /// Set when `sessions.json` exists but could not be read. The nights are still on
    /// disk; the UI says so instead of showing an empty History that looks like loss.
    @Published private(set) var storageError: String?
    /// The arming configuration in force. Changing it goes through `applyPolicy`.
    @Published private(set) var policy: ArmingPolicy = ArmingSettings.load()
    /// Arming is the only thing the UI has to know about the feature; the
    /// scheduler decides what it means.
    var armingEnabled: Bool { policy.isEnabled }

    enum SessionState: Equatable {
        case idle
        /// Armed with a fully resolved plan: window start, window end, alarm.
        case armed(NightPlan)
        case recording
    }

    var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    var armedPlan: NightPlan? {
        if case .armed(let plan) = state { return plan }
        return nil
    }

    /// Window start — what the countdown counts down to.
    var armedUntil: Date? { armedPlan?.start }


    private let detector = AudioEventDetector()
    private let motionTracker = MotionTracker()
    private var cancellables = Set<AnyCancellable>()
    /// Set by the app so analysis can use the server when signed in. Weak: the app
    /// owns the store, and the manager must never keep it alive.
    weak var authStore: AuthStore?
    /// The seam: this is the only scheduling object the manager ever touches.
    private var scheduler: NightScheduler
    private var armingHandle: ArmingHandle?
    /// True once `sessions.json` was read successfully (or did not exist). Until then
    /// this process has no business writing the file — see `saveSessions`.
    private var sessionsLoaded = false
    private var isPreparingCapture = false
    private var captureLimit: Task<Void, Never>?
    private(set) var recordingDeadline: Date?

    private var storageDir: URL {
        AppPaths.ensure(AppPaths.sessions)
    }

    init() {
        let loaded = ArmingSettings.load()
        self.policy = loaded
        self.scheduler = NightSchedulerFactory.make(policy: loaded)
        loadSavedSessions()
        // Clips are kept within a byte/age budget; do this on launch so a device
        // never starts a night with a full disk.
        AudioClipStore.shared.enforceRetention()
        // `isRecording` is no longer forwarded from the detector: `state` is the
        // single source of truth and the detector's flag is an implementation
        // detail of the armed/manual switch.
        detector.$detectedEventCount.receive(on: DispatchQueue.main).assign(to: &$detectedEventCount)
        detector.$currentLevel.receive(on: DispatchQueue.main).assign(to: &$currentLevel)
        // Alarm dismissal is the one signal only AlarmKit can give us: the system
        // says the alarm is gone, and "gone" while recording means "I got up".
        AlarmController.shared.onDismiss = { [weak self] in
            guard let self, self.isRecording else { return }
            log.notice("alarm dismissed — early stop")
            self.stopSession()
        }
        detector.$noiseFloorDb.receive(on: DispatchQueue.main).assign(to: &$noiseFloorDb)
        detector.$activeThreshold.receive(on: DispatchQueue.main).assign(to: &$activeThreshold)
        detector.$calibrationSecondsRemaining.receive(on: DispatchQueue.main).assign(to: &$calibrationSecondsRemaining)
        detector.$eventLimitReached.receive(on: DispatchQueue.main).assign(to: &$eventLimitReached)
        motionTracker.$sampleCount.receive(on: DispatchQueue.main).assign(to: &$motionSampleCount)
        missedNightNotice = Self.consumeMissedNightNotice()
        // The switch can move while an unattended run is in flight, and a pending night
        // must not wait forever for the next save. Both are one-line handlers on purpose:
        // the queue and the cancellation already live in this object.
        NotificationCenter.default.publisher(for: LocalSettings.autoAnalyzeDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if LocalSettings.autoAnalyze {
                        self.drainPendingAutoAnalysis()
                    } else {
                        self.cancelAutomaticAnalysis(clearQueue: true)
                    }
                }
            }
            .store(in: &cancellables)
        // The morning drain: the app coming forward is the one moment a night saved
        // while recording was live can finally be sent.
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.drainPendingAutoAnalysis() }
            }
            .store(in: &cancellables)
        if UserDefaults.standard.bool(forKey: ArmingSettings.autoArmKey), policy.isEnabled {
            // Test/support affordance (launch argument) — see ArmingSettings.
            Task { await armSession() }
        }
    }

    /// A pending deadline in the past means a night was armed and capture never
    /// cleared the marker: the process died, a call took the session, or the phone
    /// rebooted. Say it once, then forget it.
    private static func consumeMissedNightNotice(now: Date = Date()) -> String? {
        guard let deadline = UserDefaults.standard.object(forKey: ArmingSettings.pendingDeadlineKey) as? Date else {
            return nil
        }
        guard deadline < now.addingTimeInterval(-120) else {
            // Still ahead of us: the user may simply have opened the app again.
            return nil
        }
        UserDefaults.standard.removeObject(forKey: ArmingSettings.pendingDeadlineKey)
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return "Last night was armed for \(formatter.string(from: deadline)) but never started recording."
    }

    /// Manual start. With arming off this is the entire feature surface — the app
    /// behaves exactly as it did before auto-start existed.
    func startSession() async {
        guard !isRecording, !isPreparingCapture else { return }
        isPreparingCapture = true
        defer { isPreparingCapture = false }
        refreshMicrophonePermission()
        // No fade here: the user tapped the moon, capture starts now, and a sound would
        // be recorded as the room's noise. See SoundPlayer's header for why this is a
        // rule and not a preference.
        SoundPlayer.shared.stopImmediatelyForRecording()
        do {
            try await detector.startRecording()
            finishCaptureStart(at: Date())
        } catch {
            failStart(error)
        }
    }

    /// Already-authorized immediate capture with a hard deadline. The caller owns
    /// the external authorization; it must still be valid at the instant we start.
    func startBoundedSession(
        id: UUID, armedDeadline: Date?, wallDeadline: Date,
        deadline: ContinuousClock.Instant, canCapture: () -> Bool
    ) async throws -> Bool {
        guard !isRecording, !isPreparingCapture, sessionsLoaded else { return false }
        guard armedDeadline == armedPlan?.start else { return false }
        isPreparingCapture = true
        defer { isPreparingCapture = false }
        do {
            if armedPlan == nil { try await detector.activateAuthorizedRecording() }
            try Task.checkCancellation()
            guard canCapture(), AVAudioApplication.shared.recordPermission == .granted else {
                if armedPlan == nil { detector.abortArmed() }
                return false
            }
            if let handle = armingHandle { scheduler.cancel(handle) }
            try detector.beginCapture(until: deadline) { [weak self] in
                guard let self, self.isRecording, self.currentSession?.id == id else { return }
                self.stopSession()
            }
        } catch {
            // If an already-armed user tapped Start, do not leave a failed placeholder
            // or a scheduled callback that could start the mic later.
            if armedPlan != nil { disarm() } else { detector.abortArmed() }
            failStart(error)
            throw error
        }

        recordingDeadline = wallDeadline
        finishCaptureStart(at: Date(), id: id)
        captureLimit = Task { [weak self] in
            do { try await ContinuousClock().sleep(until: deadline, tolerance: .zero) }
            catch { return }
            guard let self, self.currentSession?.id == id else { return }
            log.notice("bounded recording reached its limit; saving the night")
            self.stopSession()
        }
        return true
    }

    /// Arm tonight: hold the session, wake shortly before the deadline to measure
    /// the room, capture at the deadline.
    ///
    /// With a manual scheduler (feature disabled or killed) `arm` starts capture
    /// immediately, so this call degenerates into `startSession` — the toggle being
    /// on is the only thing that makes it anything else.
    func armSession() async {
        guard !isRecording, !isPreparingCapture else { return }
        refreshMicrophonePermission()
        missedNightNotice = nil
        guard let plan = policy.plan(after: Date(), alarmLead: ArmingSettings.alarmLeadOverride) else {
            // No window resolved (mode off, or an invalid window): behave like a tap.
            await startSession()
            return
        }
        isPreparingCapture = true
        defer { isPreparingCapture = false }
        do {
            try await detector.prepareRecording()
            let handle = scheduler.arm(
                plan,
                wake: { [weak self] in self?.wakeForMeasurement() },
                start: { [weak self] in self?.captureAtDeadline() },
                hardStop: { [weak self] in self?.hardStopWindow() }
            )
            guard let handle else {
                // The manual scheduler has no deadline: capture has to start here.
                // Without this an armed-but-manual combination would hold the audio
                // session open forever and never record anything.
                if !detector.isRecording {
                    try detector.beginCapture(captureOpensAt: nil)
                }
                finishCaptureStart(at: Date())
                return
            }
            armingHandle = handle
            // The alarm is the *expected* stop; the window end stays the guarantee.
            // A refused alarm must not block the night, so the result is only
            // recorded, never thrown.
            if let alarmDate = plan.alarm {
                let sessionID = UUID()
                Task { [weak self] in
                    let scheduled = await AlarmController.shared.schedule(at: alarmDate, sessionID: sessionID)
                    if !scheduled {
                        self?.alarmNotice = AlarmController.shared.lastError ?? "The alarm could not be scheduled"
                    }
                }
            }
            state = .armed(plan)
            UserDefaults.standard.set(plan.start, forKey: ArmingSettings.pendingDeadlineKey)
            Task { await ArmSafetyNet.shared.requestAuthorizationIfNeeded() }
            ArmSafetyNet.shared.schedule(
                deadline: plan.start,
                fireAt: plan.start.addingTimeInterval(policy.safetyNetDelay),
                startLabel: plan.window.startLabel
            )
            errorMessage = nil
            log.notice("armed \(plan.start, privacy: .public) – \(plan.end, privacy: .public)")
        } catch {
            failStart(error)
        }
    }

    /// Escape hatch while armed: start now and drop the timer.
    func startNow() {
        guard armedUntil != nil else { return }
        if let handle = armingHandle { scheduler.cancel(handle) }
        armingHandle = nil
        do {
            if detector.isRecording {
                // Already measuring the room: just open the gate.
                detector.openCapture()
            } else {
                try detector.beginCapture(captureOpensAt: nil)
            }
            finishCaptureStart(at: Date())
        } catch {
            failStart(error)
        }
    }

    /// "Not tonight." Always legal, always returns to idle.
    func disarm() {
        if let handle = armingHandle { scheduler.cancel(handle) }
        armingHandle = nil
        // A pending alarm must not ring into a disarmed night.
        AlarmController.shared.cancel()
        if armedUntil != nil {
            detector.abortArmed()
        }
        state = .idle
        ArmSafetyNet.shared.cancel()
        UserDefaults.standard.removeObject(forKey: ArmingSettings.pendingDeadlineKey)
        log.notice("disarmed")
    }

    /// Applies a new policy from the settings UI. Turning arming off while a night
    /// is armed disarms it: the feature must not leave a timer behind.
    func applyPolicy(_ new: ArmingPolicy) {
        let normalised = new.clamped()
        policy = normalised
        ArmingSettings.save(normalised)
        if !normalised.isEnabled, armedUntil != nil {
            disarm()
        }
        scheduler = NightSchedulerFactory.make(policy: normalised)
        log.notice("policy mode=\(normalised.mode.rawValue, privacy: .public) window \(normalised.weekdayWindow.startLabel, privacy: .public)–\(normalised.weekdayWindow.endLabel, privacy: .public)")
    }

    /// Deletes the audio of every night except `keeping` and clears the now-dangling
    /// clip URLs. Transcripts, metrics and motion stay on the sessions, so History
    /// keeps its content and loses only the playback.
    private func discardAudio(ofEarlierNights keeping: UUID?) {
        var removed = 0
        for index in savedSessions.indices {
            if let keeping, savedSessions[index].id == keeping { continue }
            for eventIndex in savedSessions[index].events.indices {
                guard let url = savedSessions[index].events[eventIndex].clipURL else { continue }
                if AudioClipStore.shared.delete(url) { removed += 1 }
                savedSessions[index].events[eventIndex].clipURL = nil
            }
        }
        guard removed > 0 else { return }
        log.notice("discarded \(removed, privacy: .public) clips from earlier nights")
        saveSessions()
    }

    /// The scheduler's wake callback: recorder starts, events stay muted until the
    /// deadline (`captureOpensAt`), which is exactly the calibration window.
    private func wakeForMeasurement() {
        guard let plan = armedPlan else { return }
        // A sleep sound still playing would be measured as the room's noise floor and
        // then detected as one endless event. The calibration minute is the last window
        // in which a fade is inaudible, so it starts here and ends before capture.
        SoundPlayer.shared.stopForRecording(fadeOut: 45)
        do {
            try detector.beginCapture(captureOpensAt: plan.start)
        } catch {
            failStart(error)
        }
    }

    private func captureAtDeadline() {
        guard let plan = armedPlan else { return }
        finishCaptureStart(at: plan.start)
    }

    /// The window's end: a hard stop, whether or not capture ever started. This is
    /// the guarantee the alarm cannot give — a dismissed alarm, a snooze loop or a
    /// missed alarm all end here.
    private func hardStopWindow() {
        if isRecording {
            log.notice("window closed — stopping the night")
            stopSession()
        } else {
            disarm()
        }
    }

    private func finishCaptureStart(at start: Date, id: UUID = UUID()) {
        // Belt and braces: if the wake was late (or the plan was missed), the fade above
        // never finished — nothing may be playing when evidence starts.
        SoundPlayer.shared.stopImmediatelyForRecording()
        // Audio lives exactly one night. The moment the next recording opens the
        // microphone, every earlier clip goes and only its transcript and metrics
        // stay — which is why the transcript is written right after a stop, not when
        // someone opens History days later.
        discardAudio(ofEarlierNights: currentSession?.id)
        motionTracker.startTracking()
        // The session's startedAt is the honest capture start, not the arm time.
        currentSession = SleepSession(id: id, startedAt: start)
        finishedSession = nil
        state = .recording
        armingHandle = nil
        errorMessage = nil
        ArmSafetyNet.shared.cancel()
        UserDefaults.standard.removeObject(forKey: ArmingSettings.pendingDeadlineKey)
    }

    private func failStart(_ error: Error) {
        // The Sleep tab shows this; before it was written into a property no view
        // read, so a refused start looked exactly like a dead button.
        errorMessage = error.localizedDescription
        log.error("start failed: \(error.localizedDescription, privacy: .public)")
        state = .idle
        armingHandle = nil
        ArmSafetyNet.shared.cancel()
        UserDefaults.standard.removeObject(forKey: ArmingSettings.pendingDeadlineKey)
        refreshMicrophonePermission()
    }

    /// On-demand analysis: one successful run per night.
    ///
    /// The rule lives in `AnalysisOneShot`. An analysed night comes back with its stored
    /// result before a key is read, a payload is built or a provider is called; a second
    /// trigger for the same night while its first run is in flight is refused instead of
    /// spending the quota twice; a different night is not blocked by that guard. A failed
    /// run stores nothing, so the retry that follows it still runs.
    ///
    /// - Parameters:
    ///   - transcriber: `nil` skips transcription and keeps metrics only. Used by the
    ///     unattended run, where a permission prompt would block a run nobody is there
    ///     to tap.
    ///   - automatic: `true` for the morning run. It sends aggregates only, refuses a
    ///     provider it cannot prove was configured, and re-checks the switch right
    ///     before the request.
    @discardableResult
    func analyzeSession(
        _ session: SleepSession,
        transcriber: Transcriber? = SpeechTranscriber.shared,
        automatic: Bool = false
    ) async throws -> SessionAnalysis {
        let outcome = try await analysisOneShot.runOnce(sessionID: session.id) {
            try await self.runAnalysis(session, transcriber: transcriber, automatic: automatic)
        }
        switch outcome {
        case .ran(let analysis):
            return analysis
        case .alreadyStored(let stored):
            // The file is the truth and the memo may not have caught up (an analysis
            // written by an earlier launch of this process). Heal it so the row's
            // predicate agrees with the answer the caller just got.
            if analysisPresence[session.id] != .analyzed {
                analysisPresence[session.id] = .analyzed
            }
            log.notice("analysis skipped for \(session.id.uuidString.prefix(8), privacy: .public): already stored")
            return stored
        }
    }

    /// Writes one event's transcript into the stored night and persists it.
    ///
    /// The manual Transcribe action and the event row, the next analysis payload and a
    /// later relaunch all read this one field. An empty transcript is stored as `nil`:
    /// "no speech" is not the same as an empty quote. A failed write restores the old
    /// value, so the screen never shows text the file does not have.
    @discardableResult
    func setTranscript(_ transcript: String?, for eventID: UUID, in sessionID: UUID) -> Bool {
        let cleaned = transcript?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (cleaned?.isEmpty ?? true) ? nil : cleaned

        if let sessionIndex = savedSessions.firstIndex(where: { $0.id == sessionID }),
           let eventIndex = savedSessions[sessionIndex].events.firstIndex(where: { $0.id == eventID }) {
            guard savedSessions[sessionIndex].events[eventIndex].transcript != value else { return true }

            let previous = savedSessions[sessionIndex].events[eventIndex].transcript
            let previousChanged = savedSessions[sessionIndex].transcriptChangedAt
            savedSessions[sessionIndex].events[eventIndex].transcript = value
            // The analysis describes the night as it was read. A transcript written now
            // makes that description out of date, so the graph row offers "Analyze again".
            savedSessions[sessionIndex].transcriptChangedAt = Date()
            guard saveSessions() else {
                savedSessions[sessionIndex].events[eventIndex].transcript = previous
                savedSessions[sessionIndex].transcriptChangedAt = previousChanged
                return false
            }
            return true
        }

        // A still-running night: the transcript joins the in-memory copy and is written
        // with the night when it stops.
        guard var live = currentSession, live.id == sessionID,
              let eventIndex = live.events.firstIndex(where: { $0.id == eventID })
        else { return false }
        live.events[eventIndex].transcript = value
        live.transcriptChangedAt = Date()
        currentSession = live
        return true
    }

    /// Replaces a stored analysis that is older than the night's latest evidence.
    ///
    /// This is the graph row's "Analyze again" and the only path that deletes a stored
    /// result; `runOnce` would otherwise answer from the file and send nothing. The
    /// delete and the write share `AnalysisOneShot`'s in-flight guard, so a rapid second
    /// tap cannot remove the file the first run is about to write.
    @discardableResult
    func reanalyzeSession(
        _ session: SleepSession,
        transcriber: Transcriber? = SpeechTranscriber.shared
    ) async throws -> SessionAnalysis {
        // Checked before the file is removed: losing a stored analysis to a run that
        // cannot start would be worse than refusing the tap.
        guard analysisRun == nil else {
            throw AnalysisError.provider("An analysis is already running.")
        }
        return try await analysisOneShot.runForced(
            sessionID: session.id,
            replace: { [weak self] in
                AnalysisStore.delete(for: session.id)
                self?.analysisPresence[session.id] = .notAnalyzed
                self?.automaticAnalysisFailures.remove(session.id)
            },
            inference: { [weak self] in
                guard let self else { throw AnalysisError.provider("The analysis was cancelled.") }
                return try await self.runAnalysis(session, transcriber: transcriber, automatic: false)
            }
        )
    }

    /// The actual run — only reached through `analyzeSession`/`reanalyzeSession`, i.e. only
    /// for a night that passed the one-shot (or forced) rule.
    private func runAnalysis(
        _ session: SleepSession,
        transcriber: Transcriber?,
        automatic: Bool
    ) async throws -> SessionAnalysis {
        let useBackend = authStore?.isAuthenticated == true && authStore?.isOffline == false
        let config: LLMConfig?
        if useBackend {
            // The server owns its provider key. No local key is required.
            config = nil
        } else if automatic {
            // An unattended local run may only use a configuration the user actually
            // stored. `config()` would fall back to a baked endpoint; this does not.
            guard let stored = LocalSettings.storedConfig(), stored.hasKey else {
                throw AnalysisError.provider("Automatic analysis needs a saved provider and key.")
            }
            config = stored
        } else {
            let local = LocalSettings.config()
            guard local.hasKey else {
                throw ProviderClient.ProviderError.missingKey
            }
            config = local
        }
        let policy = LocalSettings.policy()
        // A tapped run keeps the user's toggles. The unattended run sends aggregates
        // only, whatever those toggles say.
        let scope: PayloadBuilder.Scope = automatic ? .aggregateOnly : .manual(policy)
        // One run at a time, and it names one night from start to finish. Without this
        // slot a second night could overwrite `analyzingSessionID` and the row would show
        // another night's stage.
        guard analysisRun == nil else {
            throw AnalysisError.provider("An analysis is already running.")
        }
        analysisRun = session.id
        analyzingSessionID = session.id
        analysisStage = .sending
        defer {
            if analysisRun == session.id {
                analysisRun = nil
                analyzingSessionID = nil
                analysisStage = nil
            }
        }

        let enriched = await AnalysisEngine.enrich(
            session: session,
            policy: scope.policy,
            transcriber: transcriber
        )
        if let index = savedSessions.firstIndex(where: { $0.id == enriched.id }) {
            // Never replace the row with the pre-enrichment snapshot: the run only fills
            // what was missing, so a transcript the user paid for (or metrics written
            // since the snapshot) would be erased by it.
            savedSessions[index] = savedSessions[index].merged(with: enriched)
            saveSessions()
        }
        // The enriched night is on disk: the payload is complete, so everything after
        // this point is the provider reading it.
        analysisStage = .reading

        if automatic {
            // Last gate before the request: the switch may have moved, or the task may
            // have been cancelled while enriching. A local run also requires consent for
            // its configured provider/key; the server run does not.
            guard LocalSettings.autoAnalyze,
                  useBackend || LocalSettings.autoAnalyzeIsConfirmed,
                  !Task.isCancelled
            else {
                throw AnalysisError.provider("Automatic analysis was turned off before it was sent.")
            }
        }

        let analysis: SessionAnalysis
        let prepared: PayloadBuilder.Prepared
        let fingerprintModel: String
        if useBackend {
            guard let authStore else {
                throw AnalysisError.provider("Sign in again to analyze on the server.")
            }
            // The server only analyzes sessions it has stored. Upload this night
            // first; if it still has no sync state afterwards, it was not stored
            // (conflict, network failure, pending delete), so do not ask the server
            // and do not fall back to a local key.
            await SyncManager.shared.syncNow(auth: authStore, sessionManager: self)
            guard SyncStateStore.shared.state(for: session.id) != nil else {
                throw AnalysisError.provider("Sync this night before analyzing it on the server.")
            }
            prepared = PayloadBuilder.build(session: enriched, scope: scope)
            guard !prepared.json.isEmpty else { throw AnalysisError.noEvidence }
            do {
                let result = try await AnalysisAPI().analyze(
                    sessionID: enriched.id,
                    payload: prepared.json,
                    auth: authStore
                )
                analysis = result.sessionAnalysis(eventIDMap: prepared.eventIDMap)
                fingerprintModel = result.model
            } catch {
                // Never silently spend a local key when the user chose the backend.
                throw AnalysisError.provider(error.localizedDescription)
            }
        } else {
            guard let config else {
                throw AnalysisError.provider("No local provider is configured.")
            }
            let run = try await AnalysisEngine.run(
                session: enriched,
                scope: scope,
                config: config,
                key: LocalSettings.apiKey()
            )
            analysis = run.analysis
            prepared = run.prepared
            fingerprintModel = config.model
        }
        // A cancelled run must not store what it happened to receive: the user left the
        // screen, or the night was deleted, and a late reply is not a result.
        if Task.isCancelled {
            throw AnalysisError.provider("The analysis was cancelled.")
        }
        let payloadJSON = (try? JSONSerialization.data(
            withJSONObject: prepared.json,
            options: [.prettyPrinted, .sortedKeys]
        )).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        // The swipe-to-delete can land while the provider call is in flight, and this
        // write used to be unconditional: it recreated the analysis file — payload
        // snapshot and all — for a night that was already gone, undoing the purge.
        guard savedSessions.contains(where: { $0.id == enriched.id }) else {
            log.notice("analysis discarded: night \(enriched.id.uuidString.prefix(8), privacy: .public) was deleted mid-call")
            throw AnalysisError.provider("That night was deleted, so its analysis was discarded.")
        }
        // A stored analysis is the only kind there is. The result was thrown away before:
        // a full disk left the user looking at an answer that would be gone at relaunch,
        // with nothing said. Failing here is the honest half of the same promise the
        // purge above keeps.
        guard AnalysisStore.save(
            StoredAnalysis(
                analysis: analysis,
                payloadJSON: payloadJSON,
                promptFingerprint: AnalysisStore.fingerprint(payloadJSON: payloadJSON, model: fingerprintModel)
            ),
            for: enriched.id
        ) else {
            log.error("analysis for \(enriched.id.uuidString.prefix(8), privacy: .public) could not be stored")
            throw AnalysisError.provider("The analysis could not be saved on this device. Check free space and try again.")
        }
        // The cache is the row's only source for "analysed"; a stale `notAnalyzed` here
        // would show the sparkle-less row next to a file that exists.
        analysisPresence[enriched.id] = .analyzed
        if let index = savedSessions.firstIndex(where: { $0.id == enriched.id }) {
            savedSessions[index].analyzedAt = analysis.createdAt
            saveSessions()
        }
        automaticAnalysisFailures.remove(enriched.id)
        log.notice("analysed session \(enriched.id.uuidString.prefix(8), privacy: .public)")
        return analysis
    }

    /// The stored analysis for a night, if any.
    func storedAnalysis(for session: SleepSession) -> StoredAnalysis? {
        AnalysisStore.load(for: session.id)
    }

    /// Queues automatic analysis for a night that was just saved, and starts the queue
    /// when the device is free. Off by default; a night is marked pending rather than
    /// dropped, so a save that lands while another recording is live is not forgotten.
    private func enqueueAutoAnalysis(_ session: SleepSession) {
        guard LocalSettings.autoAnalyze else { return }
        pendingAutoSessions.insert(session.id)
        persistPendingAutoSessions()
        drainPendingAutoAnalysis()
    }

    /// Starts the oldest pending night when nothing blocks it.
    ///
    /// Every condition that makes a run unsafe keeps the night pending: a live
    /// recording and another run in flight both return without touching the marker, and
    /// the next app-active notification (or the next stop) drains it. A night that can
    /// never run — the switch is off, or no stored provider exists — is dropped instead,
    /// because holding it would fire a stale night later.
    func drainPendingAutoAnalysis() {
        guard LocalSettings.autoAnalyze else {
            pendingAutoSessions.removeAll()
            persistPendingAutoSessions()
            return
        }
        guard LocalSettings.autoAnalyzeIsConfirmed,
              let config = LocalSettings.storedConfig(),
              config.hasKey
        else {
            pendingAutoSessions.removeAll()
            persistPendingAutoSessions()
            return
        }
        guard !isRecording, analysisRun == nil, autoAnalysisTask == nil else { return }
        let queued = savedSessions
            .filter { pendingAutoSessions.contains($0.id) && $0.endedAt != nil }
            .sorted { $0.startedAt < $1.startedAt }
        guard let session = queued.first else {
            // Anything left is a night that is no longer on this device.
            let live = Set(savedSessions.map(\.id))
            let stale = pendingAutoSessions.subtracting(live)
            if !stale.isEmpty {
                pendingAutoSessions.subtract(stale)
                persistPendingAutoSessions()
            }
            return
        }
        if presence(for: session.id) == .analyzed {
            pendingAutoSessions.remove(session.id)
            persistPendingAutoSessions()
            drainPendingAutoAnalysis()
            return
        }
        log.notice("automatic analysis starting for \(session.id.uuidString.prefix(8), privacy: .public)")
        automaticAnalysisFailures.remove(session.id)
        // `transcriber: nil` is not an optimisation: an unattended run must not raise a
        // speech permission prompt. The aggregate scope sends no transcript anyway.
        autoAnalysisTask = Task { [weak self] in
            guard let self else { return }
            var failed = false
            do {
                _ = try await self.analyzeSession(
                    session,
                    transcriber: nil,
                    automatic: true
                )
            } catch {
                // A cancellation is the user turning the switch off, not a failure.
                failed = !Task.isCancelled
                log.notice("automatic analysis did not finish for \(session.id.uuidString.prefix(8), privacy: .public)")
            }
            self.pendingAutoSessions.remove(session.id)
            self.persistPendingAutoSessions()
            if failed {
                // One neutral line on the graph row; the provider's text is never shown.
                self.automaticAnalysisFailures.insert(session.id)
            }
            self.autoAnalysisTask = nil
            self.drainPendingAutoAnalysis()
        }
    }

    /// The switch went off. An in-flight unattended run is cancelled; a tap-started run
    /// is the user's own and keeps going.
    private func cancelAutomaticAnalysis(clearQueue: Bool) {
        autoAnalysisTask?.cancel()
        autoAnalysisTask = nil
        if clearQueue {
            pendingAutoSessions.removeAll()
            persistPendingAutoSessions()
        }
    }

    private func persistPendingAutoSessions() {
        LocalSettings.pendingAutoSessions = pendingAutoSessions
    }

    /// The graph row clears a stale failure when the user retries by hand.
    func clearAutomaticAnalysisFailure(_ sessionID: UUID) {
        automaticAnalysisFailures.remove(sessionID)
    }

    /// The one permission state the UI has to know before a tap: `denied` means
    /// only Settings can help, `undetermined` means the tap will prompt.
    func refreshMicrophonePermission() {
        microphoneDenied = AVAudioApplication.shared.recordPermission == .denied
    }

    /// Stops the night. Idempotent: a second call does nothing.
    ///
    /// It has to be, because two callers exist (the moon and the alarm dismissal) and
    /// the work is asynchronous. The guard is on `state`, not on a flag, so there is
    /// still exactly one source of truth. Before it, a second call re-inserted the same
    /// night at index 0 — a duplicate with no events, because the continuous file was
    /// already gone and every clip export failed.
    func stopSession() {
        guard isRecording, var session = currentSession else { return }
        // Once audio stops, iOS can suspend us before the existing save path completes.
        var persistenceTask = UIBackgroundTaskIdentifier.invalid
        func finishPersistenceTask() {
            guard persistenceTask != .invalid else { return }
            UIApplication.shared.endBackgroundTask(persistenceTask)
            persistenceTask = .invalid
        }
        persistenceTask = UIApplication.shared.beginBackgroundTask(withName: "Save sleep session") {
            finishPersistenceTask()
        }
        // Stop always disarms: states are exclusive, so a leftover timer after a
        // manual stop cannot start a second capture at 01:00.
        if let handle = armingHandle { scheduler.cancel(handle) }
        armingHandle = nil
        AlarmController.shared.cancel()
        state = .idle
        ArmSafetyNet.shared.cancel()
        UserDefaults.standard.removeObject(forKey: ArmingSettings.pendingDeadlineKey)

        let (continuousURL, events, captureStart) = detector.stopRecording()
        let motionSamples = motionTracker.stopTracking()
        captureLimit?.cancel()
        captureLimit = nil
        let limit = recordingDeadline
        recordingDeadline = nil
        session.endedAt = limit.map { max(session.startedAt, min(Date(), $0)) } ?? Date()
        session.status = "recorded"
        session.motionSamples = motionSamples.map { s in
            MotionSampleData(timestamp: s.timestamp, accX: s.accX, accY: s.accY, accZ: s.accZ)
        }
        // The night is finished *now*, but it lands in `savedSessions` only after the clips are
        // extracted. The widget has to say "idle" immediately — so it must be able to read the
        // duration from here in the meantime, or it draws idle with the *previous* night's
        // number and corrects itself a second later (two redraws of one stop).
        finishedSession = session
        let stoppedID = session.id
        if limit != nil {
            AudioSessionController.shared.deactivate()
            // Keep a durable night even if the OS suspends during clip export.
            savedSessions.insert(session, at: 0)
            saveSessions()
        }
        Task {
            if let continuousURL, !events.isEmpty, let captureStart {
                // Extract into tmp, then adopt into managed storage (Application
                // Support, excluded from backup). tmp is purgeable and clipURL is
                // persisted, so a clip that stays there becomes a dangling URL.
                let extracted = await detector.extractClips(
                    from: continuousURL,
                    events: events,
                    sessionStart: captureStart,
                    outputDir: FileManager.default.temporaryDirectory
                )
                session.events = adopt(extracted)
            }
            session.status = "recorded"
            // Insert, never re-insert: a night that is already stored keeps its place.
            if let index = savedSessions.firstIndex(where: { $0.id == stoppedID }) {
                savedSessions[index] = session
            } else if limit == nil {
                savedSessions.insert(session, at: 0)
            }
            saveSessions()
            // Stored: from here the night is read from `savedSessions` like every other one.
            if finishedSession?.id == stoppedID { finishedSession = nil }
            // Only adopt the stopped copy when this is still the night on screen. A new
            // recording can start while the clips are being extracted (tap stop, tap the
            // moon), and assigning unconditionally put the *finished* night back into
            // `currentSession` — the next stop then wrote `endedAt` onto the wrong one.
            if currentSession?.id == stoppedID { currentSession = session }
            if let url = continuousURL { try? FileManager.default.removeItem(at: url) }

            // Local enrichment now, while the audio still exists: acoustic metrics and
            // the on-device transcript are the only parts of the night that outlive the
            // next recording start. No network here.
            let enriched = await AnalysisEngine.enrich(
                session: session,
                policy: .default,
                transcriber: SpeechTranscriber.shared
            )
            if let index = savedSessions.firstIndex(where: { $0.id == enriched.id }) {
                savedSessions[index] = enriched
            }
            if currentSession?.id == stoppedID { currentSession = enriched }
            let saved = saveSessions()
            // Only a night that is actually on disk may be queued: a failed save leaves
            // nothing durable to attach a result to, and the marker would outlive it.
            if saved {
                enqueueAutoAnalysis(enriched)
            }
            // The background task stays alive until the request is enqueued: iOS may
            // suspend the process the moment audio stops, and a queue entry written
            // after suspension is a queue entry that never happened.
            finishPersistenceTask()
        }
    }

    /// Moves every extracted clip into managed storage, and clears the ones that could
    /// not be moved.
    ///
    /// The clear is the point. `clipURL` is persisted, and the extracted file lives in
    /// `tmp`, which iOS purges whenever it likes — so a clip that stayed on its tmp path
    /// became a dangling URL in `sessions.json` after the next cleanup, and the player
    /// showed a crossed-out waveform with no explanation. `try?` swallowed the adopt
    /// error and left exactly that. "No clip" is a state the UI already handles; a URL to
    /// a file that cannot exist is not.
    private func adopt(_ events: [AudioEvent]) -> [AudioEvent] {
        events.map { event in
            var copy = event
            guard let source = event.clipURL else { return copy }
            if let managed = try? AudioClipStore.shared.adopt(source, for: event) {
                copy.clipURL = managed
            } else {
                copy.clipURL = nil
                log.error("clip for event \(event.id.uuidString.prefix(8), privacy: .public) could not be adopted — dropped the URL instead of persisting a tmp path")
            }
            return copy
        }
    }

    private func loadSavedSessions() {
        // `storageDir` creates `Documents/SleepSessions/` when it is missing, so the
        // hardening below has something to apply to on a fresh install.
        let directory = storageDir
        // Before anything is read. `sessions.json` holds third-party transcripts now, and
        // an install that upgraded from a build without a protection class or a backup
        // exclusion must get both on the file that is already there — not only on the
        // next save.
        AppPaths.hardenSessions(in: directory)
        let fileURL = directory.appendingPathComponent("sessions.json")
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            // A fresh install: nothing to load, and writing an empty list is correct.
            sessionsLoaded = true
            return
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            log.error("sessions.json exists but could not be read — refusing to write over it")
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            savedSessions = try decoder.decode([SleepSession].self, from: data)
            sessionsLoaded = true
            refreshAnalysisPresence()
        } catch {
            // Never silently start with an empty list: the next save would replace the
            // file with "[]" and every night would be gone. This is the difference
            // between a decode bug and data loss.
            log.error("sessions.json could not be decoded: \(error.localizedDescription, privacy: .public)")
            storageError = "This device has saved nights, but they could not be read. Nothing was overwritten."
        }
    }

    /// Adds server sessions that are not on this phone. Existing rows are never
    /// overwritten: the server is additive here, and conflicts stay in the upload path.
    @discardableResult
    func mergeRemoteSessions(_ sessions: [SleepSession]) -> Int {
        guard sessionsLoaded else { return 0 }
        let existing = Set(savedSessions.map(\.id))
        let additions = sessions.filter { !existing.contains($0.id) }
        guard !additions.isEmpty else { return 0 }

        let previous = savedSessions
        savedSessions.append(contentsOf: additions)
        savedSessions.sort { $0.startedAt > $1.startedAt }
        guard saveSessions() else {
            savedSessions = previous
            return 0
        }
        return additions.count
    }

    /// Writes the whole list, atomically, and reports failure.
    ///
    /// The report is the point. `try?` used to swallow both the encode and the write,
    /// so a full disk dropped a night at the next launch while the UI had already said
    /// "saved" — the same silent loss the decode path refuses to allow one method
    /// above. `storageError` is published, so the UI says it out loud.
    @discardableResult
    private func saveSessions(notify: Bool = true) -> Bool {
        // A process that never managed to read the file must not write over it. The
        // only writer that may legitimately store an empty list is one that loaded the
        // file (and then deleted its last night).
        guard sessionsLoaded else {
            log.error("refusing to save sessions: the file was never read successfully")
            return false
        }
        let fileURL = storageDir.appendingPathComponent("sessions.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(savedSessions)
            // Atomic: a crash mid-write would otherwise leave truncated JSON, and
            // the next launch would silently drop every saved session.
            //
            // `completeUntilFirstUserAuthentication` matches `AnalysisStore`: the file
            // holds third-party transcripts, so it is encrypted at rest and still
            // readable after the first unlock of the session (the morning save).
            try data.write(
                to: fileURL,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            // The directory instruction covers new files; the explicit attribute keeps
            // an upgraded file excluded even if the directory's was lost.
            AppPaths.hardenSessions(in: storageDir)
            storageError = nil
            if notify {
                NotificationCenter.default.post(name: Self.sessionsDidChange, object: nil)
            }
            return true
        } catch {
            log.error("sessions.json could not be written: \(error.localizedDescription, privacy: .public)")
            storageError = "This night could not be written to disk. It is still here until the app quits — check free space and try again."
            return false
        }
    }

    /// Deletes a night and everything it wrote, and reports what it could not delete.
    ///
    /// This used to be three `try?` calls: clips by their **stored absolute path** (which
    /// iOS invalidates on every reinstall, so the audio silently outlived the row), a
    /// chart cache and a morning note. The analysis file — the one artifact that carries
    /// a transcript excerpt inside its payload snapshot — was never touched at all:
    /// `AnalysisStore.delete` had no call sites. A deleted night therefore stayed
    /// readable on disk.
    ///
    /// Order matters. Artifacts go first and the record last, because the promise is
    /// "nothing readable is left", not "the row is gone". If any artifact refuses to be
    /// deleted the night stays in the list with an error, so the swipe can simply be
    /// repeated — a partial purge is retryable, a lie is not.
    @discardableResult
    func deleteSession(_ session: SleepSession) -> SessionPurge.Report {
        let report = SessionPurge.run(
            SessionPurge.Targets(
                analysis: AnalysisStore.url(for: session.id),
                insights: InsightsStore.url(for: session.id),
                // Resolved by file name: `event.clipURL` is the path from whenever the
                // clip was recorded, and the container has moved since.
                clips: session.events.compactMap { ClipLocator.resolve($0.clipURL) }
            )
        )
        guard report.isComplete else {
            // Not "nothing was lost": an incomplete purge may already have removed the
            // clip and left only the analysis. Say what is certainly true — the night is
            // still listed and the swipe can be repeated.
            storageError = "Couldn't delete this night. It is still listed — swipe again."
            log.error("delete incomplete for \(session.id.uuidString.prefix(8), privacy: .public): \(report.failed.map(\.name).joined(separator: ", "), privacy: .public)")
            // A partial purge may have taken the analysis and left the chart, or the other
            // way round. The row still claims whatever the cache said *before* the swipe,
            // so re-read this one night instead of trusting it.
            analysisPresence[session.id] = AnalysisStore.presence(for: session.id)
            return report
        }
        let index = savedSessions.firstIndex { $0.id == session.id }
        savedSessions.removeAll { $0.id == session.id }
        // Files first, record second — and if the record cannot be written, put it back.
        // The failure this closes: memory said "no nights", disk still held the night, and
        // the next launch resurrected it still flagged `analyzedAt`, next to an
        // `Analysis/` file that no longer existed. An "Analysed" night with no analysis is
        // exactly the lie this method exists to remove, one level up — and a memory/disk
        // split is how it got there.
        guard saveSessions(notify: false) else {
            if let index { savedSessions.insert(session, at: min(index, savedSessions.count)) }
            storageError = "This night's audio and analysis are deleted, but the list couldn't be updated. Swipe again."
            log.error("deleted files of \(session.id.uuidString.prefix(8), privacy: .public) but not the record")
            // The purge completed, so the analysis is gone even though the row is back.
            // Without this the row keeps the "Analyzed" it had a moment ago — a claim with
            // no file behind it, in-process rather than after a relaunch.
            analysisPresence[session.id] = AnalysisStore.presence(for: session.id)
            return report
        }
        // Record the tombstone before anything can observe the deletion: the save
        // intentionally does not post, or a sync could download the server copy
        // back between "row gone" and "deletion queued".
        SyncManager.shared.recordDeletion(session.id)
        NotificationCenter.default.post(name: Self.sessionsDidChange, object: nil)
        // Derived data goes with the night: a deleted night must not leave a readable
        // chart, a cached estimate or a morning note behind.
        InsightsStore.delete(for: session.id)
        MorningNoteStore.delete(for: session.id)
        analysisPresence[session.id] = nil
        log.notice("deleted night \(session.id.uuidString.prefix(8), privacy: .public), \(report.removed.count, privacy: .public) files removed")
        return report
    }
}
