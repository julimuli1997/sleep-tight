import Foundation
import OSLog

private let log = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "arming")

/// A night that has been armed but has not started yet.
final class ArmingHandle {
    let plan: NightPlan

    init(plan: NightPlan) {
        self.plan = plan
    }
}

/// The only thing `SleepSessionManager` knows about scheduling.
///
/// The whole auto-start feature hangs on this seam: with `ManualScheduler` the app
/// behaves exactly as it did before the feature existed — no timer, no held audio
/// session, no notification permission request.
@MainActor
protocol NightScheduler: AnyObject {
    /// Arms one night.
    /// - Parameters:
    ///   - wake: start measuring the room (start − calibration lead)
    ///   - start: capture opens
    ///   - hardStop: the window's end — the guarantee that a night cannot run on
    /// - Returns: a handle, or nil when the scheduler starts immediately (manual).
    @discardableResult
    func arm(
        _ plan: NightPlan,
        wake: @escaping @MainActor () -> Void,
        start: @escaping @MainActor () -> Void,
        hardStop: @escaping @MainActor () -> Void
    ) -> ArmingHandle?

    func cancel(_ handle: ArmingHandle)
}

/// Free-run, and the default: the tap *is* the start, there is no window.
@MainActor
final class ManualScheduler: NightScheduler {
    @discardableResult
    func arm(
        _ plan: NightPlan,
        wake: @escaping @MainActor () -> Void,
        start: @escaping @MainActor () -> Void,
        hardStop: @escaping @MainActor () -> Void
    ) -> ArmingHandle? {
        start()
        return nil
    }

    func cancel(_ handle: ArmingHandle) {}
}

/// Schedules one night on wall-clock milestones that were resolved at arm time.
///
/// One `DispatchSourceTimer` on the main queue, re-armed on every tick with an
/// interval derived from the *nearest pending* milestone: a fixed 1 s tick would
/// wake the CPU thousands of times overnight for nothing. The milestones come from
/// `Calendar` (see `NightPlan`), never from accumulated intervals, so a DST change
/// cannot move them.
///
/// Assumption behind the design (Phase 0 spike, not yet proven on device): an armed
/// night keeps the process alive because the audio session is active. If that is
/// false, the replacement is another `NightScheduler` implementation — a
/// `RecordAndDiscardScheduler` — and nothing else changes.
@MainActor
final class DeadlineScheduler: NightScheduler {
    private var timer: DispatchSourceTimer?
    private var plan: NightPlan?
    private weak var handle: ArmingHandle?
    private var didWake = false
    private var didStart = false
    private var didStop = false

    @discardableResult
    func arm(
        _ plan: NightPlan,
        wake: @escaping @MainActor () -> Void,
        start: @escaping @MainActor () -> Void,
        hardStop: @escaping @MainActor () -> Void
    ) -> ArmingHandle? {
        cancelCurrent()
        let handle = ArmingHandle(plan: plan)
        self.handle = handle
        self.plan = plan
        didWake = false
        didStart = false
        didStop = false
        log.notice("armed \(plan.start, privacy: .public) – \(plan.end, privacy: .public)")

        let source = DispatchSource.makeTimerSource(queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let plan = self.plan else { return }
                let now = Date()
                // Each milestone fires at most once, even if a tick is late: the
                // order is wake → start → hardStop, and the flags make it idempotent.
                if !self.didWake, now >= plan.wake {
                    self.didWake = true
                    log.notice("calibration window open")
                    wake()
                }
                if !self.didStart, now >= plan.start {
                    self.didStart = true
                    log.notice("capture window open")
                    start()
                }
                if !self.didStop, now >= plan.end {
                    self.didStop = true
                    log.notice("hard stop reached")
                    self.cancelCurrent()
                    hardStop()
                    return
                }
                self.scheduleNextTick(from: now)
            }
        }
        source.schedule(deadline: .now() + 1, repeating: nextInterval(from: Date(), plan: plan))
        source.resume()
        timer = source
        return handle
    }

    func cancel(_ handle: ArmingHandle) {
        guard self.handle === handle else { return }
        log.notice("disarmed before the window ran its course")
        cancelCurrent()
    }

    private func cancelCurrent() {
        timer?.cancel()
        timer = nil
        plan = nil
    }

    private func scheduleNextTick(from now: Date) {
        guard let timer, let plan else { return }
        let interval = nextInterval(from: now, plan: plan)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(200))
    }

    /// Cheap while far away, tight when it matters. The nearest *pending* milestone
    /// decides, so after the start the next one is the hard stop, not the start.
    private func nextInterval(from now: Date, plan: NightPlan) -> TimeInterval {
        var pending: [TimeInterval] = []
        if !didWake { pending.append(plan.wake.timeIntervalSince(now)) }
        if !didStart { pending.append(plan.start.timeIntervalSince(now)) }
        if !didStop { pending.append(plan.end.timeIntervalSince(now)) }
        guard let remaining = pending.min() else { return 60 }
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
            return ManualScheduler()
        }
        return DeadlineScheduler()
    }
}
