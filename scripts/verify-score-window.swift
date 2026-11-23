import Foundation

/// Proves the *inputs* the consistency term reads.
///
/// `SleepScore` measures the spread of the sleep midpoint over a window of nights, but
/// it never chooses that window — `InsightsStore` does, from the sessions the app holds
/// in memory. Everything that can be silently wrong about the number lives in that
/// choice: a window that also looks forward (a past night's score changing because a
/// later night was recorded), a test night treated as a routine, a fortnight-old night
/// counted as "last week", a midnight crossing turned into a 24-hour gap.
///
/// Framework-free like the score itself, so it runs without a simulator:
///
///     swiftc -parse-as-library -O -o /tmp/verify-window \
///       scripts/verify-score-window.swift \
///       ios/SleepTracker/Services/InsightsStore.swift \
///       ios/SleepTracker/Services/SleepScore.swift \
///       ios/SleepTracker/Services/SleepPhaseEstimator.swift \
///       ios/SleepTracker/Services/JSONFileStore.swift \
///       ios/SleepTracker/Services/AppPaths.swift \
///       ios/SleepTracker/Services/StableHash.swift \
///       ios/SleepTracker/Services/MorningNoteStore.swift \
///       ios/SleepTracker/Models/SleepSession.swift \
///       ios/SleepTracker/Models/SleepStage.swift \
///       ios/SleepTracker/Services/AudioFeatures.swift && /tmp/verify-window
@main
struct VerifyScoreWindow {
    static var checks = 0
    static var failures = 0
    static let hour: TimeInterval = 3600
    static let day: TimeInterval = 24 * 3600
    /// 2026-10-03 00:00 UTC — the same anchor the score harness uses.
    static let anchor = Date(timeIntervalSince1970: 1_791_000_000)
    static let utc = TimeZone(identifier: "UTC")!
    static let berlin = TimeZone(identifier: "Europe/Berlin")!

    static func check(_ label: String, _ condition: Bool, _ detail: String = "") {
        checks += 1
        if condition {
            print("PASS \(label)")
        } else {
            failures += 1
            print("FAIL \(label) \(detail)")
        }
    }

    /// A finished night of `hours`, starting at `start`.
    static func night(hours: Double, startingAt start: Date) -> SleepSession {
        SleepSession(
            startedAt: start,
            endedAt: start.addingTimeInterval(hours * hour),
            status: "stopped"
        )
    }

    static func main() {
        ordering()
        size()
        eligibility()
        lookback()
        midpoints()

        print("")
        if failures == 0 {
            print("\(checks)/\(checks) PASS")
        } else {
            print("\(failures) of \(checks) FAILED")
            exit(1)
        }
    }

    // MARK: - Which nights, in which order

    static func ordering() {
        // The night under test sits at day 0; two nights *after* it exist. They must not
        // enter the window: a night's score may never change because of a later night.
        let target = night(hours: 8, startingAt: anchor)
        let prior = [
            night(hours: 8, startingAt: anchor.addingTimeInterval(-1 * day)),
            night(hours: 7.5, startingAt: anchor.addingTimeInterval(-2 * day)),
            night(hours: 8.5, startingAt: anchor.addingTimeInterval(-3 * day)),
        ]
        let later = [
            night(hours: 8, startingAt: anchor.addingTimeInterval(1 * day)),
            night(hours: 8, startingAt: anchor.addingTimeInterval(2 * day)),
        ]
        let window = InsightsStore.consistencyWindow(for: target, history: prior + later + [target])
        check("the window starts with the night itself", window.first?.id == target.id)
        check("later nights are excluded", !window.contains { $0.startedAt > target.startedAt })
        check("prior nights are the newest first",
              window.dropFirst().map(\.id) == prior.map(\.id),
              "got \(window.dropFirst().map(\.id))")
        check("duplicates of the night are not counted twice",
              window.filter { $0.id == target.id }.count == 1)
    }

    static func size() {
        // Nine eligible nights before this one, seven slots: this night plus six.
        var history: [SleepSession] = []
        for index in 1...9 {
            history.append(night(hours: 8, startingAt: anchor.addingTimeInterval(-Double(index) * day)))
        }
        let target = night(hours: 8, startingAt: anchor)
        let window = InsightsStore.consistencyWindow(for: target, history: history + [target])
        check("the window is seven nights at most", window.count == 7, "got \(window.count)")
        check("the six nearest nights are the ones kept",
              window.dropFirst().map(\.startedAt) == history.prefix(6).map(\.startedAt))
    }

    // MARK: - What disqualifies a night

