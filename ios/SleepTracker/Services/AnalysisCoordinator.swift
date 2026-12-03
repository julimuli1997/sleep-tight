import Foundation
import Combine
import OSLog
import AVFoundation

private let analysisLog = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "analysis")

/// Coordinates all analysis logic for sleep sessions.
///
/// Owns the one-shot rule, the automatic analysis queue, and the run pipeline.
/// `SleepSessionManager` owns `savedSessions`; this coordinator reads and mutates it
/// through the methods it exposes.
@MainActor
final class AnalysisCoordinator {

    // MARK: - Published state (observed by views)

    /// What each session ID claims about its analysis — memoised from `savedSessions`.
    @Published var analysisPresence: [UUID: AnalysisStore.Presence] = [:]

    /// The night an analysis is running for, so any screen can show progress instead
    /// of offering the same button twice. Nil when nothing is running.
    @Published private(set) var analyzingSessionID: UUID?

    /// Which real checkpoint the run has reached, so the graph can say what is
    /// actually happening instead of spinning a percentage. `.sending` from the moment
    /// the run starts; `.reading` once the enriched night is written and the provider
    /// call begins; nil again when the analysis is stored (or the run fails).
    @Published private(set) var analysisStage: AnalysisStage?

    /// Nights whose unattended run failed. The graph row says one neutral line; the
    /// provider's own text never reaches it.
    @Published private(set) var automaticAnalysisFailures: Set<UUID> = []

    /// Why the alarm is not scheduled, when that is the case. Deliberately separate
    /// from `errorMessage`: a missing alarm does not invalidate the night, the hard
    /// stop still closes the window.
    @Published var alarmNotice: String?

    /// Published so the Sleep tab can explain why the moon does nothing: a denied
    /// microphone is the one failure that never throws on its own.
    @Published var microphoneDenied: Bool = false

    /// "Last night was armed but never recorded" — said out loud on the next open
    /// instead of showing an empty night as if nothing had been asked for.
    @Published var missedNightNotice: String?

    /// Set when `sessions.json` exists but could not be read. The nights are still on
    /// disk; the UI says so instead of showing an empty History that looks like loss.
    @Published var storageError: String?

    /// General error message (start failures, analysis errors).
    @Published var errorMessage: String?

    // MARK: - Internal state

    /// The one-shot rule and the per-night in-flight guard. Its directory is
    /// `AppPaths.analysis`, the same store `analysisPresence` reads.
    let analysisOneShot = AnalysisOneShot()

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

    /// Which real checkpoint the run has reached.
    enum AnalysisStage: Equatable {
        case sending
        case reading
    }

    // MARK: - Init

    /// Set from SleepTrackerApp via SleepSessionManager. Weak: the app owns it.
    weak var authStore: AuthStore?
    /// Needed for the sync-before-analyze step; weak to avoid a cycle.
    weak var sessionManager: SleepSessionManager?
    /// Set by the manager before a drain; the coordinator does not own recording state.
    var isRecording = false

    init() {
        missedNightNotice = Self.consumeMissedNightNotice()
        // The switch and app-active drain subscriptions live in SleepSessionManager,
        // which owns savedSessions.
    }

    private var cancellables = Set<AnyCancellable>()

    // MARK: - Presence helpers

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

    /// Recompute `analysisPresence` from the full session list.
    ///
    /// Call this after `savedSessions` changes (load, merge, delete).
    func refreshAnalysisPresence(from savedSessions: [SleepSession]) {
        var next: [UUID: AnalysisStore.Presence] = [:]
        for session in savedSessions {
            next[session.id] = AnalysisStore.presence(for: session.id)
        }
        if next != analysisPresence { analysisPresence = next }
    }

    // MARK: - Manual analysis

