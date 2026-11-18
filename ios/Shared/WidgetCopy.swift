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
    }

    static let dash = "—"
    static let overdueMessage = "Armed night didn't start"
    static let refreshInterval: TimeInterval = 30 * 60

    let state: State
    let age: NightAge
    let seconds: Int?
    let score: Int?
    private let date: Date
    private let calendar: Calendar

    init(_ snapshot: WidgetSnapshot, at date: Date, calendar: Calendar = .current) {
        self.date = date
        self.calendar = calendar
        age = Self.nightAge(endedAt: snapshot.lastNightEndedAt, at: date, calendar: calendar)
        seconds = age.isRecent ? snapshot.lastNightSeconds : nil
        score = age.isRecent ? snapshot.lastNightScore : nil
        switch snapshot.phase {
        case .idle: state = .idle
        case .recording: state = .recording(snapshot.startedAt)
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

    static func entryDates(for snapshot: WidgetSnapshot, now: Date) -> [Date] {
        guard snapshot.phase == .armed, let start = snapshot.armedStartsAt else { return [now] }
        return [now] + [start.addingTimeInterval(1), start.addingTimeInterval(WidgetBridge.armedGrace + 1)]
            .filter { $0 > now }
    }

    var duration: String? { seconds.map(WidgetSnapshot.durationLabel(seconds:)) }
    var wordlessDuration: String? { age.isFresh ? duration : nil }
    var circularIdleValue: String { (age.isFresh ? score.map(String.init) ?? duration : nil) ?? Self.dash }

    var scoreLine: String? {
        guard let score else { return age.isFresh ? "No score yet" : nil }
        return "Score \(score) · \(SleepScore.band(for: score).verdictWord)"
    }

    var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    var isArmed: Bool {
        switch state {
        case .armed, .waiting: true
        default: false
        }
    }

    func accessibilityLabel(home: Bool, circular: Bool = false, redacted: Bool) -> String {
        switch state {
        case .recording(let start):
            let recording = !redacted && start != nil ? start.map { "Recording since \(clock($0))." } : nil
            return "Sleep Tight. \(recording ?? "Recording.") Stop recording."
        case .armed(let start):
            if circular { return "Sleep Tight. Armed for \(clock(start)). Start recording now." }
            let countdown = spokenDuration(max(0, Int(start.timeIntervalSince(date))))
            return "Sleep Tight. Armed for \(clock(start)), in \(countdown). Start recording now."
        case .waiting:
            return "Sleep Tight. Waiting to start. Start recording now."
        case .overdue:
            return "Sleep Tight. \(Self.overdueMessage). Open Sleep Tight."
        case .idle:
            break
        }

        let action = home ? " Start recording." : ""
        let scoreDetail = score.map { "\($0) of 100, \(SleepScore.band(for: $0).verdictWord)." }
        if !redacted, circular, age.isFresh, let scoreDetail {
            return "Sleep Tight. Sleep score \(scoreDetail)"
        }
        let dateWord = age.dateWord ?? "No night yet"
        guard !redacted, let seconds, !circular || age.isFresh else {
            return "Sleep Tight. \(dateWord).\(action)"
        }
        let detail = scoreDetail.map { " Score \($0)" } ?? (home || circular ? "" : " No score.")
        return "Sleep Tight. \(dateWord), \(spokenDuration(seconds)).\(detail)\(action)"
    }

    private func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.timeStyle = .short
        return formatter.string(from: date)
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