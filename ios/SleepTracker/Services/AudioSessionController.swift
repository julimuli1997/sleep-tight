import AVFoundation
import Combine
import Foundation

/// The single owner of `AVAudioSession`.
///
/// Recording and playback must not each set the category: two owners is how you
/// end up in `.playAndRecord` all night, with a live mic indicator and playback
/// that dies when a view disappears. Every transition goes through here, and
/// `deactivate()` is the only way out — with `.notifyOthersOnDeactivation` so a
/// paused audiobook or a call comes back.
///
/// Interruption state is published rather than delivered through callbacks:
/// more than one object needs to react (player pauses, timer stops counting,
/// the detector ignores garbage levels), and a single closure slot would let
/// the last subscriber silently win.
@MainActor
final class AudioSessionController: ObservableObject {
    static let shared = AudioSessionController()

    enum Mode: String {
        case idle
        case recording
        case playback
    }

    @Published private(set) var mode: Mode = .idle
    /// True between `.began` and `.ended` of a system interruption (call, alarm).
    @Published private(set) var isInterrupted = false
    /// Whether the system said it is safe to resume after the interruption.
    @Published private(set) var shouldResumeAfterInterruption = false

    private let session = AVAudioSession.sharedInstance()

    private init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: session
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: session
        )
    }

    // MARK: - Transitions

    /// Recording keeps the original options: mixing lets an alarm through, and
    /// ducking keeps it audible instead of silencing it for eight hours.
    func beginRecording() throws {
        if mode == .playback { deactivate() }
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.mixWithOthers, .allowAirPlay, .duckOthers]
        )
        try session.setActive(true)
        mode = .recording
    }

    /// Replay is exclusive `.playback`: at night the recording should not fight
    /// with whatever else is playing, and `.spokenAudio` keeps the route sane
    /// (speaker, not the earpiece the last call left behind).
    func beginPlayback() throws {
        // Never steal the session from an in-flight recording.
        guard mode != .recording else { return }
        try session.setCategory(.playback, mode: .spokenAudio, options: [])
        try session.setActive(true)
        mode = .playback
    }

    func deactivate() {
        guard mode != .idle else { return }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        mode = .idle
        isInterrupted = false
        shouldResumeAfterInterruption = false
    }

    // MARK: - Notifications

    @objc private func handleInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw)
        else { return }

        Task { @MainActor in
            switch type {
            case .began:
                isInterrupted = true
                shouldResumeAfterInterruption = false
            case .ended:
                let rawOptions = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                // Publish the resume hint BEFORE clearing the flag: subscribers
                // react to `isInterrupted` and would otherwise read a stale value.
                shouldResumeAfterInterruption = AVAudioSession
                    .InterruptionOptions(rawValue: rawOptions)
                    .contains(.shouldResume)
                isInterrupted = false
            @unknown default:
                isInterrupted = false
            }
        }
    }

    /// Headphones pulled out: keep playing through the speaker at night is the
    /// wrong default, so this is treated as an interruption that must not resume.
    @objc private func handleRouteChange(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
              reason == .oldDeviceUnavailable
        else { return }

        Task { @MainActor in
            isInterrupted = true
            shouldResumeAfterInterruption = false
            // No matching .ended for route changes; clear it on the next play.
            try? await Task.sleep(nanoseconds: 250_000_000)
            if self.shouldResumeAfterInterruption == false, self.isInterrupted {
                self.isInterrupted = false
            }
        }
    }
}
