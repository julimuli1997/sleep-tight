import Foundation

/// When a night begins. `.manual` is the free-run behaviour and the default.
enum ArmingMode: String, CaseIterable, Codable {
    case manual
    case scheduled
}

/// A recording window in local wall-clock terms.
///
/// `end` may be "before" `start` in clock terms — 23:00–07:00 is a normal night.
/// Resolution to real dates happens once, at arm time, so a DST change later in
/// the night cannot move anything.
struct NightWindow: Equatable, Codable {
    var startHour: Int = 1
    var startMinute: Int = 0
    var endHour: Int = 7
    var endMinute: Int = 0

    static let `default` = NightWindow()

    var startLabel: String { Self.label(startHour, startMinute) }
    var endLabel: String { Self.label(endHour, endMinute) }

    /// True when the window runs past midnight — the usual case for a night.
    var wrapsMidnight: Bool {
        (endHour, endMinute) <= (startHour, startMinute)
    }

    /// A window with identical start and end is not a night, it is a mistake.
    var isValid: Bool {
        (startHour, startMinute) != (endHour, endMinute)
    }

    /// Next occurrence of `start` strictly after `now`.
    func start(after now: Date, calendar: Calendar = .current) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = min(max(startHour, 0), 23)
        components.minute = min(max(startMinute, 0), 59)
        components.second = 0
        guard let candidate = calendar.date(from: components) else { return nil }
        if candidate > now { return candidate }
        return calendar.date(byAdding: .day, value: 1, to: candidate)
    }

    /// The hard stop belonging to `start`: same night when it wraps, same day
    /// otherwise. Built from `Calendar`, never from a duration, so "bis 07:00"
    /// stays 07:00 local across a DST change.
    func end(startingAt start: Date, calendar: Calendar = .current) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day], from: start)
        components.hour = min(max(endHour, 0), 23)
        components.minute = min(max(endMinute, 0), 59)
        components.second = 0
        guard let sameDay = calendar.date(from: components) else { return nil }
        return sameDay > start ? sameDay : calendar.date(byAdding: .day, value: 1, to: sameDay)
    }

    private static func label(_ hour: Int, _ minute: Int) -> String {
        String(format: "%02d:%02d", min(max(hour, 0), 23), min(max(minute, 0), 59))
    }
}

/// One night, resolved to absolute dates.
///
/// Handed to the scheduler once and never recomputed — that is what makes DST a
/// non-issue after arming, and why "start" and "end" cannot drift apart.
struct NightPlan: Equatable {
    let armedAt: Date
    let start: Date
    let end: Date
    let alarm: Date?
    let wake: Date
    let window: NightWindow
}

/// Everything adjustable about arming, in one value type: no timers, no
/// AVFoundation, no notifications, so the arithmetic is testable with a swiftc
/// harness instead of a device.
struct ArmingPolicy: Equatable, Codable {
    var mode: ArmingMode = .manual
    /// Monday–Friday and Saturday–Sunday are kept apart: a work night and a
    /// weekend night are not the same window.
    var weekdayWindow: NightWindow = .default
    var weekendWindow: NightWindow = .default
    var alarmEnabled: Bool = true
    /// Per product decision: the alarm rings before the hard stop, so the wake-up
    /// is still inside the recorded window.
    var alarmLeadMinutes: Int = 15
    /// The recorder wakes this long before the start so the room can be measured.
    /// It equals the detector's calibration window on purpose.
    var calibrationLead: TimeInterval = 60
    var safetyNetDelay: TimeInterval = 180

    static let `default` = ArmingPolicy()

    var isEnabled: Bool { mode == .scheduled }

    /// Saturday and Sunday use the weekend window. Decided by the night's *start*,
    /// not by the moment of arming: arming on Friday evening for Saturday 01:00 is
    /// a weekend night.
    func window(forStartOn date: Date, calendar: Calendar = .current) -> NightWindow {
        let weekday = calendar.component(.weekday, from: date)   // 1 = Sunday, 7 = Saturday
        let isWeekend = weekday == 1 || weekday == 7
        let window = isWeekend ? weekendWindow : weekdayWindow
        return window.isValid ? window : .default
    }

