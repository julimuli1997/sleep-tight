import Foundation

/// Rendering decisions use the entry's time, not the clock of the rendering process.
struct WidgetCopy {
    enum NightAge: Equatable {
        case none, today, yesterday, aged(Int), expired

        var dateWord: String? {
            switch self {
            case .none: nil
            case .today: "This morning"
            case .yesterday: "Last night"
            case .aged(let days): "\(days) days ago"
            case .expired: "No recent nights"
            }
        }

        var isFresh: Bool { self == .today || self == .yesterday }
        var isRecent: Bool { self != .none && self != .expired }
    }

    enum State: Equatable {
        case idle, armed(Date), waiting(Date), overdue, recording(Date?)
        case bridgeUnavailable, microphoneOff, startFailed, staleRecording
    }

    static let dash = "—"
    static let overdueMessage = "Armed night didn't start"
    static let liveStatus = "Session active"
    static let staleStatus = "Still recording?"
    /// Short phrases both widget families draw. Kept here so a wording fix reaches
    /// every face instead of one process or one family.
    static let openApp = "Open app"
    /// Non-action caption copy: the pill already owns the verb.
    static let opensApp = "Opens app"
    static let tapToOpen = "Tap to open"
    static let recordingWord = "Recording"
    static let armedForPrefix = "Armed for"
    static let noNightYet = "No night yet"
    static let noRecentNights = "No recent nights"
    static let waitingToStart = "Waiting to start"
    static let failureLifetime: TimeInterval = 10 * 60
    /// The app writes a heartbeat at this cadence; `heartbeatLifetime` is how long the
    /// tile tolerates no write before it asks "Still recording?". One constant each, so
    /// the writer and the reader cannot drift apart.
    static let heartbeatInterval: TimeInterval = 10 * 60
    static let heartbeatLifetime: TimeInterval = 30 * 60
    static let recordingLifetime: TimeInterval = 14 * 3600
    /// Timeline refresh cadence. The recorder's heartbeat is every 10 minutes; the tile
    /// asks for a reload well inside that, and the idle face only needs a few a day.
    static let recordingRefreshInterval: TimeInterval = 15 * 60
    static let idleRefreshInterval: TimeInterval = 6 * 3600

    let state: State
    let age: NightAge
    let seconds: Int?
    let score: Int?
    let sessionID: UUID?
    private let capability: WidgetCapability?
    private let date: Date
    private let started: Date?
    private let endedAt: Date?
    private let deadline: Date?
    private let calendar: Calendar

    init(_ snapshot: WidgetSnapshot, at date: Date, calendar: Calendar = .current, channelAvailable: Bool = true) {
        self.date = date
        self.calendar = calendar
        started = snapshot.startedAt
        endedAt = snapshot.lastNightEndedAt
        deadline = snapshot.recordingDeadline

        age = Self.nightAge(endedAt: snapshot.lastNightEndedAt, at: date, calendar: calendar)
        seconds = age.isRecent ? snapshot.lastNightSeconds : nil
        score = age.isRecent ? snapshot.lastNightScore : nil
        sessionID = snapshot.sessionID
        capability = snapshot.capability
        if !channelAvailable { state = .bridgeUnavailable; return }
        if snapshot.phase != .recording {
            if snapshot.capability?.microphone == .denied { state = .microphoneOff; return }
            if let failed = snapshot.lastStartFailureAt, date >= failed,
               date.timeIntervalSince(failed) < Self.failureLifetime { state = .startFailed; return }
        }
        switch snapshot.phase {
        case .idle: state = .idle
        case .recording:
            // A v1 snapshot without an ID can't safely stop any current recording.
            if snapshot.sessionID == nil
                || snapshot.recordingDeadline.map({ date >= $0 }) == true
                || snapshot.lastHeartbeatAt.map({ date.timeIntervalSince($0) > Self.heartbeatLifetime }) == true
                || snapshot.startedAt.map({ date.timeIntervalSince($0) > Self.recordingLifetime }) == true {
                state = .staleRecording
            } else {
                state = .recording(snapshot.startedAt.flatMap { $0 <= date ? $0 : nil })
            }
        case .armed:
            if let start = snapshot.armedStartsAt {
                if date < start { state = .armed(start) }
                else if date > start.addingTimeInterval(WidgetBridge.armedGrace) { state = .overdue }
                else { state = .waiting(start) }
            } else {
                state = .idle
            }
        }
    }