    static func eligibility() {
        let target = night(hours: 8, startingAt: anchor)
        let tooShort = night(hours: 0.5, startingAt: anchor.addingTimeInterval(-1 * day))
        let tooLong = night(hours: 20, startingAt: anchor.addingTimeInterval(-2 * day))
        let unfinished = SleepSession(
            startedAt: anchor.addingTimeInterval(-3 * day),
            endedAt: nil,
            status: "recording"
        )
        let good = night(hours: 7, startingAt: anchor.addingTimeInterval(-4 * day))
        let window = InsightsStore.consistencyWindow(
            for: target,
            history: [tooShort, tooLong, unfinished, good, target]
        )
        check("a half-hour recording is not a night of the routine", !window.contains { $0.id == tooShort.id })
        check("a twenty-hour recording is not a night of the routine", !window.contains { $0.id == tooLong.id })
        check("an unfinished night has no midpoint to offer", !window.contains { $0.id == unfinished.id })
        check("an ordinary night is admitted", window.contains { $0.id == good.id })
        check("a night that cannot be scored has no window at all",
              InsightsStore.consistencyWindow(for: unfinished, history: [good, unfinished]).isEmpty)
    }

    static func lookback() {
        let target = night(hours: 8, startingAt: anchor)
        let inside = night(hours: 8, startingAt: anchor.addingTimeInterval(-13 * day))
        let outside = night(hours: 8, startingAt: anchor.addingTimeInterval(-15 * day))
        let window = InsightsStore.consistencyWindow(for: target, history: [inside, outside, target])
        check("a night thirteen days back is still the same routine", window.contains { $0.id == inside.id })
        check("a night fifteen days back is not", !window.contains { $0.id == outside.id })
    }

    // MARK: - Midpoint as clock minutes

    static func midpoints() {
        // 23:00 → 07:00 is eight hours, so the midpoint is 03:00 → 180 minutes.
        let calendar = Calendar(identifier: .gregorian)
        var utcCalendar = calendar
        utcCalendar.timeZone = utc
        let start = utcCalendar.date(from: DateComponents(year: 2026, month: 10, day: 3, hour: 23))!
        let session = night(hours: 8, startingAt: start)
        let minutes = InsightsStore.midpointMinutes(of: session, timeZone: utc)
        check("midpoint of 23:00 → 07:00 is 03:00", minutes == 180, "got \(String(describing: minutes))")

        // The same absolute night, read in Berlin (UTC+2 in October), is 05:00 → 300.
        let berlinMinutes = InsightsStore.midpointMinutes(of: session, timeZone: berlin)
        check("the same night read in Berlin is 05:00",
              berlinMinutes == 300, "got \(String(describing: berlinMinutes))")

        // A night either side of midnight lands near the ends of the range, and both are
        // still minutes of day — the score's circular mean is what joins them.
        let late = night(hours: 8, startingAt: utcCalendar.date(from: DateComponents(year: 2026, month: 10, day: 4, hour: 21))!)
        let early = night(hours: 8, startingAt: utcCalendar.date(from: DateComponents(year: 2026, month: 10, day: 5, hour: 20, minute: 30))!)
        let lateMinutes = InsightsStore.midpointMinutes(of: late, timeZone: utc) ?? -1
        let earlyMinutes = InsightsStore.midpointMinutes(of: early, timeZone: utc) ?? -1
        check("both midnights land inside 0..<1440",
              (0..<1440).contains(Int(lateMinutes)) && (0..<1440).contains(Int(earlyMinutes)),
              "got \(lateMinutes) and \(earlyMinutes)")
        check("a 21:00 start has a 01:00 midpoint and a 20:30 start has a 00:30 one",
              lateMinutes == 60 && earlyMinutes == 30,
              "got \(lateMinutes) and \(earlyMinutes)")

        // An unfinished night has no midpoint, which is why it also has no window.
        let unfinished = SleepSession(startedAt: start, endedAt: nil, status: "recording")
        check("an unfinished night has no midpoint",
              InsightsStore.midpointMinutes(of: unfinished, timeZone: utc) == nil)

        // The score input is assembled from the window: one midpoint per admitted night,
        // in window order.
        let history = [
            night(hours: 8, startingAt: start.addingTimeInterval(-1 * day)),
            night(hours: 8, startingAt: start.addingTimeInterval(-2 * day)),
        ]
        let input = InsightsStore.scoreInput(
            for: session,
            summary: nil,
            history: history + [session],
            timeZone: utc
        )
        check("the input carries one midpoint per night in the window",
              input.midpointsOfDay == [180, 180, 180],
              "got \(input.midpointsOfDay)")
        check("the input keeps the session's own start and end",
              input.startedAt == session.startedAt && input.endedAt == session.endedAt)
    }
}