    /// Resolves the coming night into absolute dates. Called once, at arm time.
    func plan(after now: Date, calendar: Calendar = .current, alarmLead: TimeInterval? = nil) -> NightPlan? {
        guard isEnabled else { return nil }
        // Find the night first, then ask *that* night's weekday for its window.
        guard let probe = NightWindow.default.start(after: now, calendar: calendar) else { return nil }
        let window = window(forStartOn: probe, calendar: calendar)
        guard let start = window.start(after: now, calendar: calendar),
              let end = window.end(startingAt: start, calendar: calendar)
        else { return nil }
        return NightPlan(
            armedAt: now,
            start: start,
            end: end,
            alarm: alarmEnabled ? alarmDate(start: start, end: end, lead: alarmLead) : nil,
            wake: start.addingTimeInterval(-max(calibrationLead, 0)),
            window: window
        )
    }

    /// The alarm never fires before the start (a 00:30 alarm for a 01:00 night is
    /// nonsense) and never after the hard stop (the window must still be open).
    func alarmDate(start: Date, end: Date, lead: TimeInterval? = nil) -> Date? {
        let seconds = lead ?? Double(max(alarmLeadMinutes, 0)) * 60
        let candidate = end.addingTimeInterval(-max(seconds, 0))
        guard candidate > start, candidate < end else { return nil }
        return candidate
    }

    /// Normalised copy: corrupted values must not reach the scheduler.
    func clamped() -> ArmingPolicy {
        var copy = self
        copy.weekdayWindow = Self.clamp(weekdayWindow)
        copy.weekendWindow = Self.clamp(weekendWindow)
        copy.alarmLeadMinutes = min(max(alarmLeadMinutes, 0), 240)
        copy.calibrationLead = min(max(calibrationLead, 0), 600)
        copy.safetyNetDelay = min(max(safetyNetDelay, 30), 3600)
        return copy
    }

    private static func clamp(_ window: NightWindow) -> NightWindow {
        var copy = window
        copy.startHour = min(max(window.startHour, 0), 23)
        copy.startMinute = min(max(window.startMinute, 0), 59)
        copy.endHour = min(max(window.endHour, 0), 23)
        copy.endMinute = min(max(window.endMinute, 0), 59)
        return copy.isValid ? copy : .default
    }

    // MARK: - Codable, with a way out of the pre-window shape

    private enum CodingKeys: String, CodingKey {
        case mode, weekdayWindow, weekendWindow, alarmEnabled, alarmLeadMinutes
        case calibrationLead, safetyNetDelay
    }

    /// The shape from before windows existed. Kept separate so `Encodable` stays
    /// synthesised (its CodingKeys must map 1:1 to stored properties).
    private enum LegacyKeys: String, CodingKey {
        case startHour, startMinute
    }

    init() {}

    init(
        mode: ArmingMode,
        weekdayWindow: NightWindow = .default,
        weekendWindow: NightWindow = .default,
        alarmEnabled: Bool = true,
        alarmLeadMinutes: Int = 15,
        calibrationLead: TimeInterval = 60,
        safetyNetDelay: TimeInterval = 180
    ) {
        self.mode = mode
        self.weekdayWindow = weekdayWindow
        self.weekendWindow = weekendWindow
        self.alarmEnabled = alarmEnabled
        self.alarmLeadMinutes = alarmLeadMinutes
        self.calibrationLead = calibrationLead
        self.safetyNetDelay = safetyNetDelay
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mode = try container.decodeIfPresent(ArmingMode.self, forKey: .mode) ?? .manual
        calibrationLead = try container.decodeIfPresent(TimeInterval.self, forKey: .calibrationLead) ?? 60
        safetyNetDelay = try container.decodeIfPresent(TimeInterval.self, forKey: .safetyNetDelay) ?? 180
        alarmEnabled = try container.decodeIfPresent(Bool.self, forKey: .alarmEnabled) ?? true
        alarmLeadMinutes = try container.decodeIfPresent(Int.self, forKey: .alarmLeadMinutes) ?? 15
        if let weekday = try container.decodeIfPresent(NightWindow.self, forKey: .weekdayWindow),
           let weekend = try container.decodeIfPresent(NightWindow.self, forKey: .weekendWindow) {
            weekdayWindow = weekday
            weekendWindow = weekend
        } else {
            // Pre-window policy: one start time, no end. Keep the start and derive a
            // six-hour night from it rather than silently resetting to 01:00.
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            let hour = try legacy.decodeIfPresent(Int.self, forKey: .startHour) ?? 1
            let minute = try legacy.decodeIfPresent(Int.self, forKey: .startMinute) ?? 0
            let derived = NightWindow(startHour: hour, startMinute: minute,
                                      endHour: (hour + 6) % 24, endMinute: minute)
            weekdayWindow = derived
            weekendWindow = derived
        }
    }
}

