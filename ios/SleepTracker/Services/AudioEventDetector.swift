import Foundation
import AVFoundation
import Combine

/// Detects audio events during sleep by monitoring microphone levels.
final class AudioEventDetector: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var currentLevel: Float = -160
    @Published var detectedEventCount = 0
    @Published var lastEventType: String = "—"

    var threshold: Float = -35.0
    var minEventDuration: TimeInterval = 2.0
    var silenceGap: TimeInterval = 5.0
    var clipDuration: TimeInterval = 30.0

    private var recorder: AVAudioRecorder?
    private var levelTimer: Timer?
    private var continuousFileURL: URL?
    private var sessionStartTime: Date?
    private var eventStartTime: Date?
    private var lastSoundTime: Date?
    private var peakLevelDuringEvent: Float = -160
    private(set) var detectedEvents: [DetectedEvent] = []

    struct DetectedEvent {
        let startTime: Date
        let endTime: Date
        let peakLevel: Float
        var eventType: String
    }

    func startRecording() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .allowAirPlay, .duckOthers])
        try session.setActive(true)
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("sleep_continuous_\(Date().timeIntervalSince1970).m4a")
        continuousFileURL = url
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.low.rawValue,
        ]
        recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder?.isMeteringEnabled = true
        recorder?.record()
        sessionStartTime = Date()
        isRecording = true
        detectedEvents = []
        detectedEventCount = 0
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.checkLevel()
        }
        RunLoop.current.add(levelTimer!, forMode: .common)
    }

    func stopRecording() -> (URL?, [DetectedEvent]) {
        levelTimer?.invalidate()
        levelTimer = nil
        recorder?.stop()
        recorder = nil
        if let eventStart = eventStartTime, let lastSound = lastSoundTime {
            let duration = lastSound.timeIntervalSince(eventStart)
            if duration >= minEventDuration {
                detectedEvents.append(DetectedEvent(startTime: eventStart, endTime: lastSound, peakLevel: peakLevelDuringEvent, eventType: classifyEvent(duration: duration, peakLevel: peakLevelDuringEvent)))
                DispatchQueue.main.async { self.detectedEventCount += 1 }
            }
        }
        eventStartTime = nil
        lastSoundTime = nil
        isRecording = false
        return (continuousFileURL, detectedEvents)
    }

    private func checkLevel() {
        guard let recorder = recorder else { return }
        recorder.updateMeters()
        let level = recorder.averagePower(forChannel: 0)
        let peak = recorder.peakPower(forChannel: 0)
        let now = Date()
        DispatchQueue.main.async { self.currentLevel = level }
        if level > threshold {
            if eventStartTime == nil {
                eventStartTime = now
                peakLevelDuringEvent = peak
            } else {
                peakLevelDuringEvent = max(peakLevelDuringEvent, peak)
            }
            lastSoundTime = now
        } else {
            if let lastSound = lastSoundTime, let eventStart = eventStartTime {
                let silenceDuration = now.timeIntervalSince(lastSound)
                if silenceDuration > silenceGap {
                    let eventDuration = lastSound.timeIntervalSince(eventStart)
                    if eventDuration >= minEventDuration {
                        let event = DetectedEvent(startTime: eventStart, endTime: lastSound, peakLevel: peakLevelDuringEvent, eventType: classifyEvent(duration: eventDuration, peakLevel: peakLevelDuringEvent))
                        detectedEvents.append(event)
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
            do {
                try await exporter.export()
                if exporter.status == .completed {
                    audioEvents.append(AudioEvent(occurredAt: event.startTime, durationSeconds: Int(clipEnd - clipStart), eventType: event.eventType, clipURL: clipURL))
                }
            } catch { continue }
        }
        return audioEvents
    }
}
