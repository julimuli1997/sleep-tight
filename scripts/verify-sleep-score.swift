import Foundation

/// Proves the sleep score's arithmetic, its nil rows and its band table.
///
/// The score is the whole feature; a view can only render it. Everything that can
/// be wrong about it (a phase credited at the wrong share, a gap counted as sleep,
/// a missing summary scoring 0, a wall-clock subtraction on a DST night) is decided
/// here, in a file that runs in a second without a simulator:
///
///     swiftc -parse-as-library -O -o /tmp/verify-score \
///       scripts/verify-sleep-score.swift \
///       ios/SleepTracker/Services/SleepScore.swift \
///       ios/SleepTracker/Models/SleepStage.swift && /tmp/verify-score
///
/// Expected numbers are computed by hand from the formula in `docs/PLAN.md` §4, not
/// by re-implementing the formula here — a harness that recomputes the thing it
/// checks proves only that the code equals itself.
@main
struct VerifySleepScore {
    static var failures = 0
    static let hour: TimeInterval = 3600

    static func check(_ label: String, _ condition: Bool, _ detail: String = "") {
        if condition {
            print("PASS \(label)")
        } else {
            failures += 1
            print("FAIL \(label) \(detail)")
        }
    }

    static func checkScore(_ label: String, _ input: SleepScore.Input, _ expected: Int?) {
        let actual = SleepScore.score(input)
        check(label, actual == expected, "expected \(expected.map(String.init) ?? "nil"), got \(actual.map(String.init) ?? "nil")")
    }

    // MARK: - Synthetic nights

    /// Phase durations are shares of **covered** time, exactly how the estimator
    /// reports them. `light` takes the remainder so the durations add up.
    static func summary(
        coveredHours: Double,
        awake: Double,
        deep: Double,
        rem: Double,
        lowSignal: Bool = false
    ) -> SleepStageSummary {
        let covered = coveredHours * hour
        var durations: [String: TimeInterval] = [
            SleepPhase.awake.rawValue: covered * awake,
            SleepPhase.deep.rawValue: covered * deep,
            SleepPhase.rem.rawValue: covered * rem,
        ]
        durations[SleepPhase.light.rawValue] = max(
            0, covered - durations.values.reduce(0, +)
        )
        return SleepStageSummary(
            durations: durations,
            coveredSeconds: covered,
            gapSeconds: 0,
            averageConfidence: 0.6,
            usesPersonalBaseline: true,
            placementChanged: false,
            lowSignal: lowSignal,
            eventCounts: [:],
            burstCount: 12,
            longestDeepSeconds: 2 * hour
        )
    }

    /// A session of `sessionHours`, plus a summary that may cover less of it (a
    /// recording gap) — the two numbers are deliberately independent arguments.
    static func night(
        sessionHours: Double,
        coveredHours: Double? = nil,
        awake: Double = 0,
        deep: Double = 0,
        rem: Double = 0,
        lowSignal: Bool = false,
        start: Date = Date(timeIntervalSince1970: 1_791_000_000)
    ) -> SleepScore.Input {
        SleepScore.Input(
            startedAt: start,
            endedAt: start.addingTimeInterval(sessionHours * hour),
            summary: summary(
                coveredHours: coveredHours ?? sessionHours,
                awake: awake,
                deep: deep,
                rem: rem,
                lowSignal: lowSignal
            )
        )
    }

    // MARK: - Main

    static func main() {
        check("score version is 2 (round-2 presence table)", SleepScore.version == 2,
              "got \(SleepScore.version)")
        anchors()
        nilRows()
        weightsAndExclusions()
        coveredTimeNotSessionLength()
        bandTable()
        monotonicity()
        absoluteTime()
        noNaNOrOutOfRange()

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        if failures > 0 { exit(1) }
    }

    // MARK: - §4 anchors

    static func anchors() {
        // Anchor 1 — PLAN §4 lists 96, which is only the *duration* term: 8 h covered
        // with 4 % awake is 7.68 h of sleep → 96; continuity is 100 (4 % awake is
        // inside the tolerated 5 %) and phase credit is 100 (deep 18 % and REM 24 %
        // both sit inside their ideal bands). (40·96 + 30·100 + 30·100) / 100 = 98.4
        // → 98. Asserted as 98; the plan's 96 was an arithmetic slip, flagged by
        // quality-control and amended by the planner.
        checkScore(
            "anchor 1: 8 h covered, 4 % awake, deep 18 %, REM 24 % → 98",
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24),
            98
        )

