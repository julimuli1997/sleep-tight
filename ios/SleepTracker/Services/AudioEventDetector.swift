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
final class AudioEventDetector: NSObject, ObservableObject {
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
    func beginCapture(captureOpensAt: Date? = nil) throws {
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
        guard recorder.record() else {
            log.error("recorder.record() returned false — session may be held by another app")
            throw DetectorError.recorderFailedToStart
        }
        self.recorder = recorder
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
        if let placeholderURL {
            try? FileManager.default.removeItem(at: placeholderURL)
            self.placeholderURL = nil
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
    private func calibrate(level: Float, now: Date) {
        guard let start = sessionStartTime else { return }
        calibrationSamples.append(level)
        let remaining = calibrationDuration - now.timeIntervalSince(start)
        if remaining > 0 {
            DispatchQueue.main.async { self.calibrationSecondsRemaining = Int(remaining.rounded(.up)) }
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
        DispatchQueue.main.async {
            self.noiseFloorDb = floor
            self.activeThreshold = gate
        }
    }

    func stopRecording() -> (URL?, [DetectedEvent]) {
        levelTimer?.invalidate()
        levelTimer = nil
        recorder?.stop()
        recorder = nil
        if let eventStart = eventStartTime, let lastSound = lastSoundTime {
            let duration = lastSound.timeIntervalSince(eventStart)
            if economy.keepsEvent(duration: duration) {
                detectedEvents.append(DetectedEvent(startTime: eventStart, endTime: lastSound, peakLevel: peakLevelDuringEvent, eventType: classifyEvent(duration: duration, peakLevel: peakLevelDuringEvent)))
                lastEventEnd = lastSound
                DispatchQueue.main.async { self.detectedEventCount += 1 }
            }
        }
        eventStartTime = nil
        lastSoundTime = nil
        isRecording = false
        calibrationSamples = []
        calibrationSecondsRemaining = 0
        return (continuousFileURL, detectedEvents)
    }

    private func checkLevel() {
        guard let recorder = recorder else { return }
        // During a call the mic belongs to someone else and averagePower returns
        // garbage; feeding that through the detector logs phantom events.
        guard !AudioSessionController.shared.isInterrupted else { return }
        recorder.updateMeters()
        let level = recorder.averagePower(forChannel: 0)
        let peak = recorder.peakPower(forChannel: 0)
        let now = Date()
        DispatchQueue.main.async { self.currentLevel = level }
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
                        DispatchQueue.main.async { self.eventLimitReached = true }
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
                        DispatchQueue.main.async {
                            self.detectedEventCount += 1
                            self.lastEventType = event.eventType
                        }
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

    func extractClips(from continuousURL: URL, events: [DetectedEvent], outputDir: URL) async -> [AudioEvent] {
        let asset = AVAsset(url: continuousURL)
        var audioEvents: [AudioEvent] = []
        for event in events {
            let clipStart = max(0, event.startTime.timeIntervalSince(sessionStartTime!) - clipDuration / 2)
            let clipEnd = min(clipStart + clipDuration, event.endTime.timeIntervalSince(sessionStartTime!) + clipDuration / 2)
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
