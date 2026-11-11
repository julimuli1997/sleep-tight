import AVFoundation
import Combine
import Foundation
import OSLog

private let soundLog = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "soundPlayer")

/// Plays one sleep sound in a gapless loop.
///
/// **Why not `AVPlayer`.** `ClipPlayer` uses AVPlayer, which is right for inspecting a
/// 30 s clip and wrong for a loop: AVPlayer/AVPlayerLooper leave the encoder delay of an
/// AAC file in the seam, so a rain loop clicks once per pass. `AVAudioPlayerNode` with
/// `scheduleBuffer(…, options: .loops)` repeats the *decoded* buffer, which is seamless
/// by construction.
///
/// **Why it never touches `AVAudioSession`.** `AudioSessionController` is the single
/// owner; two objects calling `setCategory` is how you end up with a live microphone
/// indicator during playback. This player asks the controller and does nothing else.
///
/// **Why the sound stops when recording starts.** A continuous sound during capture
/// cannot be represented by the event economy: silence never comes, so one event stays
/// open for eight hours and the acoustic metrics describe the rain, not the sleeper. So
/// playback is refused while capturing, and an armed night fades the sound out before
/// the capture window opens.
@MainActor
final class SoundPlayer: ObservableObject {
    static let shared = SoundPlayer()

    /// "Fades out after an hour" is the product decision: long enough to fall asleep
    /// to, short enough that a night is never accidentally scored with rain on it.
    nonisolated static let defaultTimerMinutes = 60
    /// A new sound starts well below full volume — 3 a.m. at 100 % is how a feature
    /// gets deleted. The library remembers the value after the first adjustment.
    nonisolated static let fadeInDuration: TimeInterval = 5
    /// Longest buffer decoded into memory. Bigger files are truncated to this; a
    /// 12-hour file would otherwise mean ~7 GB of PCM.
    nonisolated static let maximumBufferSeconds: TimeInterval = 600

    enum SoundError: LocalizedError {
        case whileRecording
        case unplayable(String)

        var errorDescription: String? {
            switch self {
            case .whileRecording:
                return "Recording needs a quiet room, so the sound stops here. It comes back when the night is over."
            case .unplayable(let name):
                return "\(name) could not be played. The file may have been moved or damaged."
            }
        }
    }

    @Published private(set) var current: SleepSound?
    @Published private(set) var isPlaying = false
    @Published private(set) var errorMessage: String?
    /// Published so a screen can show "fading out" instead of a silent stop.
    @Published private(set) var isStopping = false

    /// The same countdown the clip player uses: deadline-based, quadratic fade, and a
    /// `fadeDuration` of 30 s that is unnoticeable when dozing off.
    let timer = SleepTimerController()

    /// 0…1, the user's chosen level for the current sound.
    private(set) var volume: Double = SleepSound.defaultVolume

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let audioSession = AudioSessionController.shared
    private var buffer: AVAudioPCMBuffer?
    private var bufferFormat: AVAudioFormat?
    private var fadeTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var wantsPlayback = false
    private var configurationObserver: NSObjectProtocol?
    private var isGraphConnected = false

