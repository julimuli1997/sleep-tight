import Foundation

/// The noise floor and the gate it produces.
///
/// Two numbers decide the whole night: the measured floor and the gate 8 dB above it. A
/// floor that is too low turns the phone's own hiss into events; one that is too high
/// misses ordinary breathing. The sentinel case is the one that actually happened:
/// `averagePower` returns -160 with no signal, and treating that as room noise puts the
/// gate at the bottom of its range for the rest of the night.
///
///     swiftc -parse-as-library -O -o /tmp/verify-floor \
///       scripts/verify-noise-floor.swift \
///       ios/SleepTracker/Services/NoiseFloorEstimator.swift && /tmp/verify-floor
@main
struct VerifyNoiseFloor {
    static var failures = 0

    static func check(_ label: String, _ condition: Bool, _ detail: String = "") {
        if condition {
            print("PASS \(label)")
        } else {
            failures += 1
            print("FAIL \(label) \(detail)")
        }
    }

    static func main() {
        let estimator = NoiseFloorEstimator()

        // The sentinel (-160) is "no signal", not a quiet room. Median of three real
        // samples, three sentinels mixed in on purpose.
        let mixed: [Float] = [-160, -160, -160, -52, -50, -48]
        check("sentinel samples do not drag the floor down",
              NoiseFloorEstimator.median(mixed) == -50,
              "floor \(String(describing: NoiseFloorEstimator.median(mixed)))")

        // Median, not mean: one snore inside the calibration window must not lift the
        // floor and silence the night. -20 is that snore.
        let withSnore: [Float] = Array(repeating: -50, count: 9) + [-20]
        check("a single loud sample does not move the floor",
              NoiseFloorEstimator.median(withSnore) == -50,
              "floor \(String(describing: NoiseFloorEstimator.median(withSnore)))")

        // An even count averages the two middle samples.
        check("an even sample count averages the middle",
              NoiseFloorEstimator.median([-52, -50, -48, -46]) == -49,
              "floor \(String(describing: NoiseFloorEstimator.median([-52, -50, -48, -46])))")

        // Nothing usable at all: no floor is better than a fabricated one.
        check("only sentinels means no floor",
              NoiseFloorEstimator.median([-160, -160, -160]) == nil)
        check("an empty window means no floor",
              NoiseFloorEstimator.median([]) == nil)

        // The gate sits the margin above the floor, clamped into a workable range.
        check("the gate is floor + 8 dB",
              estimator.gate(forFloor: -50, marginDb: 8) == -42,
              "gate \(estimator.gate(forFloor: -50, marginDb: 8))")
        check("a very quiet room is clamped to -60 dBFS",
              estimator.gate(forFloor: -75, marginDb: 8) == -60,
              "gate \(estimator.gate(forFloor: -75, marginDb: 8))")
        check("a loud room is clamped to -20 dBFS",
              estimator.gate(forFloor: -10, marginDb: 8) == -20,
              "gate \(estimator.gate(forFloor: -10, marginDb: 8))")

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        if failures > 0 { exit(1) }
    }
}
