import Foundation

/// When a night begins.
///
/// `.manual` is today's behaviour and the default: nothing is scheduled, nothing
/// is held open, the moon is the only trigger.
enum ArmingMode: String, CaseIterable, Codable {
    case manual
    case scheduled
}

/// Everything adjustable about arming, in one value type.
///
/// No timers, no AVFoundation, no notifications — so the arithmetic (which night,
/// which deadline, when does the safety net fire) is testable with the same
/// swiftc harness pattern as `EventEconomy`. Magic numbers must not leak into the
/// scheduler, the view and the notification service separately.
struct ArmingPolicy: Equatable, Codable {
    var mode: ArmingMode = .manual
    /// Local wall clock. "01:00" means tonight's 01:00, whatever the calendar says.
    var startHour: Int = 1
    var startMinute: Int = 0
    /// The recorder resumes this long before the deadline so the room can be
    /// measured. It equals the detector's calibration window on purpose: the
    /// calibration finishes exactly when capture opens.
    var calibrationLead: TimeInterval = 60
    /// How late the safety-net notification fires if capture never started.
    var safetyNetDelay: TimeInterval = 180

    static let `default` = ArmingPolicy()

    var isEnabled: Bool { mode == .scheduled }

    /// Next occurrence of the configured wall-clock time strictly after `now`.
    ///
    /// Calendar-based rather than "now + 24 h": a repeating offset drifts across a
    /// DST change, and a fixed interval timer cannot represent "tonight at 01:00"
    /// at all. Arming at 00:58 for 01:00 must give the same day, not tomorrow.
    func deadline(after now: Date, calendar: Calendar = .current) -> Date? {
        guard mode == .scheduled else { return nil }
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = min(max(startHour, 0), 23)
        components.minute = min(max(startMinute, 0), 59)
        components.second = 0
        guard let candidate = calendar.date(from: components) else { return nil }
        if candidate > now { return candidate }
        return calendar.date(byAdding: .day, value: 1, to: candidate)
    }

    /// When the recorder wakes up to measure the room.
    func calibrationStart(for deadline: Date) -> Date {
        deadline.addingTimeInterval(-max(calibrationLead, 0))
    }

    /// When the "it never started" notification fires.
    func safetyNetDate(for deadline: Date) -> Date {
        deadline.addingTimeInterval(max(safetyNetDelay, 0))
    }

    /// Normalised copy: a corrupted default, a 25th hour or a negative lead must
    /// not reach the scheduler.
    func clamped() -> ArmingPolicy {
        var copy = self
        copy.startHour = min(max(startHour, 0), 23)
        copy.startMinute = min(max(startMinute, 0), 59)
        copy.calibrationLead = min(max(calibrationLead, 0), 600)
        copy.safetyNetDelay = min(max(safetyNetDelay, 30), 3600)
        return copy
    }

    /// "01:00" for the UI.
    var startLabel: String {
        String(format: "%02d:%02d", min(max(startHour, 0), 23), min(max(startMinute, 0), 59))
    }
}

/// Where the policy lives: `UserDefaults`, not the Keychain (nothing secret) and
/// not the backend (arming is none of the server's business).
enum ArmingSettings {
    static let policyKey = "arming.policy"
    /// Operator kill switch. Set as a launch argument for a field test:
    /// `-arming.killSwitch YES`. Beats the user toggle, so a broken arming path can
    /// be disabled without shipping a UI change.
    static let killSwitchKey = "arming.killSwitch"
    /// Diagnostics for "last night was armed but never recorded".
    static let pendingDeadlineKey = "arming.pendingDeadline"
    /// Debug/operator affordance: `-arming.mode scheduled` (or `manual`) selects the
    /// mode for one launch without touching the stored policy. Handy for testing the
    /// armed UI on a device and for reproducing a support case.
    static let modeOverrideKey = "arming.mode"
    /// `-arming.autoArm YES` arms on launch instead of on a tap. Exists so the armed
    /// path can be exercised on a device without a human finger (and so a support
    /// case can be reproduced). Nobody passes this in normal use.
    static let autoArmKey = "arming.autoArm"

    static func load(_ defaults: UserDefaults = .standard) -> ArmingPolicy {
        if isKilled(defaults) {
            var off = ArmingPolicy.default
            off.mode = .manual
            return off
        }
        var policy: ArmingPolicy
        if let data = defaults.data(forKey: policyKey),
           let stored = try? JSONDecoder().decode(ArmingPolicy.self, from: data) {
            policy = stored.clamped()
        } else {
            policy = .default
        }
        if let raw = defaults.string(forKey: modeOverrideKey),
           let overridden = ArmingMode(rawValue: raw) {
            policy.mode = overridden
        }
        return policy.clamped()
    }

    static func save(_ policy: ArmingPolicy, _ defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(policy.clamped()) else { return }
        defaults.set(data, forKey: policyKey)
    }

    static func isKilled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: killSwitchKey)
    }
}
