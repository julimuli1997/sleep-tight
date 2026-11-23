import Foundation

/// Proves the sleep score's arithmetic, its nil rows, its component table and its
/// band table.
///
/// v3 (`SleepScore.version == 3`) is `allowance × quality`:
///
///     allowance = 100 × min(1, sleepSeconds / 8 h)
///     quality   = Σ(weight × credit) / Σ weight     over the surviving components
///     score     = round(allowance × quality)
///
/// The score is the whole feature; a view can only render it. Everything that can be
/// wrong about it (a phase credited at the wrong share, a gap counted as sleep, a
/// missing episode count read as a perfect night, a wall-clock subtraction on a DST
/// night, a four-hour night outvoting its own length) is decided here, in a file that
/// runs in a second without a simulator:
///
///     swiftc -parse-as-library -O -o /tmp/verify-score \
///       scripts/verify-sleep-score.swift \
///       ios/SleepTracker/Services/SleepScore.swift \
///       ios/SleepTracker/Models/SleepStage.swift && /tmp/verify-score
///
/// Expected numbers come from the formula in `docs/sleep-score.md` and were computed
/// with an independent reference implementation — not by re-implementing the formula
/// here. A harness that recomputes the thing it checks proves only that the code
/// equals itself.
@main
struct VerifySleepScore {
    static var failures = 0
    static let hour: TimeInterval = 3600
    static let steady: [Double] = [185, 180, 190]        // 03:05, 03:00, 03:10
    static let wide: [Double] = [120, 300, 180]          // 02:00, 05:00, 03:00
    static let nearMidnight: [Double] = [1435, 5, 1430]  // 23:55, 00:05, 23:50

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
        lowSignal: Bool = false,
        episodes: Int? = nil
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
            longestDeepSeconds: 2 * hour,
            awakeEpisodes: episodes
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
        episodes: Int? = nil,
        midpoints: [Double] = [],
        selfReport: NightSelfReport? = nil,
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
                lowSignal: lowSignal,
                episodes: episodes
            ),
            midpointsOfDay: midpoints,
            selfReport: selfReport
        )
    }

    // MARK: - Main

    static func main() {
        check("score version is 3 (allowance × quality)", SleepScore.version == 3,
              "got \(SleepScore.version)")
        check("the credibility floor is fifteen minutes of measured sleep",
              SleepScore.minimumSleepSeconds == 15 * 60,
              "got \(SleepScore.minimumSleepSeconds)")
        anchors()
        nilRows()
        credibilityFloor()
        componentTable()
        coveredTimeNotSessionLength()
        bandTable()
        monotonicity()
        absoluteTime()
        noNaNOrOutOfRange()
        scoreEqualsBreakdown()

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        if failures > 0 { exit(1) }
    }

    // MARK: - doc anchors

    static func anchors() {
        // Anchor 1 — 8 h covered, 4 % awake, deep 18 %, REM 24 %, three wake bouts,
        // steady midpoints. Every component is at full credit, so the night scores its
        // allowance: 7.68 h / 8 h = 96. v2 read 98 here, because duration was one of
        // three averaged terms instead of the ceiling.
        checkScore(
            "anchor 1: ideal 8 h night → 96 (its allowance, all credits 100)",
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  episodes: 3, midpoints: steady),
            96
        )

        // Anchor 2 — 12 h fully covered: the allowance clamps at 100 instead of 120.
        checkScore(
            "anchor 2: 12 h fully covered, no awake → 100 (clamped, not 120)",
            night(sessionHours: 12, awake: 0, deep: 0.18, rem: 0.24,
                  episodes: 0, midpoints: steady),
            100
        )

        // Anchor 3 — 4 h with poor phases: allowance 50, quality 85.9 (efficiency 100,
        // fragmentation 100, phases 38.9, consistency 100) → 42.95 → 43. The point of
        // the multiplication: four hours cannot borrow its way to `Good`.
        checkScore(
            "anchor 3: 4 h covered, deep 5 %, REM 5 % → 43, Low",
            night(sessionHours: 4, awake: 0, deep: 0.05, rem: 0.05,
                  episodes: 1, midpoints: steady),
            43
        )

        // Anchor 4 — low signal: efficiency, fragmentation and phases are all excluded
        // (the estimator sees neither wake-ups nor cycles), consistency survives, so
        // quality is 1 and the night scores its 7.68 h allowance.
        checkScore(
            "anchor 4: low-signal 8 h night → 96 (allowance; only consistency left)",
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  lowSignal: true, episodes: 3, midpoints: steady),
            96
        )

        // Anchor 5 — the round-1 defect this rules out: four hours under low signal is
        // 50, Low. v1 gave it (40·50 + 30·100)/70 = 71, "Good", for a night half the
        // length of the target.
        checkScore(
            "anchor 5: low-signal 4 h night → 50, Low",
            night(sessionHours: 4, lowSignal: true, midpoints: steady),
            50
        )
        check("anchor 5 bands Low",
              SleepScore.score(night(sessionHours: 4, lowSignal: true, midpoints: steady))
                .map(SleepScore.band(for:)) == .low)

        // Anchor 6 — the v2 falsification (`docs/PLAN.md` §8.1), now closed: four hours
        // with a good signal and no phase claims read 71 · Good, because duration and
        // continuity were averaged. It scores its allowance, 50.
        checkScore(
            "anchor 6: good-signal 4 h without phases → 50, Low (v2: 71 · Good)",
            night(sessionHours: 4, awake: 0, episodes: 0, midpoints: steady),
            50
        )

        // A night that claims no deep and no REM is excluded the same way: efficiency,
        // fragmentation and consistency are all perfect, so 8 h scores 100.
        checkScore(
            "no deep and no REM excludes the phase term → 100",
            night(sessionHours: 8, awake: 0, episodes: 0, midpoints: steady),
            100
        )

        // A full-length night is still pulled down by its quality: 8 h covered with a
        // third of it awake is 5.6 h of sleep (allowance 70) and quality 77.8
        // (efficiency 33.3, fragmentation 92.9, phases 100, consistency 100)
        // → 54.49 → 54. v2 read 58; either way `Fair`, never `Good`.
        checkScore(
            "8 h covered, 30 % awake → 54, Fair",
            night(sessionHours: 8, awake: 0.30, deep: 0.18, rem: 0.24,
                  episodes: 6, midpoints: steady),
            54
        )
        // A short night inside a long recording still reads on its measured sleep: 4 h
        // covered in an 8 h session is the coverage gate meeting at exactly 50 %, and
        // the score is its 4 h allowance — 50 · 0.9835 = 49.18 → 49, because three
        // wake bouts in four hours is 0.75/h (fragmentation 92.86, the only term below
        // full credit).
        checkScore(
            "4 h covered inside an 8 h session → 49 (gate exactly met)",
            night(sessionHours: 8, coveredHours: 4, awake: 0, deep: 0.18, rem: 0.24,
                  episodes: 3, midpoints: steady),
            49
        )
    }

    // MARK: - nil rows

    static func nilRows() {
        let started = Date(timeIntervalSince1970: 1_791_000_000)
        let ideal: SleepStageSummary = summary(coveredHours: 8, awake: 0.04, deep: 0.18,
                                              rem: 0.24, episodes: 3)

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
            night(sessionHours: 8, coveredHours: 4, awake: 0, deep: 0.18, rem: 0.24,
                  episodes: 3, midpoints: steady)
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

        // A non-finite awake duration makes the slept time uncomputable, and slept time
        // is now the allowance — so there is no honest number left. v2 could still
        // average the remaining terms; v3 cannot, and says so instead of guessing.
        var brokenAwake = ideal
        brokenAwake.durations[SleepPhase.awake.rawValue] = .nan
        checkScore(
            "non-finite awake duration → nil (the allowance is uncomputable)",
            SleepScore.Input(startedAt: started, endedAt: started.addingTimeInterval(8 * hour), summary: brokenAwake),
            nil
        )

        // Corrupt phase shares are a component that drops out, not the whole night:
        // with the phase term gone the remaining three still average to 1 → 96.
        var brokenPhases = ideal
        brokenPhases.durations[SleepPhase.deep.rawValue] = .nan
        brokenPhases.durations[SleepPhase.rem.rawValue] = .nan
        checkScore(
            "non-finite phase shares drop the phase term only → 96",
            SleepScore.Input(startedAt: started, endedAt: started.addingTimeInterval(8 * hour), summary: brokenPhases),
            96
        )

        // Every component gone except the allowance: still a number, because the
        // night's length is intact and measurable. Quality is 1 by the "nothing but
        // length survived" rule.
        var noComponents = ideal
        noComponents.durations[SleepPhase.deep.rawValue] = .nan
        noComponents.durations[SleepPhase.rem.rawValue] = .nan
        noComponents.awakeEpisodes = nil
        noComponents.lowSignal = true
        checkScore(
            "only the allowance survives → graded on length alone → 96",
            SleepScore.Input(startedAt: started, endedAt: started.addingTimeInterval(8 * hour),
                             summary: noComponents),
            96
        )
    }

    // MARK: - Credibility floor

    static func credibilityFloor() {
        // 14.9 minutes of sleep is not a night: no number, rather than the 60 · Fair
        // v2 handed a 60-second recording.
        checkScore(
            "14.9 min of sleep → nil",
            night(sessionHours: 0.2483, awake: 0, episodes: 0, midpoints: steady),
            nil
        )
        // Exactly at the floor it is scored — the rule is "below the floor" — and the
        // allowance already says what fifteen minutes is worth: 0.25 h / 8 h → 3.125.
        checkScore(
            "15 min of sleep is scored (allowance 3.125) → 3, Low",
            night(sessionHours: 0.25, awake: 0, episodes: 0, midpoints: steady),
            3
        )
        // A half-hour nap is a number, and an honest one: allowance 6.25 with a perfect
        // quality → 6, not the 57 an additive draft of v3 produced.
        checkScore(
            "30 min nap → 6, Low",
            night(sessionHours: 0.5, awake: 0, deep: 0.2, rem: 0.2,
                  episodes: 0, midpoints: steady),
            6
        )
        // Ninety minutes of clean sleep is an allowance problem, not a quality one:
        // 18.375 → 18.
        checkScore(
            "1.5 h clean night → 18, Low",
            night(sessionHours: 1.5, awake: 0.02, deep: 0.12, rem: 0.15,
                  episodes: 0, midpoints: steady),
            18
        )
    }

    // MARK: - Component table

    static func componentTable() {
        let ideal = night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                          episodes: 3, midpoints: steady)
        let breakdown = SleepScore.breakdown(ideal)
        check("ideal 8 h night has a breakdown", breakdown != nil, "got nil")
        guard let breakdown else { return }

        check("allowance is 96 for 7.68 h of sleep",
              abs(breakdown.allowance - 96) < 1e-9,
              "got \(breakdown.allowance)")
        check("quality is 1.0 when every credit is full",
              abs(breakdown.quality - 1) < 1e-9,
              "got \(breakdown.quality)")
        check("four components survive on an ideal night",
              breakdown.parts.map(\.component) == [.efficiency, .fragmentation, .phases, .consistency],
              "got \(breakdown.parts.map(\.component))")
        check("weights are 20 / 15 / 15 / 15",
              breakdown.parts.map(\.weight) == [20, 15, 15, 15],
              "got \(breakdown.parts.map(\.weight))")
        check("every credit is full",
              breakdown.parts.allSatisfy { abs($0.credit - 1) < 1e-9 },
              "got \(breakdown.parts.map(\.credit))")
        check("the score is the rounded product of allowance and quality",
              breakdown.score == Int((breakdown.allowance * breakdown.quality).rounded()),
              "got \(breakdown.score)")

        // Low signal: only consistency is left — efficiency, fragmentation and phases
        // are absences, not perfections.
        let lowSignal = SleepScore.breakdown(
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  lowSignal: true, episodes: 3, midpoints: steady)
        )
        check("low signal keeps only the consistency term",
              lowSignal?.parts.map(\.component) == [.consistency],
              "got \(String(describing: lowSignal?.parts.map(\.component)))")

        // No episode count (a v2 cache, a degraded night): fragmentation drops out and
        // the weight renormalises — it does not score a perfect night.
        let noEpisodes = SleepScore.breakdown(
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  episodes: nil, midpoints: steady)
        )
        check("a nil episode count drops fragmentation (no free credit)",
              noEpisodes?.parts.map(\.component) == [.efficiency, .phases, .consistency],
              "got \(String(describing: noEpisodes?.parts.map(\.component)))")

        // Fragmentation bites on a full-length night: 32 wake-ups in 8 h is 4 per hour
        // → credit 0 → quality (20·100 + 15·0 + 15·100 + 15·100)/65 = 76.92
        // → 96 · 0.7692 = 73.85 → 74.
        checkScore(
            "32 wake-ups in 8 h → 74, Good",
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  episodes: 32, midpoints: steady),
            74
        )
        // Four wake-ups in 8 h is half a wake-up per hour → full marks.
        checkScore(
            "4 wake-ups in 8 h → 96 (still full credit)",
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  episodes: 4, midpoints: steady),
            96
        )

        // Consistency: two nights cannot show a habit.
        checkScore(
            "two nights of history drops consistency → 96",
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  episodes: 3, midpoints: [180, 185]),
            96
        )
        // Three midpoints spread over three hours: circular spread 1.256 h → credit
        // (2 − 1.256)/1.5 = 0.496 → quality (20·100 + 15·100 + 15·100 + 15·49.6)/65 =
        // 88.37 → 96 · 0.8837 = 84.84 → 85.
        checkScore(
            "three midpoints spread over three hours → 85, Excellent",
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  episodes: 3, midpoints: wide),
            85
        )
        // Circular, not linear: 23:55 / 00:05 / 23:50 are minutes apart, not a day.
        // Spread 0.104 h → full credit → 96. A linear mean would have called this
        // maximally irregular.
        checkScore(
            "midpoints around midnight are near, not 24 h apart → 96",
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  episodes: 3, midpoints: nearMidnight),
            96
        )

        // Subjective: penalty only. "Felt rested" must not raise anything (an absent
        // note already scores 96); "Woke often" subtracts 5 weight at zero credit:
        // quality (20+15+15+15)·100/70 = 92.86 → 96 · 0.9286 = 89.14 → 89.
        let rested = SleepScore.breakdown(
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  episodes: 3, midpoints: steady, selfReport: .rested)
        )
        check("a positive note adds no component and no weight",
              rested?.parts.map(\.component) == [.efficiency, .fragmentation, .phases, .consistency],
              "got \(String(describing: rested?.parts.map(\.component)))")
        check("a positive note changes neither quality nor score",
              rested?.quality == breakdown.quality && rested?.score == breakdown.score,
              "got \(String(describing: rested?.score))")
        let restless = SleepScore.breakdown(
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  episodes: 3, midpoints: steady, selfReport: .restless)
        )
        check("a restless note adds a zero-credit component of weight 5",
              restless?.parts.last?.component == .subjective
                && restless?.parts.last?.weight == 5
                && restless?.parts.last?.credit == 0,
              "got \(String(describing: restless?.parts.last))")
        checkScore(
            "\"Woke often\" lowers the same night from 96 to 89",
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  episodes: 3, midpoints: steady, selfReport: .restless),
            89
        )
    }

    // MARK: - Covered time, not session length

    static func coveredTimeNotSessionLength() {
        // 5.2 h covered inside an 8 h recording: allowance 59.8 (4.784 h of sleep),
        // quality 96.957 (fragmentation 86.81 with 5 bouts in 5.2 h) → 57.98 → 58.
        // The gap lowers the allowance because the three missing hours are not sleep
        // this app can claim — v2 called this night 79.
        checkScore(
            "gap night: measured sleep is the allowance → 58",
            night(sessionHours: 8, coveredHours: 5.2, awake: 0.08, deep: 0.25, rem: 0.30,
                  episodes: 5, midpoints: steady),
            58
        )

        // The same summary inside a 5.2 h session must give the same score: session
        // length only decides whether the coverage gate opens, never the arithmetic.
        checkScore(
            "same covered night in a shorter session scores the same → 58",
            night(sessionHours: 5.2, awake: 0.08, deep: 0.25, rem: 0.30,
                  episodes: 5, midpoints: steady),
            58
        )
    }

    // MARK: - Band table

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
        let anchor1 = SleepScore.score(night(sessionHours: 8, awake: 0.04, deep: 0.18,
                                             rem: 0.24, episodes: 3, midpoints: steady))
        check("anchor 1 bands Excellent",
              anchor1.map(SleepScore.band(for:)) == .excellent,
              "got \(String(describing: anchor1.map(SleepScore.band(for:))))")
        let anchor3 = SleepScore.score(night(sessionHours: 4, awake: 0, deep: 0.05, rem: 0.05,
                                             episodes: 1, midpoints: steady))
        check("anchor 3 bands Low",
              anchor3.map(SleepScore.band(for:)) == .low,
              "got \(String(describing: anchor3.map(SleepScore.band(for:))))")

        // The band table and the formula agree about length: `Excellent` is reachable
        // from about 6.8 h of clean sleep, `Good` from 5.6 h.
        checkScore(
            "7 h of perfect sleep → 88, Excellent",
            night(sessionHours: 7, awake: 0, deep: 0.18, rem: 0.24,
                  episodes: 2, midpoints: steady),
            88
        )
        checkScore(
            "6 h of perfect sleep → 75, Good",
            night(sessionHours: 6, awake: 0, deep: 0.18, rem: 0.24,
                  episodes: 2, midpoints: steady),
            75
        )
    }

    // MARK: - Monotonicity and the allowance ceiling

    static func monotonicity() {
        // Longer sleep, everything else fixed, must never lower the score.
        var previous = -1
        var monotone = true
        for hours in stride(from: 1.0, through: 12.0, by: 0.5) {
            guard let value = SleepScore.score(
                night(sessionHours: hours, awake: 0.04, deep: 0.18, rem: 0.24,
                      episodes: 3, midpoints: steady)
            ) else {
                monotone = false
                break
            }
            if value < previous { monotone = false }
            previous = value
        }
        check("longer sleep never scores lower (1 h…12 h)", monotone)

        // And the plateau really is a plateau: 8 h and 12 h both read 100.
        let eight = SleepScore.score(night(sessionHours: 8, awake: 0, deep: 0.18, rem: 0.24,
                                           episodes: 0, midpoints: steady))
        let twelve = SleepScore.score(night(sessionHours: 12, awake: 0, deep: 0.18, rem: 0.24,
                                            episodes: 0, midpoints: steady))
        check("8 h and 12 h both plateau at 100", eight == 100 && twelve == 100,
              "8 h \(String(describing: eight)), 12 h \(String(describing: twelve))")

        // The ceiling is structural: no combination of credits can lift a night above
        // its allowance. This is what an additive average could not promise, and why
        // v2 could hand a four-hour night a `Good`.
        var underCeiling = true
        for hours in [0.5, 1.0, 2.0, 3.5, 5.75, 8.0, 9.5] {
            for awake in [0.0, 0.1, 0.35] {
                guard let breakdown = SleepScore.breakdown(
                    night(sessionHours: hours, awake: awake, deep: 0.18, rem: 0.24,
                          episodes: 1, midpoints: steady)
                ) else { continue }
                if Double(breakdown.score) > breakdown.allowance + 0.5 { underCeiling = false }
            }
        }
        check("no score exceeds its duration allowance", underCeiling)
    }

    // MARK: - Absolute time (midnight, DST)

    static func absoluteTime() {
        // Fall-back night: 23:00 → 08:00 wall clock is nine absolute hours. Duration
        // must come from the elapsed interval, so 9 h of sleep (4 % awake) clamps at
        // the 8 h plateau → 100.
        let fallBackStart = Date(timeIntervalSince1970: 1_793_000_000)
        let fallBack = SleepScore.Input(
            startedAt: fallBackStart,
            endedAt: fallBackStart.addingTimeInterval(9 * hour),
            summary: summary(coveredHours: 9, awake: 0.04, deep: 0.18, rem: 0.24, episodes: 3),
            midpointsOfDay: steady
        )
        checkScore("DST fall-back night scores its nine absolute hours → 100", fallBack, 100)

        // Two nights of identical absolute length, 24 h apart, are identical scores:
        // no calendar day, no wall clock, no bucketing anywhere in the formula.
        let twinStart = fallBackStart.addingTimeInterval(24 * hour)
        let twin = SleepScore.Input(
            startedAt: twinStart,
            endedAt: twinStart.addingTimeInterval(9 * hour),
            summary: summary(coveredHours: 9, awake: 0.04, deep: 0.18, rem: 0.24, episodes: 3),
            midpointsOfDay: steady
        )
        check("a night 24 h later with the same length has the same score",
              SleepScore.score(fallBack) == SleepScore.score(twin),
              "\(String(describing: SleepScore.score(fallBack))) vs \(String(describing: SleepScore.score(twin)))")

        // Midnight crossing changes nothing: 23:30 → 07:30 and 00:30 → 08:30 are the
        // same eight absolute hours, so they must score the same. `1_791_000_000` is
        // midnight UTC on 3 Oct 2026, so the offsets below are literal clock times.
        let midnight = 1_791_000_000.0
        let crossing = SleepScore.score(
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24, episodes: 3,
                  midpoints: steady, start: Date(timeIntervalSince1970: midnight - 0.5 * hour))
        )
        let afterMidnight = SleepScore.score(
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24, episodes: 3,
                  midpoints: steady, start: Date(timeIntervalSince1970: midnight + 0.5 * hour))
        )
        check("a midnight-crossing night equals its non-crossing twin",
              crossing == afterMidnight && crossing == 96,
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
        let coveredOptions = [0.1, 0.5, 4.0, 8.0, 12.0]
        let sessionOptions = [0.5, 8.0, 20.0]
        let episodeOptions: [Int?] = [nil, 0, 5, 40]
        let historyOptions: [[Double]] = [[], steady, wide]

        for awake in awakeOptions {
            for deep in deepOptions {
                for rem in remOptions {
                    for covered in coveredOptions {
                        for session in sessionOptions {
                            for lowSignal in [false, true] {
                                for episodes in episodeOptions {
                                    for midpoints in historyOptions {
                                        let input = night(
                                            sessionHours: session,
                                            coveredHours: covered,
                                            awake: awake,
                                            deep: deep,
                                            rem: rem,
                                            lowSignal: lowSignal,
                                            episodes: episodes,
                                            midpoints: midpoints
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
            }
        }
        check("every synthetic night is nil or in 0…100 (\(scored) scored, \(absent) absent)",
              inRange && scored > 0, "out of range: \(!inRange)")

        // A non-finite midpoint cannot poison the average: the component drops out.
        var nonFinite = steady
        nonFinite[1] = .nan
        let dropped = SleepScore.breakdown(
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  episodes: 3, midpoints: nonFinite)
        )
        check("a NaN midpoint drops consistency instead of poisoning the score",
              dropped?.parts.contains { $0.component == .consistency } == false
                && dropped?.score == 96,
              "got \(String(describing: dropped?.score))")

        // Antipodal midpoints (12 h apart) have no circular mean: maximal spread, zero
        // credit, never a NaN. quality (20·100 + 15·100 + 15·100 + 15·0)/65 = 76.92
        // → 96 · 0.7692 = 73.85 → 74.
        let antipodal = SleepScore.breakdown(
            night(sessionHours: 8, awake: 0.04, deep: 0.18, rem: 0.24,
                  episodes: 3, midpoints: [180, 900, 181])
        )
        check("antipodal midpoints score zero consistency, not NaN",
              antipodal?.parts.last?.component == .consistency
                && antipodal?.parts.last?.credit == 0
                && antipodal?.score == 74,
              "got \(String(describing: antipodal?.score))")
    }

    // MARK: - One number, one source

    static func scoreEqualsBreakdown() {
        var agree = true
        for hours in [0.25, 1.0, 4.0, 8.0, 12.0] {
            let options: [Int?] = [nil, 0, 40]
            for episodes in options {
                let input = night(sessionHours: hours, awake: 0.07, deep: 0.2, rem: 0.2,
                                  episodes: episodes, midpoints: steady)
                if SleepScore.score(input) != SleepScore.breakdown(input)?.score {
                    agree = false
                }
            }
        }
        check("score() is breakdown().score on every fixture", agree)
    }
}
