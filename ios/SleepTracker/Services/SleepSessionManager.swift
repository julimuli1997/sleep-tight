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
    @Published var isRecording = false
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
    /// Published so the Sleep tab can explain why the moon does nothing: a denied
    /// microphone is the one failure that never throws on its own.
    @Published private(set) var microphoneDenied = false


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

    private var storageDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("SleepSessions")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        loadSavedSessions()
        // Clips are kept within a byte/age budget; do this on launch so a device
        // never starts a night with a full disk.
        AudioClipStore.shared.enforceRetention()
        detector.$isRecording.receive(on: DispatchQueue.main).assign(to: &$isRecording)
        detector.$detectedEventCount.receive(on: DispatchQueue.main).assign(to: &$detectedEventCount)
        detector.$currentLevel.receive(on: DispatchQueue.main).assign(to: &$currentLevel)
        detector.$noiseFloorDb.receive(on: DispatchQueue.main).assign(to: &$noiseFloorDb)
        detector.$activeThreshold.receive(on: DispatchQueue.main).assign(to: &$activeThreshold)
        detector.$calibrationSecondsRemaining.receive(on: DispatchQueue.main).assign(to: &$calibrationSecondsRemaining)
        detector.$eventLimitReached.receive(on: DispatchQueue.main).assign(to: &$eventLimitReached)
        motionTracker.$sampleCount.receive(on: DispatchQueue.main).assign(to: &$motionSampleCount)
    }

    func startSession() async {
        refreshMicrophonePermission()
        do {
            try await detector.startRecording()
            motionTracker.startTracking()
            currentSession = SleepSession(startedAt: Date())
            errorMessage = nil
        } catch {
            // The Sleep tab shows this; before it was written into a property no
            // view read, so a refused start looked exactly like a dead button.
            errorMessage = error.localizedDescription
            log.error("startSession failed: \(error.localizedDescription, privacy: .public)")
            refreshMicrophonePermission()
        }
    }

    /// The one permission state the UI has to know before a tap: `denied` means
    /// only Settings can help, `undetermined` means the tap will prompt.
    func refreshMicrophonePermission() {
        microphoneDenied = AVAudioApplication.shared.recordPermission == .denied
    }

    func stopSession() {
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