    /// On-demand analysis: one successful run per night.
    ///
    /// The rule lives in `AnalysisOneShot`. An analysed night comes back with its stored
    /// result before a key is read, a payload is built or a provider is called; a second
    /// trigger for the same night while its first run is in flight is refused instead of
    /// spending the quota twice; a different night is not blocked by that guard. A failed
    /// run stores nothing, so the retry that follows it still runs.
    ///
    /// - Parameters:
    ///   - session: The night to analyse.
    ///   - transcriber: `nil` skips transcription and keeps metrics only. Used by the
    ///     unattended run, where a permission prompt would block a run nobody is there
    ///     to tap.
    ///   - automatic: `true` for the morning run. It sends aggregates only, refuses a
    ///     provider it cannot prove was configured, and re-checks the switch right
    ///     before the request.
    ///   - savedSessions: Mutable reference to the session list (updated in-place).
    @discardableResult
    func analyzeSession(
        _ session: SleepSession,
        transcriber: Transcriber? = SpeechTranscriber.shared,
        automatic: Bool = false,
        savedSessions: inout [SleepSession]
    ) async throws -> SessionAnalysis {
        let outcome = try await analysisOneShot.runOnce(sessionID: session.id) {
            try await runAnalysis(session, transcriber: transcriber, automatic: automatic, savedSessions: &savedSessions)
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
            analysisLog.notice("analysis skipped for \(session.id.uuidString.prefix(8), privacy: .public): already stored")
            return stored
        }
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
        transcriber: Transcriber? = SpeechTranscriber.shared,
        savedSessions: inout [SleepSession]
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
                return try await self.runAnalysis(session, transcriber: transcriber, automatic: false, savedSessions: &savedSessions)
            }
        )
    }

    /// The actual run — only reached through `analyzeSession`/`reanalyzeSession`, i.e. only
    /// for a night that passed the one-shot (or forced) rule.
    private func runAnalysis(
        _ session: SleepSession,
        transcriber: Transcriber?,
        automatic: Bool,
        savedSessions: inout [SleepSession]
    ) async throws -> SessionAnalysis {
        let useBackend = authStore?.isAuthenticated == true && authStore?.isOffline == false
        if useBackend, !EntitlementService.shared.isPremium {
            EntitlementService.shared.presentPaywall()
            throw AnalysisError.provider("Cloud analysis is Premium.")
        }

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
            saveSessionsInPlace(&savedSessions)
        }
        // The enriched night is on disk: the payload is complete, so everything after
        // this point is the provider reading it.
        analysisStage = .reading

        if automatic {
            // Last gate before the request: the switch may have moved, or the task may
            // have been cancelled. A local run also requires consent for its configured
            // provider/key; the server run does not.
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
            guard let authStore, let sessionManager else {
                throw AnalysisError.provider("Sign in again to analyze on the server.")
            }
            // The server only analyzes sessions it has stored. Sync first, then require
            // a state entry for this night.
            await SyncManager.shared.syncNow(auth: authStore, sessionManager: sessionManager)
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
            analysisLog.notice("analysis discarded: night \(enriched.id.uuidString.prefix(8), privacy: .public) was deleted mid-call")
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
            analysisLog.error("analysis for \(enriched.id.uuidString.prefix(8), privacy: .public) could not be stored")
            throw AnalysisError.provider("The analysis could not be saved on this device. Check free space and try again.")
        }
        // The cache is the row's only source for "analysed"; a stale `notAnalyzed` here
        // would show the sparkle-less row next to a file that exists.
        analysisPresence[enriched.id] = .analyzed
        if let index = savedSessions.firstIndex(where: { $0.id == enriched.id }) {
            savedSessions[index].analyzedAt = analysis.createdAt
            saveSessionsInPlace(&savedSessions)
        }
        automaticAnalysisFailures.remove(enriched.id)
        analysisLog.notice("analysed session \(enriched.id.uuidString.prefix(8), privacy: .public)")
        return analysis
    }

    /// Writes one event's transcript into the stored night and persists it.
    ///
    /// The manual Transcribe action and the event row, the next analysis payload and a
    /// later relaunch all read this one field. An empty transcript is stored as `nil`:
    /// "no speech" is not the same as an empty quote. A failed write restores the old
    /// value, so the screen never shows text the file does not have.
    @discardableResult
    func setTranscript(
        _ transcript: String?,
        for eventID: UUID,
        in sessionID: UUID,
        savedSessions: inout [SleepSession]
    ) -> Bool {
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
            guard saveSessionsInPlace(&savedSessions) else {
                savedSessions[sessionIndex].events[eventIndex].transcript = previous
                savedSessions[sessionIndex].transcriptChangedAt = previousChanged
                return false
            }
            return true
        }

        // A still-running night: the transcript joins the in-memory copy and is written
        // with the night when it stops.
        return true // handled by SleepSessionManager's currentSession
    }

    /// The stored analysis for a night, if any.
    func storedAnalysis(for session: SleepSession) -> StoredAnalysis? {
        AnalysisStore.load(for: session.id)
    }

    // MARK: - Automatic analysis

    /// Queues automatic analysis for a night that was just saved, and starts the queue
    /// when the device is free. Off by default; a night is marked pending rather than
    /// dropped, so a save that lands while another recording is live is not forgotten.
    func enqueueAutoAnalysis(_ session: SleepSession, savedSessions: inout [SleepSession]) {
        guard LocalSettings.autoAnalyze else { return }
        pendingAutoSessions.insert(session.id)
        persistPendingAutoSessions()
        drainPendingAutoAnalysis(savedSessions: &savedSessions)
    }

    /// Starts the oldest pending night when nothing blocks it.
    ///
    /// Every condition that makes a run unsafe keeps the night pending: a live
    /// recording and another run in flight both return without touching the marker, and
    /// the next app-active notification (or the next stop) drains it. A night that can
    /// never run — the switch is off, or no stored provider exists — is dropped instead,
    /// because holding it would fire a stale night later.
    func drainPendingAutoAnalysis(savedSessions: inout [SleepSession]) {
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
            drainPendingAutoAnalysis(savedSessions: &savedSessions)
            return
        }
        analysisLog.notice("automatic analysis starting for \(session.id.uuidString.prefix(8), privacy: .public)")
        automaticAnalysisFailures.remove(session.id)
        // `transcriber: nil` is not an optimisation: an unattended run must not raise a
        // speech permission prompt. The aggregate scope sends no transcript anyway.
        let snapshot = savedSessions
        autoAnalysisTask = Task { [weak self] in
            guard let self else { return }
            var sessions = snapshot
            var failed = false
            do {
                _ = try await self.analyzeSession(
                    session,
                    transcriber: nil,
                    automatic: true,
                    savedSessions: &sessions
                )
            } catch {
                // A cancellation is the user turning the switch off, not a failure.
                failed = !Task.isCancelled
                analysisLog.notice("automatic analysis did not finish for \(session.id.uuidString.prefix(8), privacy: .public)")
            }
            self.pendingAutoSessions.remove(session.id)
            self.persistPendingAutoSessions()
            if failed {
                // One neutral line on the graph row; the provider's text is never shown.
                self.automaticAnalysisFailures.insert(session.id)
            }
            self.autoAnalysisTask = nil
            self.drainPendingAutoAnalysis(savedSessions: &sessions)
        }
    }

    /// The switch went off. An in-flight unattended run is cancelled; a tap-started run
    /// is the user's own and keeps going.
    func cancelAutomaticAnalysis(clearQueue: Bool) {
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

    // MARK: - Persistence helper (called from within the coordinator)

    /// Atomic write of `savedSessions` to disk.
    ///
    /// The report is the point. `try?` used to swallow both the encode and the write,
    /// so a full disk dropped a night at the next launch while the UI had already said
    /// "saved" — the same silent loss the decode path refuses to allow one method
    /// above. `storageError` is published, so the UI says it out loud.
    @discardableResult
    private func saveSessionsInPlace(_ sessions: inout [SleepSession]) -> Bool {
        let fileURL = AppPaths.ensure(AppPaths.sessions).appendingPathComponent("sessions.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(sessions)
            try data.write(
                to: fileURL,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            AppPaths.hardenSessions(in: AppPaths.ensure(AppPaths.sessions))
            storageError = nil
            NotificationCenter.default.post(name: SleepSessionManager.sessionsDidChange, object: nil)
            return true
        } catch {
            analysisLog.error("sessions.json could not be written: \(error.localizedDescription, privacy: .public)")
            storageError = "This night could not be written to disk. It is still here until the app quits — check free space and try again."
            return false
        }
    }

    // MARK: - Missed night notice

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

    // MARK: - Microphone permission

    /// The one permission state the UI has to know before a tap: `denied` means
    /// only Settings can help, `undetermined` means the tap will prompt.
    func refreshMicrophonePermission() {
        microphoneDenied = AVAudioApplication.shared.recordPermission == .denied
    }
}
