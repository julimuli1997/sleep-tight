import Foundation

/// Turns raw level samples into a noise floor and a detection gate.
///
/// Kept free of AVFoundation so the arithmetic can be checked on its own: the
/// detector only collects samples, this decides what they mean.
struct NoiseFloorEstimator {
    /// `AVAudioRecorder.averagePower` returns -160 when it has no signal at all
    /// (mic muted, session not active). Those readings are not room noise and
    /// must not pull the measured floor down.
    static let signalSentinel: Float = -110

    /// A gate quieter than this fires on the noise of the phone itself; a gate
    /// louder than this would miss ordinary breathing in a quiet room.
    var minimumGateDb: Float = -60
    var maximumGateDb: Float = -20

    /// Median, not mean: a single snore inside the calibration window must not
    /// drag the floor up and silence the rest of the night.
    static func median(_ samples: [Float]) -> Float? {
        let valid = samples.filter { $0 > signalSentinel }.sorted()
        guard !valid.isEmpty else { return nil }
        let middle = valid.count / 2
        if valid.count.isMultiple(of: 2) {
            return (valid[middle - 1] + valid[middle]) / 2
        }
        return valid[middle]
    }

    /// The gate sits `marginDb` above the floor, clamped into a workable range.
    func gate(forFloor floorDb: Float, marginDb: Float = 8) -> Float {
        min(maximumGateDb, max(minimumGateDb, floorDb + marginDb))
    }
}
