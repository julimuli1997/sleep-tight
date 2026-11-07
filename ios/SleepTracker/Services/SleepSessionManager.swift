import Foundation
import SwiftUI
import Combine
import AVFoundation
import OSLog

private let log = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "session")

/// Manages the sleep session lifecycle: recording, event detection, local storage, and upload.
@MainActor
final class SleepSessionManager: ObservableObject {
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
    @Published var uploadStatus: UploadStatus = .idle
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


    enum UploadStatus: Equatable {
        case idle
        case uploading(progress: Double)
        case success
        /// Uploaded, but not everything made it: some clips stayed local, or the
        /// analysis trigger was throttled. Better than a red "failed" for a night
        /// that is 90 % on the server.
        case partial(String)
        case failed(String)
    }

    private let detector = AudioEventDetector()
    private let motionTracker = MotionTracker()
    private var cancellables = Set<AnyCancellable>()
    /// The seam: this is the only scheduling object the manager ever touches.
    private var scheduler: NightScheduler
    private var armingHandle: ArmingHandle?

    private var storageDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("SleepSessions")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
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
        refreshMicrophonePermission()
        do {
            try await detector.startRecording()
            finishCaptureStart(at: Date())
        } catch {
            failStart(error)
        }
    }

    /// Arm tonight: hold the session, wake shortly before the deadline to measure
    /// the room, capture at the deadline.
    ///
    /// With a manual scheduler (feature disabled or killed) `arm` starts capture
    /// immediately, so this call degenerates into `startSession` — the toggle being
    /// on is the only thing that makes it anything else.
    func armSession() async {
        refreshMicrophonePermission()
        missedNightNotice = nil
        guard let plan = policy.plan(after: Date(), alarmLead: ArmingSettings.alarmLeadOverride) else {
            // No window resolved (mode off, or an invalid window): behave like a tap.
            await startSession()
            return
        }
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

    private func finishCaptureStart(at start: Date) {
        // Audio lives exactly one night. The moment the next recording opens the
        // microphone, every earlier clip goes and only its transcript and metrics
        // stay — which is why the transcript is written right after a stop, not when
        // someone opens History days later.
        discardAudio(ofEarlierNights: currentSession?.id)
        motionTracker.startTracking()
        // The session's startedAt is the honest capture start, not the arm time.
        currentSession = SleepSession(startedAt: start)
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

    /// On-demand analysis: local enrichment (metrics + transcript), one provider call,
    /// strict validation, stored next to the clips. The night is the only thing that
    /// carries the audio, so enrichment happens first and in place.
    @discardableResult
    func analyzeSession(_ session: SleepSession) async throws -> SessionAnalysis {
        let config = LocalSettings.config()
        let policy = LocalSettings.policy()
        guard config.hasKey else {
            throw ProviderClient.ProviderError.missingKey
        }
        let enriched = await AnalysisEngine.enrich(
            session: session,
            policy: policy,
            transcriber: SpeechTranscriber.shared
        )
        if let index = savedSessions.firstIndex(where: { $0.id == enriched.id }) {
            savedSessions[index] = enriched
            saveSessions()
        }

        let (analysis, prepared) = try await AnalysisEngine.run(
            session: enriched,
            policy: policy,
            config: config,
            key: LocalSettings.apiKey()
        )
        let payloadJSON = (try? JSONSerialization.data(
            withJSONObject: prepared.json,
            options: [.prettyPrinted, .sortedKeys]
        )).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        AnalysisStore.save(
            StoredAnalysis(
                analysis: analysis,
                payloadJSON: payloadJSON,
                promptFingerprint: AnalysisStore.fingerprint(payloadJSON: payloadJSON, model: config.model)
            ),
            for: enriched.id
        )
        if let index = savedSessions.firstIndex(where: { $0.id == enriched.id }) {
            savedSessions[index].analyzedAt = analysis.createdAt
            saveSessions()
        }
        log.notice("analysed session \(enriched.id.uuidString.prefix(8), privacy: .public)")
        return analysis
    }

    /// The stored analysis for a night, if any.
    func storedAnalysis(for session: SleepSession) -> StoredAnalysis? {
        AnalysisStore.load(for: session.id)
    }

    /// Dismiss a failed or partial upload notice. The night itself is untouched:
    /// it is still in `savedSessions` (and therefore in History) and still local.
    func clearUploadStatus() {
        uploadStatus = .idle
    }

    /// The one permission state the UI has to know before a tap: `denied` means
    /// only Settings can help, `undetermined` means the tap will prompt.
    func refreshMicrophonePermission() {
        microphoneDenied = AVAudioApplication.shared.recordPermission == .denied
    }

    func stopSession() {
        // Stop always disarms: states are exclusive, so a leftover timer after a
        // manual stop cannot start a second capture at 01:00.
        if let handle = armingHandle { scheduler.cancel(handle) }
        armingHandle = nil
        AlarmController.shared.cancel()
        state = .idle
        ArmSafetyNet.shared.cancel()
        UserDefaults.standard.removeObject(forKey: ArmingSettings.pendingDeadlineKey)

        let (continuousURL, events) = detector.stopRecording()
        let motionSamples = motionTracker.stopTracking()
        guard var session = currentSession else { return }
        session.endedAt = Date()
        session.status = "recorded"
        session.motionSamples = motionSamples.map { s in
            MotionSampleData(timestamp: s.timestamp, accX: s.accX, accY: s.accY, accZ: s.accZ)
        }
        Task {
            if let continuousURL = continuousURL, !events.isEmpty {
                // Extract into tmp, then adopt into managed storage (Application
                // Support, excluded from backup). tmp is purgeable and clipURL is
                // persisted, so a clip that stays there becomes a dangling URL.
                let extracted = await detector.extractClips(
                    from: continuousURL,
                    events: events,
                    outputDir: FileManager.default.temporaryDirectory
                )
                session.events = extracted.map { event in
                    var copy = event
                    if let source = event.clipURL,
                       let managed = try? AudioClipStore.shared.adopt(source, for: event) {
                        copy.clipURL = managed
                    }
                    return copy
                }
            }
            session.status = "ready_to_upload"
            currentSession = session
            savedSessions.insert(session, at: 0)
            saveSessions()
            if let url = continuousURL { try? FileManager.default.removeItem(at: url) }

            // Local enrichment now, while the audio still exists: acoustic metrics and
            // the on-device transcript are the only parts of the night that outlive the
            // next recording start. No network here.
            let enriched = await AnalysisEngine.enrich(
                session: session,
                policy: .default,
                transcriber: SpeechTranscriber.shared
            )
            currentSession = enriched
            if let index = savedSessions.firstIndex(where: { $0.id == enriched.id }) {
                savedSessions[index] = enriched
            }
            saveSessions()
        }
    }

    func uploadSession(_ session: SleepSession, apiClient: APIClient) async {
        guard let recordIndex = savedSessions.firstIndex(where: { $0.id == session.id }) else { return }
        // "uploaded" is the only terminal state. Anything else may be retried —
        // and a retry must resume, not start over: the 248-event night was stored
        // three times (200 events each) because every failed attempt created a new
        // remote session and the next tap created another.
        if savedSessions[recordIndex].status == "uploaded" { return }

        uploadStatus = .uploading(progress: 0.05)
        var keptLocal = 0
        var analysisStarted = false
        do {
            let local = savedSessions[recordIndex]
            let remoteSessionID: Int
            if let existing = local.remoteID {
                remoteSessionID = existing
                log.notice("resuming upload into session \(existing, privacy: .public)")
            } else {
                remoteSessionID = try await apiClient.createSession(
                    startedAt: local.startedAt,
                    endedAt: local.endedAt,
                    clientID: local.id
                )
                // Persisted immediately: the id has to survive a failure, otherwise
                // the next attempt cannot tell a retry from a new night.
                savedSessions[recordIndex].remoteID = remoteSessionID
                saveSessions()
            }

            uploadStatus = .uploading(progress: 0.2)
            let total = max(local.events.count, 1)
            for (index, event) in local.events.enumerated() {
                // Already on the server: a resumed upload skips it instead of
                // sending a duplicate.
                guard event.remoteID == nil, let clipURL = event.clipURL else { continue }
                do {
                    let remoteEventID = try await apiClient.uploadEvent(
                        sessionID: remoteSessionID,
                        occurredAt: event.occurredAt,
                        eventType: event.eventType,
                        durationSeconds: event.durationSeconds,
                        audioFileURL: clipURL,
                        clientID: event.id
                    )
                    if let eventIndex = savedSessions[recordIndex].events.firstIndex(where: { $0.id == event.id }) {
                        savedSessions[recordIndex].events[eventIndex].remoteID = remoteEventID
                    }
                } catch APIError.rateLimited {
                    // The backend caps events per session (MAX_EVENTS_PER_SESSION).
                    // Hammering the rest would only produce more 429s; the night is
                    // already mostly there, so stop the loop, keep the remaining
                    // clips locally and still ask for the analysis.
                    keptLocal = local.events.count - index
                    log.notice("event limit hit at \(index, privacy: .public)/\(total, privacy: .public) — keeping \(keptLocal, privacy: .public) clips local")
                    break
                }
                let progress = 0.2 + Double(index + 1) / Double(total) * 0.7
                uploadStatus = .uploading(progress: progress)
            }
            uploadStatus = .uploading(progress: 0.9)
            if !local.motionSamples.isEmpty {
                try await apiClient.uploadMotionData(sessionID: remoteSessionID, samples: local.motionSamples)
            }
            // The analysis trigger is rate limited per hour. One polite retry that
            // honours Retry-After is worth it; a throttled analysis is not a lost
            // night, so the upload still counts as done.
            for attempt in 0..<2 {
                do {
                    try await apiClient.triggerAnalysis(sessionID: remoteSessionID)
                    analysisStarted = true
                    break
                } catch APIError.rateLimited(let retryAfter) where attempt == 0 {
                    let wait = min(max(retryAfter ?? 5, 2), 30)
                    log.notice("analysis throttled — retrying in \(wait, privacy: .public)s")
                    try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
                }
            }
            savedSessions[recordIndex].remoteID = remoteSessionID
            savedSessions[recordIndex].status = "uploaded"
            saveSessions()
            if keptLocal > 0 || !analysisStarted {
                var reasons: [String] = []
                if keptLocal > 0 { reasons.append("\(keptLocal) clips stayed on the phone") }
                if !analysisStarted { reasons.append("the analysis was throttled") }
                uploadStatus = .partial("Uploaded, but " + reasons.joined(separator: " and ") + ".")
            } else {
                uploadStatus = .success
            }
            // The backend now holds every clip, so the local copies are a cache
            // with a budget instead of an unbounded archive.
            AudioClipStore.shared.enforceRetention()
            if case .success = uploadStatus {
                Task { try? await Task.sleep(nanoseconds: 3_000_000_000); uploadStatus = .idle }
            }
        } catch {
            uploadStatus = .failed(error.localizedDescription)
        }
    }

    private func loadSavedSessions() {
        let fileURL = storageDir.appendingPathComponent("sessions.json")
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let sessions = try? decoder.decode([SleepSession].self, from: data) {
            savedSessions = sessions
        }
    }

    private func saveSessions() {
        let fileURL = storageDir.appendingPathComponent("sessions.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(savedSessions) {
            // Atomic: a crash mid-write would otherwise leave truncated JSON, and
            // the next launch would silently drop every saved session.
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func deleteSession(_ session: SleepSession) {
        for event in session.events {
            if let url = event.clipURL { try? FileManager.default.removeItem(at: url) }
        }
        savedSessions.removeAll { $0.id == session.id }
        saveSessions()
    }
}
