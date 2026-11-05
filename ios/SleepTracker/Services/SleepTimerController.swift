import Foundation

/// Counts down playback and fades it out before stopping.
///
/// Deadline-based, not decrement-based: the ticker only asks "how long until the
/// deadline", so a stalled main thread or a late timer callback cannot make the
/// timer drift. Ticks at 10 Hz purely for the fade and the UI; accuracy is a
/// property of the deadline, not of the tick rate.
@MainActor
final class SleepTimerController: ObservableObject {
    static let presets = [15, 30, 45, 60]

    @Published private(set) var remaining: TimeInterval = 0
    @Published private(set) var total: TimeInterval = 0
    @Published private(set) var isRunning = false
    @Published private(set) var isPaused = false
    /// Minutes of the running timer, nil when stopped.
    @Published private(set) var selectedMinutes: Int?

    /// Fade-out length. 30 s is long enough to be unnoticeable when dozing off
    /// and short enough that the last ten minutes are not spent getting quieter.
    var fadeDuration: TimeInterval = 30
    /// 0…1 amplitude factor for the player.
    var onFade: ((Double) -> Void)?
    /// Called once when the countdown reaches zero.
    var onExpire: (() -> Void)?

    private var ticker: DispatchSourceTimer?
    private var deadline: Date?
    private var pausedRemaining: TimeInterval?

    var progress: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, (total - remaining) / total))
    }

    var isFading: Bool {
        isRunning && remaining > 0 && remaining < fadeDuration
    }

    // MARK: - Control

    func start(minutes: Int) {
        cancel()
        let seconds = TimeInterval(minutes * 60)
        guard seconds > 0 else { return }
        total = seconds
        remaining = seconds
        selectedMinutes = minutes
        deadline = Date().addingTimeInterval(seconds)
        pausedRemaining = nil
        isRunning = true
        isPaused = false
        onFade?(1)
        startTicking()
    }

    func cancel() {
        ticker?.cancel()
        ticker = nil
        deadline = nil
        pausedRemaining = nil
        isRunning = false
        isPaused = false
        selectedMinutes = nil
        remaining = 0
        total = 0
        onFade?(1)
    }

    /// A call arrives: stop counting while nothing is playing, otherwise the
    /// timer would burn through the night's playback during a conversation.
    func pause() {
        guard isRunning, !isPaused else { return }
        isPaused = true
        pausedRemaining = remaining
        ticker?.cancel()
        ticker = nil
        deadline = nil
    }

    func resume() {
        guard isRunning, isPaused, let left = pausedRemaining else { return }
        isPaused = false
        pausedRemaining = nil
        deadline = Date().addingTimeInterval(left)
        startTicking()
    }

    // MARK: - Fade curve

    /// Amplitude factor for a given remaining time.
    ///
    /// `AVPlayer.volume` is linear in amplitude, but hearing is close to
    /// logarithmic, so a linear ramp sounds like it does nothing for 25 s and
    /// then vanishes. Squaring the fraction tracks loudness far better: at half
    /// the fade window the output is already 12 dB down, and the last second
    /// steps are tiny instead of a cliff.
    nonisolated static func volumeFactor(remaining: TimeInterval, fadeDuration: TimeInterval) -> Double {
        guard fadeDuration > 0 else { return remaining > 0 ? 1 : 0 }
        if remaining <= 0 { return 0 }
        if remaining >= fadeDuration { return 1 }
        let fraction = remaining / fadeDuration
        return fraction * fraction
    }

    // MARK: - Ticker

    private func startTicking() {
        ticker?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1, leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in
            Task { @MainActor in self?.tick() }
        }
        timer.resume()
        ticker = timer
    }

    private func tick() {
        guard isRunning, !isPaused, let deadline else { return }
        let left = deadline.timeIntervalSinceNow
        remaining = max(0, left)
        onFade?(Self.volumeFactor(remaining: remaining, fadeDuration: fadeDuration))

        if left <= 0 {
            ticker?.cancel()
            ticker = nil
            self.deadline = nil
            isRunning = false
            selectedMinutes = nil
            onExpire?()
        }
    }

    func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
