import Foundation
import AVFoundation
import Combine
import OSLog

/// Export failures used to vanish: the old `catch` was unreachable because
/// `export()` does not throw. A log line is the only trace missing clips leave.
private let log = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "audio")

/// The cases where a night cannot start at all. They used to fail silently:
/// `AVAudioRecorder.record()` returns `false` instead of throwing, so the app
/// showed "recording" while capturing nothing.
enum DetectorError: LocalizedError {
    case microphoneDenied
    case recorderUnavailable
    case recorderFailedToStart

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "Microphone access is off. Settings → Sleep Tight → Microphone → on."
        case .recorderUnavailable:
            return "The audio recorder could not be created."
        case .recorderFailedToStart:
            return "The recorder did not start — another app may be holding the microphone."
        }
    }
}

/// Detects audio events during sleep by monitoring microphone levels.
@MainActor
final class AudioEventDetector: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published var isRecording = false
    @Published var currentLevel: Float = -160
    @Published var detectedEventCount = 0
    @Published var lastEventType: String = "—"
    /// Measured ambient level, nil until calibration finished.
    @Published private(set) var noiseFloorDb: Float?
    /// The gate currently in force. Equals `threshold` until calibration ends.
    @Published private(set) var activeThreshold: Float = -35
    /// 1 means calibrated (or adaptive off); below that, seconds remaining.
    @Published private(set) var calibrationSecondsRemaining: Int = 0
    /// True once a night has produced `economy.maximumEvents` events. Recording
    /// continues; the UI says so instead of silently showing a frozen count.
    @Published private(set) var eventLimitReached = false

    /// Fallback gate: used while calibrating and when `adaptiveGate` is off.
    var threshold: Float = -35.0
    /// Measure the room for `calibrationDuration`, then gate `gateMarginDb` above it.
    var adaptiveGate: Bool = true
    var calibrationDuration: TimeInterval = 60
    var gateMarginDb: Float = 8.0
    /// Whether a loud sample becomes an event: minimum gap, hard cap, minimum
    /// length. The gate only decides *loud enough*; 248 events in one night is
    /// what happens when nothing asks the second question.
    var economy = EventEconomy.default
    var clipDuration: TimeInterval = 30.0

    private let estimator = NoiseFloorEstimator()
    private var calibrationSamples: [Float] = []
    private var calibratedGate: Float?

    private var recorder: AVAudioRecorder?
    private var boundedCaptureDidFinish: (() -> Void)?
    private var levelTimer: Timer?
    private var continuousFileURL: URL?
    private var sessionStartTime: Date?
    /// Armed path only: the recorder is already running (measuring the room) but
    /// events stay muted until this moment. nil in the manual path.
    private var captureOpensAt: Date?
    /// Throwaway file of the paused placeholder recorder used while armed.
    private var placeholderURL: URL?
    private var eventStartTime: Date?
    private var lastSoundTime: Date?
    /// When the last *closed* event ended — the anchor for `economy.minimumGap`.
    private var lastEventEnd: Date?
    /// Logged once per night instead of on every loud sample past the cap.
    private var didLogEventCap = false
    private var peakLevelDuringEvent: Float = -160
    private(set) var detectedEvents: [DetectedEvent] = []

    struct DetectedEvent {
        let startTime: Date
        let endTime: Date
        let peakLevel: Float
        var eventType: String
    }

    /// Asks for the microphone only when the user has not decided yet.
    /// `.denied` is deliberately not re-requested: iOS ignores it anyway, the
    /// only way back is Settings, so the error message points there.
    private func ensureMicrophonePermission() async throws {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return
        case .denied:
            throw DetectorError.microphoneDenied
        case .undetermined:
            guard await AVAudioApplication.requestRecordPermission() else {
                throw DetectorError.microphoneDenied
            }
        @unknown default:
            throw DetectorError.microphoneDenied
        }
    }

    static let recorderSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 16000,
        AVNumberOfChannelsKey: 1,
        AVEncoderAudioQualityKey: AVAudioQuality.low.rawValue,
    ]

    /// Manual start — permission, session, recorder and level timer at once.
    func startRecording() async throws {
        try await activateSession()
        try beginCapture()
    }

    /// The background action never requests permission or presents a prompt.
    func activateAuthorizedRecording() async throws {
        guard AVAudioApplication.shared.recordPermission == .granted else {
            throw DetectorError.microphoneDenied
        }
        try await AudioSessionController.shared.beginRecording()
    }

    /// Armed, step 1: hold the audio session open with a *paused* recorder.
    /// Nothing is written to the real clip, and no event can fire, because the
    /// level timer is not running yet.
    func prepareRecording() async throws {
        try await activateSession()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sleep_armed_\(Date().timeIntervalSince1970).m4a")
        placeholderURL = url
        guard let recorder = try? AVAudioRecorder(url: url, settings: Self.recorderSettings) else {
            log.error("armed placeholder recorder could not be created")
            throw DetectorError.recorderUnavailable
        }
        recorder.isMeteringEnabled = true
        guard recorder.record() else {
            log.error("armed placeholder recorder.record() returned false")
            throw DetectorError.recorderFailedToStart
        }
        // Pause at once: the session stays active (that is what keeps the process
        // alive overnight), the file stays empty.
        recorder.pause()
        self.recorder = recorder
    }

    /// Armed, step 2: drop the placeholder and capture for real.
    ///
    /// `captureOpensAt` is the deadline: the room is measured from now until then,
    /// and no event can be created before it, so a quiet evening cannot leak into
    /// the night's findings.
    func beginCapture(
        captureOpensAt: Date? = nil, until deadline: ContinuousClock.Instant? = nil, onFinish: (() -> Void)? = nil
    ) throws {
        recorder?.stop()
        recorder = nil
        if let placeholderURL {
            try? FileManager.default.removeItem(at: placeholderURL)
            self.placeholderURL = nil
        }
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("sleep_continuous_\(Date().timeIntervalSince1970).m4a")
        continuousFileURL = url
        guard let recorder = try? AVAudioRecorder(url: url, settings: Self.recorderSettings) else {
            log.error("AVAudioRecorder could not be created for \(url.lastPathComponent, privacy: .public)")
            throw DetectorError.recorderUnavailable
        }
        recorder.isMeteringEnabled = true
        // `record()` reports failure through its return value, not by throwing.
        let started: Bool
        if let deadline {
            recorder.delegate = self
            let remaining = ContinuousClock.now.duration(to: deadline).components
            let seconds = Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
            // Stop at the audio layer even if the main actor can't run the save timer yet.
            started = seconds > 0 && recorder.record(forDuration: seconds)
        } else {
            started = recorder.record()
        }
        guard started else {
            log.error("recorder.record() returned false — session may be held by another app")
            throw DetectorError.recorderFailedToStart
        }
        self.recorder = recorder
        boundedCaptureDidFinish = onFinish
        self.captureOpensAt = captureOpensAt
        sessionStartTime = Date()
        isRecording = true
        detectedEvents = []
        detectedEventCount = 0
        lastEventEnd = nil
        didLogEventCap = false
        eventLimitReached = false
        calibrationSamples = []
        calibratedGate = nil
        noiseFloorDb = nil
        activeThreshold = threshold
        calibrationSecondsRemaining = adaptiveGate ? Int(calibrationDuration.rounded()) : 0
        startLevelTimer()
    }

    /// Escape hatch for the armed path: open the event gate immediately instead of
    /// waiting for the deadline. The recorder is already running and measuring the
    /// room, so nothing has to be restarted.
    func openCapture() {
        captureOpensAt = nil
    }

    /// Disarm without recording anything: the placeholder is dropped and the
    /// session is released, so the mic indicator goes away.
    func abortArmed() {
        levelTimer?.invalidate()
        levelTimer = nil
        recorder?.stop()
        recorder = nil
        boundedCaptureDidFinish = nil
        if let placeholderURL {
            try? FileManager.default.removeItem(at: placeholderURL)
            self.placeholderURL = nil
        }
        if let continuousFileURL {
            try? FileManager.default.removeItem(at: continuousFileURL)
            self.continuousFileURL = nil
        }
        captureOpensAt = nil
        isRecording = false
        AudioSessionController.shared.deactivate()
    }

    private func activateSession() async throws {
        // iOS prompts for the microphone the first time a recorder runs, but an
        // app whose permission was already denied gets no prompt and no error:
        // record() returns false. Ask explicitly so the UI can say why.
        try await ensureMicrophonePermission()
        try await AudioSessionController.shared.beginRecording()
    }

    private func startLevelTimer() {
        // A timer block is nonisolated, but this one fires on the run loop it is
        // added to. `assumeIsolated` states that instead of hopping through a
        // Task twice a second all night, and `RunLoop.main` replaces `.current`
        // (which has no meaningful value inside an async function).
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLevel() }
        }
        RunLoop.main.add(timer, forMode: .common)
        levelTimer = timer
    }

    /// The gate in force right now: the calibrated one once it exists.
    private var effectiveGate: Float {
        (adaptiveGate ? calibratedGate : nil) ?? threshold
    }

    /// Collects ambient samples for the first `calibrationDuration` seconds, then
    /// fixes the gate at the measured floor plus the margin.
    ///
    /// No `DispatchQueue.main.async` around the published writes: this class is
    /// `@MainActor` and the timer calls it synchronously on the main run loop
    /// (`MainActor.assumeIsolated`, see `startLevelTimer`). The hops only delayed every
    /// published value by a tick — and reordered it against the writes that followed.
    private func calibrate(level: Float, now: Date) {
        guard let start = sessionStartTime else { return }
        calibrationSamples.append(level)
        let remaining = calibrationDuration - now.timeIntervalSince(start)
        if remaining > 0 {
            calibrationSecondsRemaining = Int(remaining.rounded(.up))
            return
        }
        calibrationSecondsRemaining = 0
        guard let floor = NoiseFloorEstimator.median(calibrationSamples) else {
            // Nothing usable (mic muted the whole window): keep the fallback gate.
            calibrationSamples = []
            return
        }
        let gate = estimator.gate(forFloor: floor, marginDb: gateMarginDb)
        calibrationSamples = []
        calibratedGate = gate
        noiseFloorDb = floor
        activeThreshold = gate
    }

    /// Stops capture and hands back three things that must stay together: the
    /// continuous file, the events that were closed, and **the moment the file
    /// starts** — the origin every clip offset has to be measured from.
    ///
    /// The file and the event list are cleared on the way out. Before this, a second
    /// caller received the same stale URL and re-extracted clips from a file the first
    /// caller had already deleted; every export failed and the night was stored a
    /// second time with zero events. `SleepSessionManager.stopSession` is guarded too,
    /// but a method that hands back state it no longer owns is the deeper bug.
    func stopRecording() -> (url: URL?, events: [DetectedEvent], sessionStart: Date?) {
        levelTimer?.invalidate()
        levelTimer = nil
        recorder?.stop()
        recorder = nil
        boundedCaptureDidFinish = nil
        if let eventStart = eventStartTime, let lastSound = lastSoundTime {
            let duration = lastSound.timeIntervalSince(eventStart)
            if economy.keepsEvent(duration: duration) {
                detectedEvents.append(DetectedEvent(startTime: eventStart, endTime: lastSound, peakLevel: peakLevelDuringEvent, eventType: classifyEvent(duration: duration, peakLevel: peakLevelDuringEvent)))
                lastEventEnd = lastSound
                detectedEventCount += 1
            }
        }
        eventStartTime = nil
        lastSoundTime = nil
        isRecording = false
        calibrationSamples = []
        calibrationSecondsRemaining = 0
        let closed = (url: continuousFileURL, events: detectedEvents, sessionStart: sessionStartTime)
        continuousFileURL = nil
        detectedEvents = []
        return closed
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let identity = ObjectIdentifier(recorder)
        Task { @MainActor [weak self] in
            guard let self, self.recorder.map(ObjectIdentifier.init) == identity else { return }
            self.boundedCaptureDidFinish?()
        }
    }

    private func checkLevel() {
        guard let recorder = recorder else { return }
        // During a call the mic belongs to someone else and averagePower returns
        // garbage; feeding that through the detector logs phantom events.
        guard !AudioSessionController.shared.isInterrupted else { return }
        if let boundedCaptureDidFinish, !recorder.isRecording {
            boundedCaptureDidFinish()
            return
        }
        recorder.updateMeters()
        let level = recorder.averagePower(forChannel: 0)
        let peak = recorder.peakPower(forChannel: 0)
        let now = Date()
        currentLevel = level
        if adaptiveGate, calibratedGate == nil {
            calibrate(level: level, now: now)
        }
        // Armed path: the room is measured until the deadline and nothing else.
        // A loud living room at 23:00 must not become a finding of the night, and
        // a snore at 00:59 is still the evening, not the night.
        if let captureOpensAt, now < captureOpensAt {
            return
        }
        if level > effectiveGate {
            if eventStartTime == nil {
                switch economy.verdict(now: now, lastEventEnd: lastEventEnd, eventCount: detectedEvents.count) {
                case .start:
                    eventStartTime = now
                    peakLevelDuringEvent = peak
                case .blockedByGap:
                    // Loud, but too soon after the last event: same episode.
                    return
                case .blockedByCap:
                    if !didLogEventCap {
                        didLogEventCap = true
                        eventLimitReached = true
                        log.notice("event cap of \(self.economy.maximumEvents, privacy: .public) reached — still recording, no further events")
                    }
                    return
                }
            } else {
                peakLevelDuringEvent = max(peakLevelDuringEvent, peak)
            }
            lastSoundTime = now
        } else {
            if let lastSound = lastSoundTime, let eventStart = eventStartTime {
                let silenceDuration = now.timeIntervalSince(lastSound)
                if silenceDuration > economy.silenceGap {
                    let eventDuration = lastSound.timeIntervalSince(eventStart)
                    if economy.keepsEvent(duration: eventDuration) {
                        let event = DetectedEvent(startTime: eventStart, endTime: lastSound, peakLevel: peakLevelDuringEvent, eventType: classifyEvent(duration: eventDuration, peakLevel: peakLevelDuringEvent))
                        detectedEvents.append(event)
                        lastEventEnd = lastSound
                        detectedEventCount += 1
                        lastEventType = event.eventType
                    }
                    eventStartTime = nil
                    lastSoundTime = nil
                }
            }
        }
    }

    private func classifyEvent(duration: TimeInterval, peakLevel: Float) -> String {
        if duration > 60 { return "snoring" }
        else if duration > 10 && duration <= 60 { return peakLevel > -10 ? "talking" : "snoring" }
        else { return "noise" }
    }

    /// Slices a 30 s window around every event out of the continuous file.
    ///
    /// - Parameter sessionStart: when the *file* begins, passed in rather than read
    ///   from `sessionStartTime`. A new night can start while this runs, and reading
    ///   the property then shifted every offset of the night being extracted.
    func extractClips(
        from continuousURL: URL,
        events: [DetectedEvent],
        sessionStart: Date,
        outputDir: URL
    ) async -> [AudioEvent] {
        let asset = AVAsset(url: continuousURL)
        // Clamp against the real file: the last event of a night ends at EOF, so
        // `+ clipDuration / 2` asked for a range past the end and that export failed.
        // The duration is loaded rather than read from the deprecated property.
        let assetSeconds = (try? await asset.load(.duration))?.seconds ?? .nan
        var audioEvents: [AudioEvent] = []
        for event in events {
            let offsetStart = event.startTime.timeIntervalSince(sessionStart)
            let offsetEnd = event.endTime.timeIntervalSince(sessionStart)
            let clipStart = max(0, offsetStart - clipDuration / 2)
            var clipEnd = min(clipStart + clipDuration, offsetEnd + clipDuration / 2)
            if assetSeconds.isFinite, assetSeconds > 0 {
                clipEnd = min(clipEnd, assetSeconds)
            }
            guard clipEnd > clipStart else {
                log.error("clip window empty for \(event.startTime, privacy: .public) — skipped")
                continue
            }
            let startCM = CMTime(seconds: clipStart, preferredTimescale: 600)
            let durationCM = CMTime(seconds: clipEnd - clipStart, preferredTimescale: 600)
            let range = CMTimeRange(start: startCM, duration: durationCM)
            let clipURL = outputDir.appendingPathComponent("clip_\(event.startTime.timeIntervalSince1970).m4a")
            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { continue }
            exporter.outputURL = clipURL
            exporter.outputFileType = .m4a
            exporter.timeRange = range
            // `export()` is the non-throwing async variant and returns nothing;
            // the outcome is read from `status` afterwards. A do/try/catch around
            // it can never fire - that is what the compiler was pointing at.
            await exporter.export()
            guard exporter.status == .completed else {
                // Keep the reason visible instead of silently skipping.
                log.error("clip export failed for \(clipURL.lastPathComponent, privacy: .public): \(String(describing: exporter.error), privacy: .public)")
                continue
            }
            audioEvents.append(AudioEvent(occurredAt: event.startTime, durationSeconds: Int(clipEnd - clipStart), eventType: event.eventType, clipURL: clipURL))
        }
        return audioEvents
    }
}
