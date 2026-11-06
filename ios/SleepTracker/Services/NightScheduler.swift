import Foundation
import OSLog

private let log = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "arming")

/// A night that has been armed but has not started yet.
final class ArmingHandle {
    let deadline: Date

    init(deadline: Date) {
        self.deadline = deadline
    }
}

/// The only thing `SleepSessionManager` knows about scheduling.
///
/// The whole auto-start feature hangs on this seam: with `ManualScheduler` the app
/// behaves exactly as it did before the feature existed — no timer, no held audio
/// session, no notification permission request. Everything else (policy, UI,
/// state) is wiring around this protocol.
@MainActor
protocol NightScheduler: AnyObject {
    var policy: ArmingPolicy { get }

    /// Arms a night.
    /// - Parameters:
    ///   - wake: called when the recorder should start measuring the room.
    ///   - start: called when capture opens.
    /// - Returns: a handle, or nil when the policy starts immediately (manual).
    func arm(now: Date, wake: @escaping @MainActor () -> Void, start: @escaping @MainActor () -> Void) -> ArmingHandle?
    func cancel(_ handle: ArmingHandle)
}

/// Today's behaviour, and the default: the tap *is* the start.
@MainActor
final class ManualScheduler: NightScheduler {
    let policy: ArmingPolicy

    init(policy: ArmingPolicy) {
        self.policy = policy
    }

    func arm(now: Date, wake: @escaping @MainActor () -> Void, start: @escaping @MainActor () -> Void) -> ArmingHandle? {
        start()
        return nil
    }

    func cancel(_ handle: ArmingHandle) {}
}

/// Arms a night on a wall-clock deadline.
///
/// One `DispatchSourceTimer` on the main queue, re-armed on every tick with an
/// interval derived from the remaining time: a fixed 1 s tick would wake the CPU
/// ~28 000 times overnight for nothing, and a single long timer cannot be trusted
/// across the app being descheduled. The deadline itself always comes from
/// `Calendar`, never from accumulated intervals.
///
/// Assumption behind the design (measured by the Phase 0 spike, not yet proven):
/// an armed night keeps the process alive because the audio session is active.
/// If that turns out to be false, the replacement is a different `NightScheduler`
/// implementation — `RecordAndDiscardScheduler` — not a change anywhere else.
@MainActor
final class DeadlineScheduler: NightScheduler {
    let policy: ArmingPolicy

    private var timer: DispatchSourceTimer?
    private var deadline: Date?
    private var wakeAt: Date?
    private var didWake = false
    private weak var handle: ArmingHandle?

    init(policy: ArmingPolicy) {
        self.policy = policy
    }

    func arm(now: Date, wake: @escaping @MainActor () -> Void, start: @escaping @MainActor () -> Void) -> ArmingHandle? {
        guard let deadline = policy.deadline(after: now) else {
            log.error("arming requested without a deadline — policy mode is \(self.policy.mode.rawValue, privacy: .public)")
            return nil
        }
        cancelCurrent()

        let handle = ArmingHandle(deadline: deadline)
        self.handle = handle
        self.deadline = deadline
        self.wakeAt = policy.calibrationStart(for: deadline)
        self.didWake = false
        log.notice("armed until \(deadline, privacy: .public)")

        let source = DispatchSource.makeTimerSource(queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let deadline = self.deadline else { return }
                let now = Date()
                if !self.didWake, let wakeAt = self.wakeAt, now >= wakeAt {
                    self.didWake = true
                    log.notice("calibration window open")
                    wake()
                }
                if now >= deadline {
                    log.notice("deadline reached — capture starting")
                    self.cancelCurrent()
                    start()
                    return
                }
                self.scheduleNextTick(from: now)
            }
        }
        // Cheap while far away, tight when it matters: at most 60 s between ticks,
        // and within the last two minutes every second.
        source.schedule(deadline: .now() + 1, repeating: nextInterval(remaining: deadline.timeIntervalSince(now)))
        source.resume()
        timer = source
        return handle
    }

    func cancel(_ handle: ArmingHandle) {
        guard self.handle === handle else { return }
        log.notice("disarmed before the deadline")
        cancelCurrent()
    }

    private func cancelCurrent() {
        timer?.cancel()
        timer = nil
        deadline = nil
        wakeAt = nil
        didWake = false
    }

    private func scheduleNextTick(from now: Date) {
        guard let timer, let deadline = deadline else { return }
        let interval = nextInterval(remaining: deadline.timeIntervalSince(now))
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(200))
    }

    private func nextInterval(remaining: TimeInterval) -> TimeInterval {
        if remaining <= 120 { return 1 }
        if remaining <= 900 { return 5 }
        return 60
    }
}

/// Single place that decides which implementation runs — the user toggle, the
/// operator kill switch and "feature deleted" all land here.
enum NightSchedulerFactory {
    @MainActor
    static func make(policy: ArmingPolicy, defaults: UserDefaults = .standard) -> NightScheduler {
        guard policy.isEnabled, !ArmingSettings.isKilled(defaults) else {
            return ManualScheduler(policy: policy)
        }
        return DeadlineScheduler(policy: policy)
    }
}
