// Verifies the motion-only phase estimator against scripted nights.
//
// The estimator is framework-free on purpose, so this runs on macOS without a
// simulator or an XCTest target — the same discipline the audio harness uses:
//
//   swiftc -parse-as-library -O -o /tmp/verify-phases \
//     scripts/verify-phase-estimator.swift \
//     ios/SleepTracker/Models/SleepStage.swift \
//     ios/SleepTracker/Services/SleepPhaseEstimator.swift
//   /tmp/verify-phases
//
// Every check prints PASS or FAIL with the measured value; the process exits 1 if
// anything failed. Synthetic nights are the only way to know the arithmetic does
// what it claims — a real night cannot tell you which of two explanations is right.

import Foundation

@main
struct VerifyPhaseEstimator {

    // MARK: - Reporting

    static var failures = 0
    static var checks = 0

    static func expect(_ condition: Bool, _ label: String, _ detail: @autoclosure () -> String = "") {
        checks += 1
        if condition {
            print("PASS  \(label)")
        } else {
            failures += 1
            let extra = detail()
            print("FAIL  \(label)\(extra.isEmpty ? "" : " — \(extra)")")
        }
    }

    // MARK: - Synthetic nights

    /// A deterministic noise source: two runs of this harness must produce the same
    /// numbers, otherwise a failure cannot be reproduced.
    struct Noise {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        mutating func uniform(_ low: Double, _ high: Double) -> Double {
            low + (high - low) * next()
        }
    }

    struct Script {
        var from: TimeInterval
        var to: TimeInterval
        /// Mean deviation from gravity while lying still in this stretch.
        var level: Double
        /// Spikes per minute (each one a single sample above the burst threshold).
        var burstsPerMinute: Double
        /// Height of one burst sample. A snore shakes the phone ~0.4 g; a twitch ~0.18.
        var burstAmplitude: Double = 0.32
    }

    struct SyntheticNight {
        var input: SleepPhaseEstimator.Input
        var events: [SleepPhaseEstimator.Input.Event]
    }

    static func makeNight(
        hours: Double,
        script: [Script],
        events: [(minute: Double, type: String)] = [],
        spikeAtMinute: Double? = nil,
        gapMinutes: ClosedRange<Double>? = nil,
        selfReport: NightSelfReport? = nil
    ) -> SleepPhaseEstimator.Input {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let end = start.addingTimeInterval(hours * 3600)
        var noise = Noise()
        var samples: [SleepPhaseEstimator.Input.Sample] = []
        var minute = 0.0
        while minute < hours * 60 {
            let second = minute * 60
            if let gapMinutes, gapMinutes.contains(minute) {
                minute += 1.0 / 60
                continue
            }
            let spec = script.first { second >= $0.from && second < $0.to } ?? script.last!
            // Sensor noise is always present; a still phone still wobbles a little.
            var value = max(0, spec.level + noise.uniform(0, 0.006))
            if spec.burstsPerMinute > 0, noise.next() < spec.burstsPerMinute / 60 {
                value = spec.burstAmplitude
            }
            if let spikeAtMinute, abs(minute - spikeAtMinute) < 1.0 / 60 {
                value = 4.0
            }
            samples.append(.init(time: start.addingTimeInterval(second), magnitude: value))
            minute += 1.0 / 60
        }
        let eventList = events.map { event in
            SleepPhaseEstimator.Input.Event(
                time: start.addingTimeInterval(event.minute * 60),
                type: event.type,
                duration: 30
            )
        }
        return SleepPhaseEstimator.Input(
            start: start,
            end: end,
            samples: samples,
            events: eventList,
            selfReport: selfReport
        )
    }

    // MARK: - Measures

    static func seconds(_ segments: [PhaseSegment], _ phase: SleepPhase) -> TimeInterval {
        segments.filter { $0.phase == phase }.reduce(0) { $0 + $1.duration }
    }

    static func firstStart(_ segments: [PhaseSegment], _ phase: SleepPhase) -> Date? {
        segments.first { $0.phase == phase }?.start
    }