    static func nightAge(endedAt: Date?, at date: Date, calendar: Calendar) -> NightAge {
        guard let endedAt, endedAt <= date else { return .none }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: endedAt),
                                          to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return .today
        case 1: return .yesterday
        case 2...6: return .aged(days)
        default: return .expired
        }
    }

    static func entryDates(for snapshot: WidgetSnapshot, now: Date, calendar: Calendar = .current) -> [Date] {
        var transitions: [Date] = []
        switch snapshot.phase {
        case .armed:
            if let start = snapshot.armedStartsAt {
                transitions = [start.addingTimeInterval(1), start.addingTimeInterval(WidgetBridge.armedGrace + 1)]
            }
        case .recording:
            // Two scheduled moments, both without a reload. (1) The status word flips to
            // "Still recording?" exactly when the heartbeat ages out — and the heartbeats that
            // keep pushing it forward need no reload either: each `.after(15 min)` refresh
            // re-reads the store and moves this entry out again while the app is alive.
            if let beat = snapshot.lastHeartbeatAt, snapshot.sessionID != nil {
                transitions.append(beat.addingTimeInterval(heartbeatLifetime + 1))
            }
            // (2) The night's own cap: the bounded recording ends at its deadline, and the
            // tile must say so at that instant rather than wait for a reload.
            if let deadline = snapshot.recordingDeadline { transitions.append(deadline) }
        case .idle:
            if let midnight = calendar.dateInterval(of: .day, for: now)?.end {
                transitions.append(midnight.addingTimeInterval(1))
            }
        }
        if snapshot.phase != .recording, let failed = snapshot.lastStartFailureAt {
            transitions.append(failed.addingTimeInterval(failureLifetime))
        }
        return [now] + Array(Set(transitions.filter { $0 > now })).sorted()
    }

    static func nextRefresh(for snapshot: WidgetSnapshot, now: Date) -> Date {
        now.addingTimeInterval(snapshot.phase == .recording ? recordingRefreshInterval : idleRefreshInterval)
    }

    var duration: String? { seconds.map(WidgetSnapshot.durationLabel(seconds:)) }
    var wordlessDuration: String? { age.isFresh ? duration : nil }
    var circularIdleValue: String { (age.isFresh ? score.map(String.init) ?? duration : nil) ?? Self.dash }

    var scoreLine: String? {
        guard let score else { return age.isFresh ? "No score yet" : nil }
        return "Score \(score) · \(SleepScore.band(for: score).verdictWord)"
    }

    /// The last finished night's clock window, derived entirely from the snapshot and the
    /// entry's own calendar. The widget never asks the rendering process's locale what time
    /// it is: a tile rendered after midnight still speaks in the entry's time zone.
    var nightWindow: (start: Date, end: Date)? {
        guard age.isRecent, let seconds, let endedAt, endedAt <= date else { return nil }
        return (endedAt.addingTimeInterval(-TimeInterval(seconds)), endedAt)
    }

    /// The visible window label (`23:12 – 06:25`), formatted with the copy's calendar so a
    /// test can pin the time zone without a process-wide formatter.
    var nightWindowLabel: String? {
        guard let window = nightWindow else { return nil }
        return "\(clock(window.start)) – \(clock(window.end))"
    }

    /// The verdict band behind the medium tile's score ring and stat word. `nil` is "no
    /// score", never zero — the same refusal the rest of the widget uses.
    var scoreBand: SleepScore.Band? {
        guard let score else { return nil }
        return SleepScore.band(for: score)
    }

    /// The medium tile's stat column: a deadline outranks the start, because a bounded
    /// recording is the only one with something the user must wait for. A start in the
    /// future is never a `Started` clock: fall back to the deadline, else draw nothing.
    var statTime: (value: Date, label: String)? {
        guard nightIsRunning else { return nil }
        if let deadline { return (deadline, "Ends by") }
        if let started, started <= date { return (started, "Started") }
        return nil
    }

    /// The relative meta on an armed tile (`in 1 hr, 7 min`). Computed from the entry's
    /// date, so the string is stable for the life of the entry.
    var armedCountdown: String? {
        guard let start = armedDeadline else { return nil }
        let seconds = max(0, Int(start.timeIntervalSince(date)))
        if seconds == 0 { return "now" }
        let hours = seconds / 3600
        let minutes = seconds / 60 % 60
        switch (hours, minutes) {
        case (0, let minutes): return "in \(minutes) min"
        case (let hours, 0): return "in \(hours) hr"
        default: return "in \(hours) hr, \(minutes) min"
        }
    }

    /// The idle heading both families draw. `compact` is the small Home Screen tile, which
    /// says "Last night" where the wider faces can name the morning.
    func idleStatus(compact: Bool) -> String {
        switch age {
        case .none: Self.noNightYet
        case .today, .yesterday: compact ? "Last night" : (age.dateWord ?? "Last night")
        case .aged, .expired: age.dateWord ?? Self.noNightYet
        }
    }

    var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    /// A recording whose heartbeat aged out. It is still drawn as a *running* night: the doubt
    /// belongs in one word, not in a second composition that appears 30 minutes into the night
    /// without the user having done anything.
    var isStaleRecording: Bool { state == .staleRecording }

    /// The night is, or claims to be, running.
    var nightIsRunning: Bool { isRecording || isStaleRecording }

    /// Both running states are the same card. The only difference is `recordingStatus`.
    var rendersRecordingFrame: Bool { nightIsRunning }

    var recordingStatus: String { isStaleRecording ? Self.staleStatus : Self.liveStatus }

    /// What the tile counts up from, in every state that has a start. `nil` means "show the
    /// word `Recording` instead of a timer" — a start in the future is not an elapsed time.
    var runningStart: Date? {
        guard let started, started <= date else { return nil }
        switch state {
        case .recording, .staleRecording: return started
        default: return nil
        }
    }

    /// The Home Screen's recovery slots: one cause and one short verb phrase that fits the
    /// value slot. The accessory family keeps `recoveryCopy`'s longer sentence, which is a
    /// lock-screen line and has more room.
    var recoverySlots: (cause: String, sentence: String)? {
        switch state {
        case .bridgeUnavailable: ("Can't sync", "Reconnect")
        case .microphoneOff: ("Microphone off", "Turn it on")
        case .startFailed: ("Couldn't start", "Try again")
        case .overdue: (Self.overdueMessage, "Open to check")
        default: nil
        }
    }

    var opensSession: Bool { isRecording || state == .staleRecording }

    var armedDeadline: Date? {
        switch state {
        case .armed(let start), .waiting(let start): start
        default: nil
        }
    }

    var recoveryCopy: (title: String, detail: String)? {
        switch state {
        case .bridgeUnavailable: ("Can't sync", "Open Sleep Tight to reconnect")
        case .microphoneOff: ("Microphone off", "Turn it on in Sleep Tight")
        case .startFailed: ("Couldn't start", "Open to try again")
        case .staleRecording: ("Still recording?", "Open to check")
        case .overdue: (Self.overdueMessage, "Tap to open")
        default: nil
        }
    }

    enum StartAvailability: Equatable {
        case available, requiresNewerOS, microphoneRequired, liveActivityRequired, unavailable

        var detail: String? {
            switch self {
            case .requiresNewerOS: "Requires iOS 18 or later"
            case .microphoneRequired: "Allow microphone access"
            case .liveActivityRequired: "Enable Live Activities"
            // `.available` never reaches the caption (the pill starts in place), and
            // `.unavailable` is pre-empted by a recovery slot earlier in `captionSpec`.
            case .available, .unavailable: nil
            }
        }

        /// The same reason, short enough for the medium tile's 72 × 36 lower-left slot at
        /// 11 pt in two lines. The full `detail` stays in the card's accessibility label.
        var shortDetail: String? {
            switch self {
            case .requiresNewerOS: "iOS 18+ required"
            case .microphoneRequired: "Mic access off"
            case .liveActivityRequired: "Live Activities off"
            case .available, .unavailable: nil
            }
        }
    }

    func startAvailability(supportsBackground: Bool) -> StartAvailability {
        guard supportsBackground else { return .requiresNewerOS }
        guard state != .bridgeUnavailable else { return .unavailable }
        guard capability?.microphone == .granted else { return .microphoneRequired }
        guard capability?.startMode == .background, capability?.liveActivities == true else { return .liveActivityRequired }
        return recoveryCopy == nil && !isRecording ? .available : .unavailable
    }

    var isArmed: Bool {
        switch state {
        case .armed, .waiting: true
        default: false
        }
    }

    func accessibilityLabel(home: Bool, medium: Bool = false, circular: Bool = false, redacted: Bool) -> String {
        switch state {
        case .recording(let start):
            let recording = start.map { "Recording since \(clock($0))." }
            return "Sleep Tight. \(recording ?? "Recording.") Stop recording."
        case .armed(let start):
            if circular { return "Sleep Tight. Armed for \(clock(start)). Open Sleep Tight." }
            let countdown = spokenDuration(max(0, Int(start.timeIntervalSince(date))))
            return "Sleep Tight. Armed for \(clock(start)), in \(countdown). Open Sleep Tight."
        case .waiting:
            return "Sleep Tight. Waiting to start. Open Sleep Tight."
        case .overdue:
            return "Sleep Tight. \(Self.overdueMessage). Open Sleep Tight."
        case .bridgeUnavailable:
            return "Sleep Tight. The widget can't read the current state. Open Sleep Tight."
        case .microphoneOff:
            return "Sleep Tight. Microphone access is off. Open Sleep Tight to turn it on."
        case .startFailed:
            return "Sleep Tight. The recording couldn't start. Open Sleep Tight and start recording."
        case .staleRecording:
            return "Sleep Tight. The recording may have ended. Open Sleep Tight to check."
        case .idle:
            break
        }

        let action = home ? " Open Sleep Tight." : ""
        // The small tile draws the duration and never the score. The medium tile draws both,
        // so only it may speak the score and the night window; speaking either from the small
        // tile would describe pixels that are not there.
        let spokenScore = scoreBand.map { band in
            " Score \(score ?? 0), \(band.verdictWord)."
        }
        let spokenWindow = nightWindow.map {
            " Night window \(clock($0.start)) to \(clock($0.end))."
        }
        if medium, !redacted {
            let dateWord = age.dateWord ?? "No night recorded yet"
            let duration = seconds.map { ", \(spokenDuration($0))" } ?? ""
            let scorePhrase = spokenScore ?? " No score."
            let windowPhrase = spokenWindow ?? ""
            return "Sleep Tight. \(dateWord)\(duration).\(scorePhrase)\(windowPhrase)\(action)"
        }
        let accessoryScore = score.map { "\($0) of 100, \(SleepScore.band(for: $0).verdictWord)." }
        if !redacted, circular, age.isFresh, let accessoryScore {
            return "Sleep Tight. Sleep score \(accessoryScore)"
        }
        let dateWord = age.dateWord ?? "No night recorded yet"
        guard !redacted, let seconds, !circular || age.isFresh else {
            return "Sleep Tight. \(dateWord).\(action)"
        }
        let detail = home ? "" : accessoryScore.map { " Score \($0)" } ?? (circular ? "" : " No score.")
        return "Sleep Tight. \(dateWord), \(spokenDuration(seconds)).\(detail)\(action)"
    }

    /// The stale running card still attaches a Stop control. Speaking "Open Sleep Tight"
    /// from a destructive button names the wrong action; the recovery link keeps the
    /// `accessibilityLabel` wording above.
    var staleStopAccessibilityLabel: String {
        "Sleep Tight. The recording may have ended. Stop recording."
    }

    private func clock(_ date: Date) -> String {
        // A value-type style, not a new `DateFormatter` per VoiceOver call.
        date.formatted(
            Date.FormatStyle(date: .omitted, time: .shortened,
                             calendar: calendar, timeZone: calendar.timeZone)
                .locale(calendar.locale ?? .current)
        )
    }

    /// The same clock formatting the labels use, exposed for the view so a tile rendered
    /// in one time zone cannot borrow the process's.
    func timeLabel(_ date: Date) -> String { clock(date) }

    /// A fixed 24-hour `HH:mm` for the trailing stat. The 12-hour `h:mm a` form is nearly
    /// 90 pt at 20 pt and clips the 72 pt rail; `HH:mm` measures about 54 pt, so it stays
    /// inside the 0.9 floor. The calendar's zone still decides which hour is displayed.
    func statClock(_ date: Date) -> String {
        // `amPM: .omitted` alone still follows the locale's 12/24-hour cycle: en_US
        // renders 1:28 PM as `01:28`. A fixed 24-hour locale is what makes the rail
        // unambiguous; the calendar's zone still decides which hour is displayed.
        date.formatted(
            Date.FormatStyle(date: .omitted, time: .shortened,
                             calendar: calendar, timeZone: calendar.timeZone)
                .locale(Locale(identifier: "en_GB"))
                .hour(.twoDigits(amPM: .omitted))
                .minute(.twoDigits)
        )
    }

    private func spokenDuration(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = seconds / 60 % 60
        let parts = [(hours, "hour"), (minutes, "minute")].compactMap { count, unit in
            count > 0 ? "\(count) \(unit)\(count == 1 ? "" : "s")" : nil
        }
        return parts.isEmpty ? "less than a minute" : parts.joined(separator: " ")
    }
}