    private init() {
        engine.attach(node)

        timer.onFade = { [weak self] factor in
            self?.applyVolume(factor: factor)
        }
        timer.onExpire = { [weak self] in
            guard let self else { return }
            soundLog.notice("sleep timer expired — stopping the sound")
            self.stop()
        }

        audioSession.$isInterrupted
            .removeDuplicates()
            .sink { [weak self] interrupted in
                guard let self else { return }
                if interrupted {
                    if self.isPlaying { self.node.pause(); self.isPlaying = false }
                    self.timer.pause()
                } else if self.wantsPlayback, self.audioSession.shouldResumeAfterInterruption {
                    Task { await self.resume() }
                }
            }
            .store(in: &cancellables)

        // Headphones pulled out or AirPlay dropped: the engine's graph is invalidated.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleConfigurationChange() }
        }
    }

    // MARK: - Transport

    /// Starts (or restarts) a sound. `minutes` is the fade-out deadline; nil keeps the
    /// sound running until the user stops it.
    func play(_ sound: SleepSound, url: URL, minutes: Int? = defaultTimerMinutes) async throws {
        guard audioSession.mode != .recording else { throw SoundError.whileRecording }

        let loaded: (AVAudioPCMBuffer, AVAudioFormat)
        do {
            loaded = try Self.loadBuffer(url: url, softenLoop: sound.softenLoop)
        } catch {
            soundLog.error("load failed for \(sound.filename, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw SoundError.unplayable(sound.title)
        }

        if current?.id != sound.id {
            stopFades()
            current = sound
            volume = sound.volume
        }

        do {
            try await audioSession.beginPlayback()
        } catch {
            throw error
        }

        buffer = loaded.0
        bufferFormat = loaded.1
        connectGraph(format: loaded.1)
        do {
            try engine.start()
        } catch {
            throw SoundError.unplayable(sound.title)
        }

        node.stop()
        node.volume = 0
        scheduleLoop(loaded.0)
        node.play()
        isPlaying = true
        wantsPlayback = true
        errorMessage = nil
        isStopping = false

        fadeIn()

        if let minutes, minutes > 0 {
            timer.start(minutes: minutes)
        } else {
            timer.cancel()
        }
        applyVolume(factor: timer.isRunning ? SleepTimerController.volumeFactor(
            remaining: timer.remaining, fadeDuration: timer.fadeDuration
        ) : 1)
        soundLog.notice("playing \(sound.title, privacy: .public) for \(minutes ?? 0, privacy: .public) min")
    }

    func pause() {
        node.pause()
        isPlaying = false
        wantsPlayback = false
        timer.pause()
    }

    func resume() async {
        guard let buffer, let bufferFormat else { return }
        guard audioSession.mode != .recording else {
            errorMessage = SoundError.whileRecording.errorDescription
            return
        }
        do {
            try await audioSession.beginPlayback()
            connectGraph(format: bufferFormat)
            if !engine.isRunning { try engine.start() }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        if !node.isPlaying {
            scheduleLoop(buffer)
            node.play()
        }
        isPlaying = true
        wantsPlayback = true
        timer.resume()
    }

    func toggle(_ sound: SleepSound, url: URL, minutes: Int? = defaultTimerMinutes) async {
        if current?.id == sound.id, isPlaying {
            pause()
        } else if current?.id == sound.id, wantsPlayback == false, buffer != nil {
            await resume()
        } else {
            do {
                try await play(sound, url: url, minutes: minutes)
            } catch {
                errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    /// Stops now, or fades out over `fadeOut` seconds when there is time for it.
    func stop(fadeOut: TimeInterval = 0) {
        stopFades()
        timer.cancel()

        guard fadeOut > 0, isPlaying else {
            finishStop()
            return
        }
        isStopping = true
        let steps = 40
        fadeTask = Task { [weak self] in
            for step in 0...steps {
                guard let self else { return }
                if Task.isCancelled { return }
                let factor = 1.0 - Double(step) / Double(steps)
                self.applyVolume(factor: factor)
                try? await Task.sleep(for: .seconds(fadeOut / Double(steps)))
            }
            self?.finishStop()
        }
    }

    /// Called by the session manager when a night is about to be captured. Fades out
    /// before the microphone starts writing evidence, so the payload never describes
    /// the rain.
    func stopForRecording(fadeOut seconds: TimeInterval = 45) {
        guard isPlaying || current != nil else { return }
        soundLog.notice("capture starting — fading the sound out over \(Int(seconds), privacy: .public)s")
        stop(fadeOut: seconds)
    }

    /// Hard stop, no fade: used when capture already began (late wake, missed plan).
    func stopImmediatelyForRecording() {
        guard isPlaying else { return }
        soundLog.notice("capture already running — stopping the sound immediately")
        stop()
    }

    private func finishStop() {
        node.stop()
        engine.stop()
        buffer = nil
        isPlaying = false
        wantsPlayback = false
        isStopping = false
        current = nil
        timer.cancel()
        audioSession.deactivate()
    }

    /// Schedules one buffer as an endless loop.
    ///
    /// Synchronous on purpose and kept out of the async methods: `AVAudioPlayerNode`
    /// grows an `async` overload of `scheduleBuffer`, which suspends until that buffer
    /// has finished playing — for `.loops` that is never. The completion-handler form is
    /// the right call, and this wrapper keeps the SDK from offering the wrong one.
    private func scheduleLoop(_ buffer: AVAudioPCMBuffer) {
        node.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
    }

    // MARK: - Volume

    func setVolume(_ value: Double) {
        volume = min(1, max(0, value))
        applyVolume(factor: timer.isRunning ? SleepTimerController.volumeFactor(
            remaining: timer.remaining, fadeDuration: timer.fadeDuration
        ) : 1)
    }

    private func applyVolume(factor: Double) {
        node.volume = Float(min(1, max(0, volume * factor)))
    }

    private func fadeIn() {
        fadeTask?.cancel()
        let steps = 25
        applyVolume(factor: 0)
        fadeTask = Task { [weak self] in
            for step in 1...steps {
                guard let self, !Task.isCancelled else { return }
                let factor = Double(step) / Double(steps)
                let timerFactor = self.timer.isRunning
                    ? SleepTimerController.volumeFactor(remaining: self.timer.remaining, fadeDuration: self.timer.fadeDuration)
                    : 1
                self.applyVolume(factor: factor * timerFactor)
                try? await Task.sleep(for: .seconds(Self.fadeInDuration / Double(steps)))
            }
        }
    }

    private func stopFades() {
        fadeTask?.cancel()
        fadeTask = nil
    }

    // MARK: - Engine plumbing

    private func connectGraph(format: AVAudioFormat) {
        guard !isGraphConnected || engine.isRunning == false else { return }
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
        isGraphConnected = true
    }

    private func handleConfigurationChange() {
        soundLog.notice("audio configuration changed — rebuilding the graph")
        isGraphConnected = false
        guard let buffer, let bufferFormat, wantsPlayback else {
            engine.stop()
            return
        }
        connectGraph(format: bufferFormat)
        do {
            try engine.start()
            scheduleLoop(buffer)
            node.play()
            isPlaying = true
        } catch {
            soundLog.error("engine restart failed: \(error.localizedDescription, privacy: .public)")
            errorMessage = "Playback stopped when the audio route changed."
            isPlaying = false
        }
    }

    // MARK: - Decoding

    /// Reads the file into one buffer, then (optionally) crossfades the tail into the
    /// head. The crossfade is what makes an imported rain recording loop without a
    /// click: its own end rarely matches its own beginning.
    private static func loadBuffer(url: URL, softenLoop: Bool) throws -> (AVAudioPCMBuffer, AVAudioFormat) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let totalFrames = AVAudioFrameCount(file.length)
        let cappedFrames = AVAudioFrameCount(min(
            Double(totalFrames),
            maximumBufferSeconds * format.sampleRate
        ))
        guard cappedFrames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cappedFrames) else {
            throw SoundError.unplayable(url.lastPathComponent)
        }
        try file.read(into: buffer, frameCount: cappedFrames)
        if softenLoop { crossfadeSeam(buffer) }
        return (buffer, format)
    }

    /// Blends the last `seam` frames into the first ones so the loop point is a
    /// crossfade instead of a discontinuity. Length stays the same: the seam frames are
    /// mixed, not removed, because `scheduleBuffer(.loops)` repeats the whole buffer.
    private static func crossfadeSeam(_ buffer: AVAudioPCMBuffer) {
        let frames = Int(buffer.frameLength)
        guard frames > 1, let channels = buffer.floatChannelData else { return }
        let seam = min(Int(buffer.format.sampleRate * 1.5), frames / 2)
        guard seam > 1 else { return }

        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = channels[channel]
            for index in 0..<seam {
                let head = samples[index]
                let tail = samples[frames - seam + index]
                // Equal-power crossfade: a linear one dips 3 dB in the middle and is
                // audible as a soft hole at every loop.
                let progress = Float(index) / Float(seam - 1)
                let fadeOut = cosf(progress * .pi / 2)
                let fadeIn = sinf(progress * .pi / 2)
                samples[index] = head * fadeIn + tail * fadeOut
                samples[frames - seam + index] = tail * fadeOut + head * fadeIn
            }
        }
    }
}
