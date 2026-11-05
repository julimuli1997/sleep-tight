import AVFoundation
import Foundation

/// One clip, one `AVPlayer`. Owns transport state and nothing else: the sleep
/// timer drives `setVolume`, the playback controller decides when to pause.
@MainActor
final class ClipPlayer: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var position: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var loadedEventID: UUID?
    /// 0.5×/1×/1.5×/2× — some users want to skim a snore, most want the truth.
    @Published var speed: Float = 1.0 {
        didSet { if isPlaying { player?.rate = speed } }
    }

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private let audioSession = AudioSessionController.shared

    /// Set when the user pressed play, cleared when they pressed pause. Used to
    /// tell "paused by a call" apart from "the user wanted silence".
    private(set) var wantsPlayback = false

    // MARK: - Loading

    func load(url: URL, eventID: UUID, autoplay: Bool) async {
        teardown()
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        self.player = player
        loadedEventID = eventID
        position = 0
        duration = 0
        errorMessage = nil

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let seconds = time.seconds.isFinite ? max(0, time.seconds) : 0
                self.position = seconds
                // Duration is indefinite until the asset is ready; pick it up here
                // instead of blocking a load with an async asset task.
                if self.duration == 0, let itemDuration = self.player?.currentItem?.duration,
                   itemDuration.isNumeric, itemDuration.seconds.isFinite {
                    self.duration = max(0, itemDuration.seconds)
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isPlaying = false
                self?.wantsPlayback = false
                self?.position = self?.duration ?? 0
                self?.audioSession.deactivate()
            }
        }

        if autoplay { await play() }
    }

    // MARK: - Transport

    func play() async {
        guard let player else { return }
        do {
            try await audioSession.beginPlayback()
        } catch {
            errorMessage = "Could not start playback: \(error.localizedDescription)"
            return
        }
        // A fade may have left the volume down; a fresh play starts at full.
        player.volume = 1
        player.rate = speed
        isPlaying = true
        wantsPlayback = true
    }

    func pause() {
        player?.pause()
        isPlaying = false
        wantsPlayback = false
    }

    /// Paused by the system (call, headphones out) — remember that the user did
    /// want audio, so a resume is legitimate.
    func pauseForInterruption() {
        player?.pause()
        isPlaying = false
    }

    func toggle() async {
        if isPlaying { pause() } else { await play() }
    }

    func seek(to seconds: TimeInterval, resume: Bool = true) {
        guard let player else { return }
        let clamped = max(0, min(duration > 0 ? duration : seconds, seconds))
        player.seek(
            to: CMTime(seconds: clamped, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
        position = clamped
        if resume, wantsPlayback, !isPlaying {
            Task { await play() }
        }
    }

    func skip(by seconds: TimeInterval) {
        seek(to: position + seconds, resume: isPlaying)
    }

    /// Sleep-timer hook. 0…1, applied straight to the player's amplitude.
    func setVolume(_ value: Float) {
        player?.volume = max(0, min(1, value))
    }

    // MARK: - Teardown

    func stop() {
        pause()
        player?.volume = 1
        audioSession.deactivate()
    }

    func teardown() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player?.pause()
        player = nil
        isPlaying = false
        wantsPlayback = false
        position = 0
        duration = 0
        loadedEventID = nil
    }

    func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