    static func isContiguous(_ segments: [PhaseSegment], start: Date, end: Date) -> (Bool, String) {
        guard let first = segments.first, let last = segments.last else { return (false, "no segments") }
        guard abs(first.start.timeIntervalSince(start)) < 0.5 else {
            return (false, "starts \(first.start.timeIntervalSince(start))s after the session")
        }
        guard abs(last.end.timeIntervalSince(end)) < 0.5 else {
            return (false, "ends \(end.timeIntervalSince(last.end))s before the session ends")
        }
        for (previous, next) in zip(segments, segments.dropFirst()) {
            if abs(previous.end.timeIntervalSince(next.start)) > 0.5 {
                return (false, "hole between \(previous.phase.rawValue) and \(next.phase.rawValue)")
            }
        }
        return (true, "")
    }

    // MARK: - Main

    static func main() {
        let start = Date(timeIntervalSince1970: 1_760_000_000)

        // 1. A structured six-hour night: doze, deep, light, deep, light, REM.
        let structured = makeNight(hours: 6, script: [
            Script(from: 0, to: 30 * 60, level: 0.02, burstsPerMinute: 2),
            Script(from: 30 * 60, to: 150 * 60, level: 0.004, burstsPerMinute: 0),
            Script(from: 150 * 60, to: 210 * 60, level: 0.03, burstsPerMinute: 4),
            Script(from: 210 * 60, to: 270 * 60, level: 0.004, burstsPerMinute: 0),
            Script(from: 270 * 60, to: 330 * 60, level: 0.03, burstsPerMinute: 3),
            Script(from: 330 * 60, to: 360 * 60, level: 0.004, burstsPerMinute: 0)
        ])
        let structuredResult = SleepPhaseEstimator.estimate(structured, baseline: nil)
        let segments = structuredResult.segments

        let contiguity = isContiguous(segments, start: start, end: structured.end)
        expect(contiguity.0, "segments cover the whole night without holes", contiguity.1)
        expect(
            structuredResult.summary.coveredSeconds + structuredResult.summary.gapSeconds
                <= structured.end.timeIntervalSince(start) + 1,
            "covered + gap never exceeds the session",
            "\(structuredResult.summary.coveredSeconds) + \(structuredResult.summary.gapSeconds)"
        )
        expect(
            seconds(segments, .deep) >= 90 * 60,
            "still stretches early in the night read as deep",
            "deep = \(Int(seconds(segments, .deep) / 60)) min"
        )
        expect(
            seconds(segments, .light) > 0,
            "restless-but-not-awake stretches read as light",
            "light = \(Int(seconds(segments, .light) / 60)) min"
        )
        if let remStart = firstStart(segments, .rem) {
            let progress = remStart.timeIntervalSince(start) / structured.end.timeIntervalSince(start)
            expect(progress > 0.5, "REM candidate appears in the second half, not at the start",
                   String(format: "first REM at %.0f%% of the night", progress * 100))
        } else {
            expect(false, "REM candidate appears in the second half, not at the start", "no REM segment")
        }
        let shortPhases = segments.dropFirst().dropLast().filter {
            $0.phase != .awake && $0.phase != .unknown && $0.duration < 600
        }
        expect(shortPhases.isEmpty, "no non-awake phase shorter than 10 minutes survives",
               shortPhases.map { "\($0.phase.rawValue)=\(Int($0.duration))s" }.joined(separator: ", "))

        let stillSegments = segments.filter { $0.phase == .deep || $0.phase == .rem }
        expect(
            stillSegments.allSatisfy { $0.confidence <= SleepPhaseEstimator.maximumStillConfidence + 0.0001 },
            "deep and REM never claim more confidence than movement can support",
            stillSegments.map { String(format: "%@=%.2f", $0.phase.rawValue, $0.confidence) }.joined(separator: ", ")
        )
        expect(
            structuredResult.summary.averageConfidence > 0.05
                && structuredResult.summary.averageConfidence < 0.9,
            "night confidence is neither zero nor a promise",
            String(format: "%.2f", structuredResult.summary.averageConfidence)
        )

        // 2. Sustained movement is awake; isolated spikes are not (see 5 and 6).
        let restless = makeNight(hours: 3, script: [
            Script(from: 0, to: 60 * 60, level: 0.16, burstsPerMinute: 10),
            Script(from: 60 * 60, to: 180 * 60, level: 0.004, burstsPerMinute: 0)
        ])
        let restlessResult = SleepPhaseEstimator.estimate(restless, baseline: nil)
        expect(
            seconds(restlessResult.segments, .awake) >= 30 * 60,
            "a stretch of sustained movement reads as awake",
            "awake = \(Int(seconds(restlessResult.segments, .awake) / 60)) min"
        )

        // 3. Placement change resets the baseline instead of averaging two scales.
        let nightstand = makeNight(hours: 2, script: [
            Script(from: 0, to: 7200, level: 0.05, burstsPerMinute: 0)
        ])
        let oldBaseline = PhaseBaseline(
            restingLevel: 0.0008,
            nights: 6,
            updatedAt: start.addingTimeInterval(-86_400)
        )
        let moved = SleepPhaseEstimator.estimate(nightstand, baseline: oldBaseline)
        expect(moved.placementChanged, "a much noisier night is called a placement change, not a restless one")
        expect(moved.learnedBaseline?.nights == 1, "the baseline restarts at one night after a placement change",
               "nights = \(moved.learnedBaseline?.nights ?? -1)")

        // 4. A personal baseline raises confidence (and only then may it say "personal").
        let personal = PhaseBaseline(
            restingLevel: 0.004,
            nights: 6,
            updatedAt: start.addingTimeInterval(-86_400)
        )
        let withBaseline = SleepPhaseEstimator.estimate(structured, baseline: personal)
        expect(
            withBaseline.summary.averageConfidence > structuredResult.summary.averageConfidence,
            "a six-night baseline is worth more confidence than the first night",
            String(format: "%.2f vs %.2f",
                   withBaseline.summary.averageConfidence,
                   structuredResult.summary.averageConfidence)
        )
        expect(withBaseline.summary.usesPersonalBaseline, "six nights count as a personal baseline")
        expect(!structuredResult.summary.usesPersonalBaseline, "the first night says it has no personal baseline")

        // 5. One 4 g pickup must not poison the deep block it happens in.
        let spiked = makeNight(hours: 4, script: [
            Script(from: 0, to: 120 * 60, level: 0.004, burstsPerMinute: 0),
            Script(from: 120 * 60, to: 240 * 60, level: 0.02, burstsPerMinute: 2)
        ], spikeAtMinute: 90)
        let spikedResult = SleepPhaseEstimator.estimate(spiked, baseline: nil)
        expect(
            seconds(spikedResult.segments, .deep) >= 60 * 60,
            "a single pickup spike does not erase an hour of still sleep",
            "deep = \(Int(seconds(spikedResult.segments, .deep) / 60)) min"
        )
        let spikeWindow = start.addingTimeInterval(88 * 60)...start.addingTimeInterval(92 * 60)
        let atSpike = spikedResult.segments.filter {
            $0.phase == .awake && $0.start < spikeWindow.upperBound && $0.end > spikeWindow.lowerBound
        }
        expect(atSpike.isEmpty, "the pickup spike itself does not become a wake-up",
               atSpike.map { "\($0.phase.rawValue) \(Int($0.duration))s" }.joined(separator: ", "))

        // 6. A snore shakes the phone. With an audio event next to it, that is light
        //    sleep; without one, the same movement is all the evidence there is and it
        //    reads awake. This pair is the whole point of correlating the two layers.
        let snoreScript = [
            Script(from: 0, to: 3600, level: 0.004, burstsPerMinute: 0),
            Script(from: 3600, to: 4500, level: 0.004, burstsPerMinute: 3),
            Script(from: 4500, to: 7200, level: 0.004, burstsPerMinute: 0)
        ]
        let snoreEvents = stride(from: 60.0, through: 75.0, by: 1.0 / 3.0).map { (minute: $0, type: "snoring") }
        let snoring = makeNight(hours: 2, script: snoreScript, events: snoreEvents)
        let snoringResult = SleepPhaseEstimator.estimate(snoring, baseline: nil)
        let unexplainedShake = makeNight(hours: 2, script: snoreScript)
        let unexplainedResult = SleepPhaseEstimator.estimate(unexplainedShake, baseline: nil)
        expect(
            seconds(unexplainedResult.segments, .awake) >= 5 * 60,
            "control: the same shake without an audio event reads as awake",
            "awake = \(Int(seconds(unexplainedResult.segments, .awake) / 60)) min"
        )
        expect(
            seconds(snoringResult.segments, .awake) < 5 * 60,
            "an audible shake is a shared disturbance, not an awakening",
            "awake = \(Int(seconds(snoringResult.segments, .awake) / 60)) min"
        )
        expect(snoringResult.summary.eventCounts["snoring"] == snoreEvents.count,
               "events are counted per type",
               "\(snoringResult.summary.eventCounts["snoring"] ?? -1) of \(snoreEvents.count)")

        // 7. A recording gap stays a gap and is excluded from the percentages.
        let holed = makeNight(hours: 4, script: [
            Script(from: 0, to: 240 * 60, level: 0.004, burstsPerMinute: 0)
        ], gapMinutes: 120...180)
        let holedResult = SleepPhaseEstimator.estimate(holed, baseline: nil)
        let biggestGap = holedResult.gaps.map(\.duration).max() ?? 0
        expect(abs(biggestGap - 3600) < 120, "a 60-minute recording gap is reported as one",
               "gap = \(Int(biggestGap / 60)) min")
        let insideGap = holedResult.segments.filter { segment in
            segment.phase != .unknown
                && segment.start < start.addingTimeInterval(180 * 60)
                && segment.end > start.addingTimeInterval(120 * 60)
        }
        expect(insideGap.isEmpty, "no phase is invented inside a recording gap",
               insideGap.map { $0.phase.rawValue }.joined(separator: ", "))
        expect(
            holedResult.summary.coveredSeconds < holed.end.timeIntervalSince(start) - 3000,
            "a night with a gap does not report full coverage",
            "covered = \(Int(holedResult.summary.coveredSeconds / 60)) min"
        )
        let deepShare = holedResult.summary.fraction(.deep)
        expect(deepShare > 0.3 && deepShare < 1.0,
               "deep percentage is of the covered time, not the session",
               String(format: "%.2f", deepShare))

        // 8. Almost no data: nothing is claimed at all.
        let empty = SleepPhaseEstimator.Input(
            start: start,
            end: start.addingTimeInterval(3600),
            samples: (0..<10).map { .init(time: start.addingTimeInterval(Double($0) * 60), magnitude: 0.01) }
        )
        let emptyResult = SleepPhaseEstimator.estimate(empty, baseline: nil)
        expect(emptyResult.segments.count == 1 && emptyResult.segments[0].phase == .unknown,
               "a night without data is one unknown band, not a guessed hypnogram",
               emptyResult.segments.map(\.phase.rawValue).joined(separator: ", "))
        expect(emptyResult.summary.averageConfidence == 0, "no data means zero confidence")
        expect(emptyResult.summary.fraction(.deep) == 0, "no data means no deep percentage")

        // 9. The morning note may lower confidence, never raise it.
        let restlessNote = makeNight(hours: 6, script: [
            Script(from: 0, to: 30 * 60, level: 0.02, burstsPerMinute: 2),
            Script(from: 30 * 60, to: 150 * 60, level: 0.004, burstsPerMinute: 0),
            Script(from: 150 * 60, to: 210 * 60, level: 0.03, burstsPerMinute: 4),
            Script(from: 210 * 60, to: 270 * 60, level: 0.004, burstsPerMinute: 0),
            Script(from: 270 * 60, to: 330 * 60, level: 0.03, burstsPerMinute: 3),
            Script(from: 330 * 60, to: 360 * 60, level: 0.004, burstsPerMinute: 0)
        ], selfReport: .restless)
        let notedResult = SleepPhaseEstimator.estimate(restlessNote, baseline: nil)
        expect(
            notedResult.summary.averageConfidence <= structuredResult.summary.averageConfidence,
            "\"woke often\" lowers the night's confidence",
            String(format: "%.2f vs %.2f",
                   notedResult.summary.averageConfidence,
                   structuredResult.summary.averageConfidence)
        )

        // 10. A night of ten-minute flickers must not become a barcode.
        var flickers: [Script] = []
        for index in 0..<36 {
            flickers.append(Script(
                from: Double(index) * 600,
                to: Double(index) * 600 + 300,
                level: index.isMultiple(of: 2) ? 0.004 : 0.03,
                burstsPerMinute: index.isMultiple(of: 2) ? 0 : 4
            ))
        }
        let flickerNight = makeNight(hours: 6, script: flickers)
        let flickerResult = SleepPhaseEstimator.estimate(flickerNight, baseline: nil)
        expect(
            flickerResult.segments.count < 25,
            "alternating five-minute stretches are smoothed, not drawn as a barcode",
            "\(flickerResult.segments.count) segments"
        )

        // 11. A night with almost no movement must say so and claim less, not more:
        //     measured on a real 7-hour night (24 155 samples, one burst) the model
        //     reported 49 % deep with cycle information it did not have.
        let deadStill = makeNight(hours: 4, script: [
            Script(from: 0, to: 4 * 3600, level: 0.004, burstsPerMinute: 0)
        ])
        let deadStillResult = SleepPhaseEstimator.estimate(deadStill, baseline: personal)
        expect(deadStillResult.summary.lowSignal, "a night without movement is flagged as low signal")
        expect(
            deadStillResult.summary.averageConfidence < withBaseline.summary.averageConfidence,
            "the same night, without movement, claims less confidence",
            String(format: "%.2f vs %.2f",
                   deadStillResult.summary.averageConfidence,
                   withBaseline.summary.averageConfidence)
        )
        expect(!structuredResult.summary.lowSignal, "a night with movement is not flagged as low signal")

        // 12. Wake bouts — the count the score's fragmentation term reads. It must be
        //     the number of awake segments the chart actually draws at five minutes or
        //     more, and "not counted" must be `nil`, never 0.
        let boutsInStructured = structuredResult.segments
            .filter { $0.phase == .awake && $0.duration >= SleepPhaseEstimator.wakeBoutMinimum }
            .count
        expect(
            structuredResult.summary.awakeEpisodes == boutsInStructured,
            "the summary counts the wake bouts the chart draws",
            "\(String(describing: structuredResult.summary.awakeEpisodes)) vs \(boutsInStructured)"
        )
        expect(
            emptyResult.summary.awakeEpisodes == nil,
            "a degraded night reports no wake-bout count at all (nil, not 0)",
            String(describing: emptyResult.summary.awakeEpisodes)
        )

        // A forty-minute wake in the middle of a still night is one bout…
        let oneLongWake = makeNight(hours: 4, script: [
            Script(from: 0, to: 3600, level: 0.004, burstsPerMinute: 0.2),
            Script(from: 3600, to: 3600 + 40 * 60, level: 0.5, burstsPerMinute: 20),
            Script(from: 3600 + 40 * 60, to: 4 * 3600, level: 0.004, burstsPerMinute: 0.2),
        ])
        let oneLongWakeResult = SleepPhaseEstimator.estimate(oneLongWake, baseline: personal)
        expect(
            oneLongWakeResult.summary.awakeEpisodes == 1,
            "a forty-minute wake is one wake bout",
            String(describing: oneLongWakeResult.summary.awakeEpisodes)
        )

        // …a ninety-second one is a turn-over: it survives smoothing as an awake
        // segment (the 60 s floor) but must not be counted as an interruption.
        let shortWake = makeNight(hours: 4, script: [
            Script(from: 0, to: 3600, level: 0.004, burstsPerMinute: 0.2),
            Script(from: 3600, to: 3600 + 90, level: 0.5, burstsPerMinute: 20),
            Script(from: 3600 + 90, to: 4 * 3600, level: 0.004, burstsPerMinute: 0.2),
        ])
        let shortWakeResult = SleepPhaseEstimator.estimate(shortWake, baseline: personal)
        expect(
            shortWakeResult.summary.awakeEpisodes == 0,
            "a ninety-second wake is not a wake bout",
            String(describing: shortWakeResult.summary.awakeEpisodes)
        )

        // 13. Arithmetic helpers.
        expect(SleepPhaseEstimator.percentile([1, 2, 3, 4, 5], 0.5) == 3, "median of odd count")
        expect(SleepPhaseEstimator.median([4, 1, 3, 2]) == 3 || SleepPhaseEstimator.median([4, 1, 3, 2]) == 2,
               "median of even count is a real value", "\(SleepPhaseEstimator.median([4, 1, 3, 2]))")

        print("")
        if failures == 0 {
            print("\(checks)/\(checks) PASS")
        } else {
            print("\(failures) of \(checks) FAILED")
            exit(1)
        }
    }
}
