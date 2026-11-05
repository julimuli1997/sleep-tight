import Foundation
import CoreMotion

/// Tracks accelerometer data during sleep for sleep phase analysis (Phase 3).
final class MotionTracker: ObservableObject {

    @Published var isTracking = false
    @Published var sampleCount = 0
    @Published var lastMagnitude: Double = 0

    private let motionManager = CMMotionManager()
    private(set) var samples: [MotionSample] = []

    private let sampleInterval = 1.0

    struct MotionSample: Codable {
        let timestamp: Date
        let accX: Double
        let accY: Double
        let accZ: Double
    }

    func startTracking() {
        guard motionManager.isAccelerometerAvailable else { return }
        motionManager.accelerometerUpdateInterval = sampleInterval
        samples = []
        sampleCount = 0
        isTracking = true
        motionManager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let self = self, let data = data else { return }
            let acc = data.acceleration
            let sample = MotionSample(timestamp: Date(), accX: acc.x, accY: acc.y, accZ: acc.z)
            self.samples.append(sample)
            self.sampleCount += 1
            let mag = sqrt(acc.x * acc.x + acc.y * acc.y + acc.z * acc.z) - 1.0
            self.lastMagnitude = mag
        }
    }

    func stopTracking() -> [MotionSample] {
        motionManager.stopAccelerometerUpdates()
        isTracking = false
        return samples
    }
}