        // Anchor 2 — 12 h fully covered clamps at 100 instead of scoring 120.
        checkScore(
            "anchor 2: 12 h fully covered, no awake → 100 (clamped, not 120)",
            night(sessionHours: 12, awake: 0, deep: 0.18, rem: 0.24),
            100
        )

        // Anchor 3 — 4 h: duration 50, continuity 100, phase balance
        // (0.5 + 0.2778)/2 = 38.9 → (2000 + 3000 + 1166.7)/100 = 61.67 → 62.
        checkScore(
            "anchor 3: 4 h covered, deep 5 %, REM 5 % → 62",
            night(sessionHours: 4, awake: 0, deep: 0.05, rem: 0.05),
            62
        )

        // Anchor 4 — low signal drops continuity *and* the phase term (round 2), so
        // the night scores on duration alone: 8 h covered, 4 % awake = 7.68 h asleep
        // → 96. Round 1 kept 30 free continuity points here and read 98.
        checkScore(
            "anchor 4: low-signal night, 8 h, 4 % awake → 96 (duration only)",
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24, lowSignal: true),
            96
        )

        // Anchor 5 — the round-1 defect this rules out: four hours under low signal
        // is 50 / Low. The old formula gave it (40·50 + 30·100)/70 = 71, "Good", for a
        // night half the length of the target.
        checkScore(
            "anchor 5: low-signal night, 4 h, no awake → 50, Low",
            night(sessionHours: 4, awake: 0, deep: 0, rem: 0, lowSignal: true),
            50
        )
        check("anchor 5 bands Low",
              SleepScore.score(night(sessionHours: 4, awake: 0, deep: 0, rem: 0, lowSignal: true))
                .map(SleepScore.band(for:)) == .low)

        // The pair that makes the rule visible: same four hours, same (absent) phases,
        // good signal → continuity is a real measurement and still counts → 71 / Good.
        checkScore(
            "good-signal 4 h without phases keeps its continuity → 71, Good",
            night(sessionHours: 4, awake: 0, deep: 0, rem: 0),
            71
        )

        // A night that claims no deep and no REM at all is excluded the same way:
        // (40·100 + 30·100)/70 = 100, not a fabricated phase penalty.
        checkScore(
            "no deep and no REM excludes the phase term → 100",
            night(sessionHours: 8, awake: 0, deep: 0, rem: 0),
            100
        )
    }

    // MARK: - §6 nil rows

    static func nilRows() {
        let started = Date(timeIntervalSince1970: 1_791_000_000)
        let ideal: SleepStageSummary = summary(coveredHours: 8, awake: 0.04, deep: 0.18, rem: 0.24)

        checkScore(
            "still recording (endedAt nil) → nil",
            SleepScore.Input(startedAt: started, endedAt: nil, summary: ideal),
            nil
        )
        checkScore(
            "zero-length session → nil",
            SleepScore.Input(startedAt: started, endedAt: started, summary: ideal),
            nil
        )
        checkScore(
            "negative session → nil",
            SleepScore.Input(
                startedAt: started,
                endedAt: started.addingTimeInterval(-hour),
                summary: ideal
            ),
            nil
        )
        checkScore(
            "no summary (no analysis) → nil",
            SleepScore.Input(startedAt: started, endedAt: started.addingTimeInterval(8 * hour), summary: nil),
            nil
        )
        checkScore(
            "covered time 0 → nil",
            SleepScore.Input(startedAt: started, endedAt: started.addingTimeInterval(8 * hour),
                             summary: summary(coveredHours: 0, awake: 0, deep: 0, rem: 0)),
            nil
        )
        checkScore(
            "negative covered time → nil",
            night(sessionHours: 8, coveredHours: -1, awake: 0, deep: 0.2, rem: 0.2),
            nil
        )

        // The coverage gate: more than half the night unknown means no claim. 49.9 %
        // is out, exactly 50 % is in (the rule is "below half").
        checkScore(
            "coverage 49.9 % → nil",
            night(sessionHours: 8, coveredHours: 3.99, awake: 0, deep: 0.18, rem: 0.24),
            nil
        )
        let halfCovered = SleepScore.score(
            night(sessionHours: 8, coveredHours: 4, awake: 0, deep: 0.18, rem: 0.24)
        )
        check("coverage exactly 50 % is scored", halfCovered != nil, "got nil")

        // Non-finite covered time is a corrupt summary, not a well-covered night.
        var nanCovered = ideal
        nanCovered.coveredSeconds = .nan
        checkScore(
            "covered time NaN → nil",
            SleepScore.Input(startedAt: started, endedAt: started.addingTimeInterval(8 * hour), summary: nanCovered),
            nil
        )
        var infiniteCovered = ideal
        infiniteCovered.coveredSeconds = .infinity
        checkScore(
            "covered time ∞ → nil",
            SleepScore.Input(startedAt: started, endedAt: started.addingTimeInterval(8 * hour), summary: infiniteCovered),
            nil
        )

        // A night with no components left at all: nothing survives to average.
        var allBroken = ideal
        allBroken.coveredSeconds = 8 * hour
        allBroken.durations[SleepPhase.awake.rawValue] = .nan
        allBroken.durations[SleepPhase.deep.rawValue] = .nan
        allBroken.durations[SleepPhase.rem.rawValue] = .nan
        checkScore(
            "every component non-finite → nil, never NaN",
            SleepScore.Input(startedAt: started, endedAt: started.addingTimeInterval(8 * hour), summary: allBroken),
            nil
        )
    }

    // MARK: - Component exclusion and renormalisation

    static func weightsAndExclusions() {
        // Only the awake duration is broken: duration and continuity drop out, the
        // phase term survives at full credit → 100, weighted over /30.
        var brokenAwake = summary(coveredHours: 8, awake: 0.04, deep: 0.18, rem: 0.24)
        brokenAwake.durations[SleepPhase.awake.rawValue] = .nan
        let started = Date(timeIntervalSince1970: 1_791_000_000)
        checkScore(
            "non-finite awake duration drops two components, phase term survives",
            SleepScore.Input(startedAt: started, endedAt: started.addingTimeInterval(8 * hour), summary: brokenAwake),
            100
        )

        // A bad night still produces a number — it is "low", not absent. 8 h, half
        // awake, no deep/REM credited: duration 50, continuity 0, phase excluded →
        // (2000 + 0)/70 = 28.57 → 29.
        checkScore(
            "half-awake night → 29, band low",
            night(sessionHours: 8, awake: 0.5, deep: 0, rem: 0),
            29
        )
    }

    // MARK: - Covered time, not session length

    static func coveredTimeNotSessionLength() {
        // 5.2 h covered inside an 8 h recording: duration 59.8 (4.784 h of sleep),
        // continuity 85 (8 % awake), phases at their ideal edges → 100.
        // (40·59.8 + 30·85 + 30·100)/100 = (2392 + 2550 + 3000)/100 = 79.42 → 79.
        checkScore(
            "gap night: fractions are of covered time → 79",
            night(sessionHours: 8, coveredHours: 5.2, awake: 0.08, deep: 0.25, rem: 0.30),
            79
        )

        // The same summary inside a 5.2 h session must give the same score: session
        // length only decides whether the coverage gate opens, never the arithmetic.
        checkScore(
            "same covered night in a shorter session scores the same → 79",
            night(sessionHours: 5.2, coveredHours: 5.2, awake: 0.08, deep: 0.25, rem: 0.30),
            79
        )
    }

    // MARK: - §5 band table

    static func bandTable() {
        let table: [(Int, SleepScore.Band)] = [
            (100, .excellent), (85, .excellent),
            (84, .good), (70, .good),
            (69, .fair), (55, .fair),
            (54, .low), (0, .low),
        ]
        for (value, expected) in table {
            check("band \(value) → \(expected.rawValue)",
                  SleepScore.band(for: value) == expected,
                  "got \(SleepScore.band(for: value).rawValue)")
        }

        // Total over the whole output range: no value falls into a gap.
        var seen = Set<SleepScore.Band>()
        var total = true
        for value in -5...120 {
            seen.insert(SleepScore.band(for: value))
            if value >= 0, value <= 100, SleepScore.band(for: value).rawValue.isEmpty {
                total = false
            }
        }
        check("band lookup is total and reaches all four bands",
              total && seen.count == SleepScore.Band.allCases.count,
              "bands seen: \(seen.count)")

        // The words are the contract's strings; colour is the view's business.
        check("verdict words are Excellent/Good/Fair/Low",
              SleepScore.Band.allCases.map(\.verdictWord) == ["Excellent", "Good", "Fair", "Low"],
              "got \(SleepScore.Band.allCases.map(\.verdictWord))")

        // The anchors land in the bands the contract expects.
        let anchor1 = SleepScore.score(night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24))
        check("anchor 1 bands Excellent",
              anchor1.map(SleepScore.band(for:)) == .excellent,
              "got \(String(describing: anchor1.map(SleepScore.band(for:))))")
        let anchor3 = SleepScore.score(night(sessionHours: 4, awake: 0, deep: 0.05, rem: 0.05))
        check("anchor 3 bands Fair",
              anchor3.map(SleepScore.band(for:)) == .fair,
              "got \(String(describing: anchor3.map(SleepScore.band(for:))))")
    }

    // MARK: - Monotonicity

    static func monotonicity() {
        // Longer sleep, everything else fixed, must never lower the score.
        var previous = -1
        var monotone = true
        for hours in stride(from: 1.0, through: 12.0, by: 0.5) {
            guard let value = SleepScore.score(
                night(sessionHours: hours, awake: 0.04, deep: 0.18, rem: 0.24)
            ) else {
                monotone = false
                break
            }
            if value < previous { monotone = false }
            previous = value
        }
        check("longer sleep never scores lower (1 h…12 h)", monotone)

        // And the plateau really is a plateau: 8 h and 12 h both read 100.
        let eight = SleepScore.score(night(sessionHours: 8, awake: 0, deep: 0.18, rem: 0.24))
        let twelve = SleepScore.score(night(sessionHours: 12, awake: 0, deep: 0.18, rem: 0.24))
        check("8 h and 12 h both plateau at 100", eight == 100 && twelve == 100,
              "8 h \(String(describing: eight)), 12 h \(String(describing: twelve))")
    }

    // MARK: - Absolute time (midnight, DST)

    static func absoluteTime() {
        // Fall-back night: 23:00 → 08:00 wall clock is nine absolute hours. Duration
        // must come from the elapsed interval, so this is 100, not the 98 an 8-hour
        // wall-clock subtraction would give.
        let fallBackStart = Date(timeIntervalSince1970: 1_793_000_000)
        let fallBack = SleepScore.Input(
            startedAt: fallBackStart,
            endedAt: fallBackStart.addingTimeInterval(9 * hour),
            summary: summary(coveredHours: 9, awake: 0.04, deep: 0.18, rem: 0.24)
        )
        checkScore("DST fall-back night scores its nine absolute hours → 100", fallBack, 100)

        // Two nights of identical absolute length, 24 h apart, are identical scores:
        // no calendar day, no wall clock, no bucketing anywhere in the formula.
        let twinStart = fallBackStart.addingTimeInterval(24 * hour)
        let twin = SleepScore.Input(
            startedAt: twinStart,
            endedAt: twinStart.addingTimeInterval(9 * hour),
            summary: summary(coveredHours: 9, awake: 0.04, deep: 0.18, rem: 0.24)
        )
        check("a night 24 h later with the same length has the same score",
              SleepScore.score(fallBack) == SleepScore.score(twin),
              "\(String(describing: SleepScore.score(fallBack))) vs \(String(describing: SleepScore.score(twin)))")

        // Midnight crossing changes nothing: 23:30 → 07:30 and 00:30 → 08:30 are the
        // same eight absolute hours, so they must score the same. `1_791_000_000` is
        // midnight UTC on 3 Oct 2026, so the offsets below are literal clock times.
        let midnight = 1_791_000_000.0
        let crossing = SleepScore.score(
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  start: Date(timeIntervalSince1970: midnight - 0.5 * hour))
        )
        let afterMidnight = SleepScore.score(
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  start: Date(timeIntervalSince1970: midnight + 0.5 * hour))
        )
        check("a midnight-crossing night equals its non-crossing twin",
              crossing == afterMidnight && crossing == 98,
              "\(String(describing: crossing)) vs \(String(describing: afterMidnight))")
    }

    // MARK: - Never NaN, never out of range

    static func noNaNOrOutOfRange() {
        var inRange = true
        var scored = 0
        var absent = 0
        let awakeOptions = [0.0, 0.05, 0.3, 0.6, 1.0]
        let deepOptions = [0.0, 0.1, 0.3, 0.5, 0.9]
        let remOptions = [0.0, 0.2, 0.5]
        let coveredOptions = [0.5, 4.0, 8.0, 12.0]
        let sessionOptions = [0.5, 8.0, 20.0]

        for awake in awakeOptions {
            for deep in deepOptions {
                for rem in remOptions {
                    for covered in coveredOptions {
                        for session in sessionOptions {
                            for lowSignal in [false, true] {
                                let input = night(
                                    sessionHours: session,
                                    coveredHours: covered,
                                    awake: awake,
                                    deep: deep,
                                    rem: rem,
                                    lowSignal: lowSignal
                                )
                                guard let value = SleepScore.score(input) else {
                                    absent += 1
                                    continue
                                }
                                scored += 1
                                if value < 0 || value > 100 { inRange = false }
                                _ = SleepScore.band(for: value)
                            }
                        }
                    }
                }
            }
        }
        check("every synthetic night is nil or in 0…100 (\(scored) scored, \(absent) absent)",
              inRange && scored > 0, "out of range: \(!inRange)")
    }
}