/// Where the policy lives: `UserDefaults`, not the Keychain (nothing secret) and
/// not the backend (arming is none of the server's business).
enum ArmingSettings {
    static let policyKey = "arming.policy"
    /// Operator kill switch: `-arming.killSwitch YES`. Beats the user toggle, so a
    /// broken arming path can be disabled without shipping a UI change.
    static let killSwitchKey = "arming.killSwitch"
    /// Diagnostics for "last night was armed but never recorded".
    static let pendingDeadlineKey = "arming.pendingDeadline"
    /// `-arming.mode scheduled|manual` selects the mode for one launch.
    static let modeOverrideKey = "arming.mode"
    /// `-arming.autoArm YES` arms on launch instead of on a tap, so the armed path
    /// can be exercised without a finger (test and support only).
    static let autoArmKey = "arming.autoArm"
    /// `-arming.window 20:44-20:47` overrides both groups for one launch. It makes
    /// the whole arm → capture → hard-stop path testable in minutes instead of
    /// overnight (operator affordance, same family as the mode override).
    static let windowOverrideKey = "arming.window"
    /// `-arming.alarmLead 20` sets the alarm lead in **seconds** for one launch.
    /// The shortest honest test of "arm → alarm → early stop" is under two minutes
    /// with this, while the product keeps its minutes-based lead.
    static let alarmLeadOverrideKey = "arming.alarmLead"

    /// Seconds before the hard stop, or nil to use the policy's minutes.
    static var alarmLeadOverride: TimeInterval? {
        guard UserDefaults.standard.object(forKey: alarmLeadOverrideKey) != nil else { return nil }
        let seconds = UserDefaults.standard.double(forKey: alarmLeadOverrideKey)
        return seconds > 0 ? seconds : nil
    }

    static func load(_ defaults: UserDefaults = .standard) -> ArmingPolicy {
        if isKilled(defaults) {
            var off = ArmingPolicy()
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
        if let raw = defaults.string(forKey: windowOverrideKey),
           let window = parseWindow(raw) {
            policy.weekdayWindow = window
            policy.weekendWindow = window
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

    /// "23:30-07:00" → a window. Rejects anything that is not a valid night rather
    /// than guessing, so a typo falls back to the stored policy.
    static func parseWindow(_ raw: String) -> NightWindow? {
        let parts = raw.split(separator: "-")
        guard parts.count == 2,
              let start = parseClock(parts[0]),
              let end = parseClock(parts[1])
        else { return nil }
        let window = NightWindow(startHour: start.0, startMinute: start.1,
                                 endHour: end.0, endMinute: end.1)
        return window.isValid ? window : nil
    }

    private static func parseClock(_ raw: Substring) -> (Int, Int)? {
        let pieces = raw.split(separator: ":")
        guard pieces.count == 2,
              let hour = Int(pieces[0]), let minute = Int(pieces[1]),
              (0...23).contains(hour), (0...59).contains(minute)
        else { return nil }
        return (hour, minute)
    }
}
